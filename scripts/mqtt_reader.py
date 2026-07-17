#!/usr/bin/env python3
"""Enviro Urban MQTT → Snowpipe Streaming reader.

Subscribes to enviro/snowurban MQTT topic (configurable), parses payloads from all 4 Pimoroni Enviro
board types (urban, weather, indoor, grow), and ingests rows via Snowpipe
Streaming Python SDK with key-pair authentication.

Usage:
    python mqtt_reader.py                     # uses config.yaml in same dir
    python mqtt_reader.py --config /path.yaml # explicit config path
    MQTT_BROKER=host python mqtt_reader.py    # env var overrides
"""

from __future__ import annotations

import argparse
import datetime
import json
import logging
import os
import signal
import sys
import time
from pathlib import Path
from typing import Any

import paho.mqtt.client as mqtt
import requests
import yaml
from cryptography.hazmat.primitives import serialization

try:
    from snowpipe_streaming import SnowpipeStreamingClient, SnowpipeStreamingConfig
except ImportError:
    SnowpipeStreamingClient = None  # type: ignore[misc,assignment]
    SnowpipeStreamingConfig = None  # type: ignore[misc,assignment]

# Sensor fields per board model (superset schema)
SENSOR_FIELDS = {
    "urban": [
        "temperature", "humidity", "pressure", "noise",
        "pm1", "pm2_5", "pm10",
    ],
    "weather": [
        "temperature", "humidity", "pressure", "luminance",
        "wind_speed", "rain", "rain_per_second", "wind_direction",
    ],
    "indoor": [
        "temperature", "humidity", "pressure", "gas_resistance",
        "aqi", "luminance", "color_temperature",
    ],
    "grow": [
        "temperature", "humidity", "pressure", "luminance",
        "moisture_a", "moisture_b", "moisture_c",
    ],
}

ALL_READING_FIELDS = sorted(set(f for fields in SENSOR_FIELDS.values() for f in fields))

# Map raw sensor field names to Snowflake table column names
FIELD_TO_COLUMN = {
    "temperature": "temperature_c",
    "humidity": "humidity_pct",
    "pressure": "pressure_hpa",
    "noise": "noise_db",
    "pm1": "pm1_ug_m3",
    "pm2_5": "pm2_5_ug_m3",
    "pm10": "pm10_ug_m3",
    "luminance": "luminance_lux",
    "wind_speed": "wind_speed_ms",
    "wind_direction": "wind_direction_deg",
    "rain": "rain_mm",
    "rain_per_second": "rain_per_second_mm",
    "gas_resistance": "gas_resistance_ohms",
    "aqi": "aqi_raw",
    "color_temperature": "color_temperature_k",
    "moisture_a": "moisture_a",
    "moisture_b": "moisture_b",
    "moisture_c": "moisture_c",
}

logger = logging.getLogger("enviro_mqtt_reader")


def load_config(path: str | None = None) -> dict[str, Any]:
    """Load configuration from YAML, with env-var overrides."""
    config_path = path or os.environ.get(
        "CONFIG_PATH",
        str(Path(__file__).parent / "config.yaml"),
    )
    with open(config_path) as f:
        cfg = yaml.safe_load(f)

    # Environment variable overrides
    env_map = {
        "MQTT_BROKER": ("mqtt", "broker"),
        "MQTT_PORT": ("mqtt", "port"),
        "MQTT_USERNAME": ("mqtt", "username"),
        "MQTT_PASSWORD": ("mqtt", "password"),
        "MQTT_TOPIC": ("mqtt", "topic"),
        "SNOWFLAKE_ACCOUNT": ("snowflake", "account"),
        "SNOWFLAKE_USER": ("snowflake", "user"),
        "SNOWFLAKE_PRIVATE_KEY_PATH": ("snowflake", "private_key_path"),
        "SNOWFLAKE_ROLE": ("snowflake", "role"),
        "SNOWFLAKE_WAREHOUSE": ("snowflake", "warehouse"),
        "SNOWFLAKE_DATABASE": ("snowflake", "database"),
        "SNOWFLAKE_SCHEMA": ("snowflake", "schema"),
        "SNOWFLAKE_TABLE": ("snowflake", "table"),
        "SLACK_WEBHOOK": ("alerts", "slack_webhook"),
    }
    for env_key, (section, key) in env_map.items():
        val = os.environ.get(env_key)
        if val is not None:
            if section not in cfg:
                cfg[section] = {}
            cfg[section][key] = int(val) if key == "port" else val

    return cfg


def setup_logging(cfg: dict[str, Any]) -> None:
    """Configure structured logging."""
    log_cfg = cfg.get("logging", {})
    level = getattr(logging, log_cfg.get("level", "INFO").upper(), logging.INFO)

    log_file = log_cfg.get("file")
    handlers: list[logging.Handler] = [logging.StreamHandler(sys.stdout)]
    if log_file:
        log_dir = Path(log_file).parent
        log_dir.mkdir(parents=True, exist_ok=True)
        from logging.handlers import RotatingFileHandler
        handlers.append(RotatingFileHandler(
            log_file,
            maxBytes=log_cfg.get("max_bytes", 10_485_760),
            backupCount=log_cfg.get("backup_count", 5),
        ))

    fmt = "%(asctime)s %(levelname)s %(name)s %(message)s"
    if log_cfg.get("format") == "json":
        fmt = '{"ts":"%(asctime)s","level":"%(levelname)s","logger":"%(name)s","msg":"%(message)s"}'

    logging.basicConfig(level=level, format=fmt, handlers=handlers)


def send_slack_alert(webhook_url: str, message: str, channel: str = "#edge-alerts") -> None:
    """Post error alert to Slack webhook."""
    if not webhook_url:
        return
    try:
        payload = {"channel": channel, "text": f":rotating_light: *Enviro MQTT Reader Alert*\n{message}"}
        resp = requests.post(webhook_url, json=payload, timeout=10)
        if resp.status_code != 200:
            logger.warning("Slack alert failed: %s", resp.text)
    except Exception as exc:
        logger.warning("Slack alert exception: %s", exc)


def load_private_key(key_path: str) -> bytes:
    """Load RSA private key from PEM file."""
    expanded = os.path.expanduser(key_path)
    with open(expanded, "rb") as f:
        key_data = f.read()
    private_key = serialization.load_pem_private_key(key_data, password=None)
    return private_key.private_bytes(
        encoding=serialization.Encoding.DER,
        format=serialization.PrivateFormat.PKCS8,
        encryption_algorithm=serialization.NoEncryption(),
    )


def parse_enviro_payload(payload: dict[str, Any]) -> dict[str, Any] | None:
    """Parse an Enviro board MQTT JSON payload into a flat row dict."""
    try:
        nickname = payload.get("nickname", "unknown")
        model = payload.get("model", "unknown").lower()
        uid = payload.get("uid", "")
        timestamp_str = payload.get("timestamp", "")
        readings = payload.get("readings", {})

        # Parse timestamp — Enviro boards send ISO format
        try:
            reading_ts = datetime.datetime.fromisoformat(timestamp_str.replace("Z", "+00:00"))
        except (ValueError, AttributeError):
            reading_ts = datetime.datetime.now(datetime.timezone.utc)

        row: dict[str, Any] = {
            "nickname": nickname,
            "model": model,
            "uid": uid,
            "reading_ts": reading_ts.isoformat(),
            "ingest_ts": datetime.datetime.now(datetime.timezone.utc).isoformat(),
            "raw_data": json.dumps(payload),
        }

        # Map readings into table columns via FIELD_TO_COLUMN mapping
        for field in ALL_READING_FIELDS:
            col_name = FIELD_TO_COLUMN[field]
            value = readings.get(field)
            if value is not None:
                try:
                    row[col_name] = float(value)
                except (ValueError, TypeError):
                    row[col_name] = None
            else:
                row[col_name] = None

        return row

    except Exception as exc:
        logger.error("Failed to parse payload: %s — %s", exc, payload)
        return None


class EnviroMQTTReader:
    """MQTT subscriber that ingests Enviro sensor data into Snowflake via Snowpipe Streaming."""

    def __init__(self, cfg: dict[str, Any]) -> None:
        self.cfg = cfg
        self.running = False
        self.error_count = 0
        self.message_count = 0
        self.last_ingest_ts: datetime.datetime | None = None
        self._client: mqtt.Client | None = None
        self._snowpipe_client: Any = None
        self._channel: Any = None

        alert_cfg = cfg.get("alerts", {})
        self._slack_webhook = alert_cfg.get("slack_webhook", "")
        self._slack_channel = alert_cfg.get("channel", "#edge-alerts")
        self._max_errors = alert_cfg.get("max_errors_before_alert", 3)
        self._alert_on_disconnect = alert_cfg.get("alert_on_disconnect", True)
        self._alert_on_parse_error = alert_cfg.get("alert_on_parse_error", True)

    def _init_snowpipe(self) -> None:
        """Initialize Snowpipe Streaming client and open a channel."""
        sf_cfg = self.cfg["snowflake"]

        if SnowpipeStreamingClient is None:
            logger.warning("snowpipe-streaming SDK not installed; using connector fallback")
            self._init_snowflake_connector()
            return

        private_key_der = load_private_key(sf_cfg["private_key_path"])

        config = SnowpipeStreamingConfig(
            account=sf_cfg["account"],
            user=sf_cfg["user"],
            private_key=private_key_der,
            role=sf_cfg.get("role", "ACCOUNTADMIN"),
            database=sf_cfg["database"],
            schema=sf_cfg["schema"],
        )
        self._snowpipe_client = SnowpipeStreamingClient(config)
        self._channel = self._snowpipe_client.open_channel(
            name=f"enviro_mqtt_{sf_cfg.get('pipe', 'default')}",
            table=sf_cfg["table"],
            database=sf_cfg["database"],
            schema=sf_cfg["schema"],
        )
        logger.info("Snowpipe Streaming channel opened: %s.%s.%s",
                    sf_cfg["database"], sf_cfg["schema"], sf_cfg["table"])

    def _init_snowflake_connector(self) -> None:
        """Fallback: use snowflake-connector-python for INSERT."""
        import snowflake.connector
        sf_cfg = self.cfg["snowflake"]
        private_key_der = load_private_key(sf_cfg["private_key_path"])
        self._sf_conn = snowflake.connector.connect(
            account=sf_cfg["account"],
            user=sf_cfg["user"],
            private_key=private_key_der,
            role=sf_cfg.get("role", "ACCOUNTADMIN"),
            warehouse=sf_cfg.get("warehouse", "INGEST"),
            database=sf_cfg["database"],
            schema=sf_cfg["schema"],
        )
        logger.info("Snowflake connector fallback initialized")

    def _ingest_row(self, row: dict[str, Any]) -> None:
        """Send a parsed row to Snowflake."""
        if self._channel is not None:
            self._channel.insert_row(row)
        elif hasattr(self, "_sf_conn"):
            self._insert_via_connector(row)
        else:
            logger.error("No Snowflake ingest mechanism available")
            return
        self.message_count += 1
        self.last_ingest_ts = datetime.datetime.now(datetime.timezone.utc)

    def _insert_via_connector(self, row: dict[str, Any]) -> None:
        """Insert row using snowflake-connector-python as fallback."""
        sf_cfg = self.cfg["snowflake"]
        table_fqn = f"{sf_cfg['database']}.{sf_cfg['schema']}.{sf_cfg['table']}"
        cols = list(row.keys())
        placeholders = ", ".join(
            "PARSE_JSON(%s)" if col == "raw_data" else "%s"
            for col in cols
        )
        col_names = ", ".join(cols)
        sql = f"INSERT INTO {table_fqn} ({col_names}) SELECT {placeholders}"
        cur = self._sf_conn.cursor()
        try:
            cur.execute(sql, list(row.values()))
        finally:
            cur.close()

    def _on_connect(self, client: mqtt.Client, userdata: Any, flags: Any, rc: Any, *args) -> None:
        """MQTT on_connect callback (compatible with paho v1 and v2)."""
        reason_code = rc if isinstance(rc, int) else getattr(rc, 'value', 0)
        if reason_code == 0:
            topic = self.cfg["mqtt"]["topic"]
            client.subscribe(topic)
            logger.info("Connected to MQTT broker, subscribed to %s", topic)
            self.error_count = 0
        else:
            logger.error("MQTT connect failed with code %d", rc)
            self._alert(f"MQTT connection failed with code {rc}")

    def _on_disconnect(self, client: mqtt.Client, userdata: Any, rc: Any = None, *args) -> None:
        """MQTT on_disconnect callback (compatible with paho v1 and v2)."""
        reason_code = rc if isinstance(rc, int) else getattr(rc, 'value', 0) if rc else 0
        if reason_code != 0:
            logger.warning("Unexpected MQTT disconnect (rc=%d), will reconnect", reason_code)
            if self._alert_on_disconnect:
                self._alert(f"MQTT disconnected unexpectedly (rc={reason_code})")

    def _on_message(self, client: mqtt.Client, userdata: Any, msg: mqtt.MQTTMessage) -> None:
        """MQTT message handler — parse and ingest."""
        try:
            payload = json.loads(msg.payload.decode("utf-8"))
        except (json.JSONDecodeError, UnicodeDecodeError) as exc:
            self.error_count += 1
            logger.error("Invalid JSON on topic %s: %s", msg.topic, exc)
            if self._alert_on_parse_error and self.error_count >= self._max_errors:
                self._alert(f"Parse errors reached {self.error_count}: {exc}")
            return

        row = parse_enviro_payload(payload)
        if row is None:
            self.error_count += 1
            if self._alert_on_parse_error and self.error_count >= self._max_errors:
                self._alert(f"Parse failures reached {self.error_count}")
            return

        try:
            self._ingest_row(row)
            if self.message_count % 100 == 0:
                logger.info("Ingested %d messages (last: %s/%s)",
                            self.message_count, row.get("model"), row.get("nickname"))
        except Exception as exc:
            self.error_count += 1
            logger.error("Ingest failed: %s", exc)
            if self.error_count >= self._max_errors:
                self._alert(f"Ingest failures reached {self.error_count}: {exc}")

    def _alert(self, message: str) -> None:
        """Send alert via Slack."""
        send_slack_alert(self._slack_webhook, message, self._slack_channel)

    def start(self) -> None:
        """Start the MQTT reader loop."""
        self.running = True
        mqtt_cfg = self.cfg["mqtt"]

        # Initialize Snowpipe Streaming
        try:
            self._init_snowpipe()
        except Exception as exc:
            logger.error("Failed to initialize Snowpipe Streaming: %s", exc)
            self._alert(f"Snowpipe init failed: {exc}")
            raise

        # Initialize MQTT client (compatible with paho-mqtt v1 and v2)
        client_id = mqtt_cfg.get("client_id", "envirourban-snowflake-reader")
        try:
            self._client = mqtt.Client(
                client_id=client_id,
                callback_api_version=mqtt.CallbackAPIVersion.VERSION2,
            )
        except (AttributeError, TypeError):
            # paho-mqtt v1.x fallback
            self._client = mqtt.Client(client_id=client_id)
        self._client.on_connect = self._on_connect
        self._client.on_disconnect = self._on_disconnect
        self._client.on_message = self._on_message

        if mqtt_cfg.get("username"):
            self._client.username_pw_set(mqtt_cfg["username"], mqtt_cfg.get("password", ""))

        # Reconnect settings
        self._client.reconnect_delay_set(
            min_delay=mqtt_cfg.get("reconnect_delay_min", 1),
            max_delay=mqtt_cfg.get("reconnect_delay_max", 120),
        )

        logger.info("Connecting to MQTT broker %s:%d ...", mqtt_cfg["broker"], mqtt_cfg.get("port", 1883))
        try:
            self._client.connect(
                mqtt_cfg["broker"],
                port=mqtt_cfg.get("port", 1883),
                keepalive=mqtt_cfg.get("keepalive", 60),
            )
        except (ConnectionRefusedError, OSError, TimeoutError) as exc:
            logger.error("Cannot connect to MQTT broker %s:%d — %s",
                         mqtt_cfg["broker"], mqtt_cfg.get("port", 1883), exc)
            self._alert(f"MQTT broker unreachable: {mqtt_cfg['broker']}:{mqtt_cfg.get('port', 1883)} — {exc}")
            raise SystemExit(1) from exc

        # Blocking loop — exits on disconnect or stop()
        self._client.loop_forever()

    def stop(self) -> None:
        """Graceful shutdown."""
        logger.info("Shutting down MQTT reader (ingested %d messages)", self.message_count)
        self.running = False
        if self._client:
            self._client.disconnect()
        if self._channel:
            self._channel.close()
        if self._snowpipe_client:
            self._snowpipe_client.close()
        if hasattr(self, "_sf_conn"):
            self._sf_conn.close()


def main() -> None:
    parser = argparse.ArgumentParser(description="Enviro MQTT → Snowpipe Streaming reader")
    parser.add_argument("--config", "-c", help="Path to config.yaml")
    args = parser.parse_args()

    cfg = load_config(args.config)
    setup_logging(cfg)

    reader = EnviroMQTTReader(cfg)

    # Graceful shutdown on SIGINT/SIGTERM
    def _shutdown(signum: int, frame: Any) -> None:
        logger.info("Received signal %d, shutting down...", signum)
        reader.stop()
        sys.exit(0)

    signal.signal(signal.SIGINT, _shutdown)
    signal.signal(signal.SIGTERM, _shutdown)

    logger.info("Starting Enviro MQTT reader")
    try:
        reader.start()
    except KeyboardInterrupt:
        reader.stop()
    except Exception as exc:
        logger.critical("Fatal error: %s", exc)
        send_slack_alert(
            cfg.get("alerts", {}).get("slack_webhook", ""),
            f"Fatal error — reader stopped: {exc}",
        )
        raise


if __name__ == "__main__":
    main()
