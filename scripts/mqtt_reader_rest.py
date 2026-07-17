#!/usr/bin/env python3
"""Enviro Urban MQTT → Snowflake REST API reader for edge devices.

Alternative to mqtt_reader.py for Raspberry Pi, NVIDIA Jetson, and other edge
devices where the Snowpipe Streaming SDK may not be available. Uses the
Snowflake SQL REST API to insert rows via INSERT statements.

Per AGENTS.md: "Default to SDK, use REST API if on Raspberry Pi, NVIDIA Jetson or Edge"

Usage:
    python mqtt_reader_rest.py
    python mqtt_reader_rest.py --config /path/to/config.yaml
"""

from __future__ import annotations

import argparse
import datetime
import hashlib
import json
import logging
import os
import signal
import sys
import time
from base64 import b64encode
from pathlib import Path
from typing import Any
from urllib.parse import quote_plus

import paho.mqtt.client as mqtt
import requests
import yaml
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import padding

# Reuse parser logic from main reader
from mqtt_reader import (
    ALL_READING_FIELDS,
    load_config,
    parse_enviro_payload,
    send_slack_alert,
    setup_logging,
)

logger = logging.getLogger("enviro_mqtt_reader_rest")


def _generate_jwt_token(account: str, user: str, private_key_path: str) -> str:
    """Generate a Snowflake JWT token for key-pair authentication.

    Uses the RS256 algorithm per Snowflake's key-pair auth specification.
    """
    import jwt as pyjwt

    expanded = os.path.expanduser(private_key_path)
    with open(expanded, "rb") as f:
        private_key = serialization.load_pem_private_key(f.read(), password=None)

    # Snowflake account identifier (without region suffix for JWT)
    account_upper = account.upper().split(".")[0]
    user_upper = user.upper()
    qualified_username = f"{account_upper}.{user_upper}"

    # Public key fingerprint for the JWT
    public_key = private_key.public_key()
    public_key_der = public_key.public_bytes(
        encoding=serialization.Encoding.DER,
        format=serialization.PublicFormat.SubjectPublicKeyInfo,
    )
    sha256_hash = hashlib.sha256(public_key_der).digest()
    public_key_fp = "SHA256:" + b64encode(sha256_hash).decode("utf-8")

    now = datetime.datetime.now(datetime.timezone.utc)
    payload = {
        "iss": f"{qualified_username}.{public_key_fp}",
        "sub": qualified_username,
        "iat": now,
        "exp": now + datetime.timedelta(minutes=59),
    }

    token = pyjwt.encode(payload, private_key, algorithm="RS256")
    return token


class SnowflakeRESTIngestor:
    """Inserts rows into Snowflake via the SQL REST API."""

    def __init__(self, cfg: dict[str, Any]) -> None:
        sf_cfg = cfg["snowflake"]
        self.account = sf_cfg["account"]
        self.user = sf_cfg["user"]
        self.private_key_path = sf_cfg["private_key_path"]
        self.role = sf_cfg.get("role", "ACCOUNTADMIN")
        self.warehouse = sf_cfg.get("warehouse", "INGEST")
        self.database = sf_cfg["database"]
        self.schema = sf_cfg["schema"]
        self.table = sf_cfg["table"]

        # Derive API endpoint from account
        # Account format: ORG-ACCOUNT or ORG-ACCOUNT.region.cloud
        account_parts = self.account.lower().replace("_", "-")
        self.api_url = f"https://{account_parts}.snowflakecomputing.com/api/v2/statements"

        self._token: str | None = None
        self._token_expiry: datetime.datetime | None = None
        self._batch: list[dict[str, Any]] = []
        self._batch_size = cfg.get("rest", {}).get("batch_size", 10)
        self._flush_interval = cfg.get("rest", {}).get("flush_interval_seconds", 5)
        self._last_flush = time.time()

    def _get_token(self) -> str:
        """Get or refresh JWT token."""
        now = datetime.datetime.now(datetime.timezone.utc)
        if self._token and self._token_expiry and now < self._token_expiry:
            return self._token

        self._token = _generate_jwt_token(self.account, self.user, self.private_key_path)
        self._token_expiry = now + datetime.timedelta(minutes=55)
        logger.debug("JWT token refreshed")
        return self._token

    def insert_row(self, row: dict[str, Any]) -> None:
        """Buffer a row for batch insert."""
        self._batch.append(row)
        if len(self._batch) >= self._batch_size or (time.time() - self._last_flush) > self._flush_interval:
            self.flush()

    def flush(self) -> None:
        """Flush the current batch via REST API INSERT."""
        if not self._batch:
            return

        rows = self._batch[:]
        self._batch.clear()
        self._last_flush = time.time()

        table_fqn = f"{self.database}.{self.schema}.{self.table}"
        columns = list(rows[0].keys())
        col_list = ", ".join(columns)

        # Build SELECT clause with bindings (cannot use PARSE_JSON inside VALUES)
        value_rows = []
        bindings = {}
        bind_idx = 1
        for row in rows:
            placeholders = []
            for col in columns:
                val = row.get(col)
                if val is None:
                    bindings[str(bind_idx)] = {"type": "TEXT", "value": None}
                elif isinstance(val, float):
                    bindings[str(bind_idx)] = {"type": "REAL", "value": str(val)}
                else:
                    bindings[str(bind_idx)] = {"type": "TEXT", "value": str(val)}
                # Wrap VARIANT columns with PARSE_JSON
                if col == "raw_data":
                    placeholders.append("PARSE_JSON(?)")
                else:
                    placeholders.append("?")
                bind_idx += 1
            value_rows.append(f"SELECT {', '.join(placeholders)}")

        union_clause = " UNION ALL ".join(value_rows)
        sql = f"INSERT INTO {table_fqn} ({col_list}) {union_clause}"

        token = self._get_token()
        headers = {
            "Authorization": f"Bearer {token}",
            "Content-Type": "application/json",
            "Accept": "application/json",
            "X-Snowflake-Authorization-Token-Type": "KEYPAIR_JWT",
        }
        body = {
            "statement": sql,
            "timeout": 60,
            "role": self.role,
            "warehouse": self.warehouse,
            "database": self.database,
            "schema": self.schema,
            "bindings": bindings,
        }

        try:
            resp = requests.post(self.api_url, headers=headers, json=body, timeout=30)
            if resp.status_code in (200, 202):
                logger.debug("Flushed %d rows via REST API", len(rows))
            else:
                logger.error("REST API insert failed (%d): %s", resp.status_code, resp.text[:500])
                raise RuntimeError(f"REST API error: {resp.status_code}")
        except requests.exceptions.RequestException as exc:
            logger.error("REST API request failed: %s", exc)
            raise

    def close(self) -> None:
        """Flush remaining rows on shutdown."""
        self.flush()


class EnviroMQTTReaderREST:
    """MQTT subscriber using Snowflake REST API for edge deployment."""

    def __init__(self, cfg: dict[str, Any]) -> None:
        self.cfg = cfg
        self.running = False
        self.error_count = 0
        self.message_count = 0
        self._client: mqtt.Client | None = None
        self._ingestor: SnowflakeRESTIngestor | None = None

        alert_cfg = cfg.get("alerts", {})
        self._slack_webhook = alert_cfg.get("slack_webhook", "")
        self._slack_channel = alert_cfg.get("channel", "#edge-alerts")
        self._max_errors = alert_cfg.get("max_errors_before_alert", 3)

    def _on_connect(self, client: mqtt.Client, userdata: Any, flags: Any, rc: int, properties: Any = None) -> None:
        if rc == 0:
            topic = self.cfg["mqtt"]["topic"]
            client.subscribe(topic)
            logger.info("Connected to MQTT broker, subscribed to %s", topic)
            self.error_count = 0
        else:
            logger.error("MQTT connect failed with code %d", rc)

    def _on_disconnect(self, client: mqtt.Client, userdata: Any, rc: int, properties: Any = None) -> None:
        if rc != 0:
            logger.warning("Unexpected MQTT disconnect (rc=%d)", rc)
            send_slack_alert(self._slack_webhook, f"MQTT disconnected (rc={rc})", self._slack_channel)

    def _on_message(self, client: mqtt.Client, userdata: Any, msg: mqtt.MQTTMessage) -> None:
        try:
            payload = json.loads(msg.payload.decode("utf-8"))
        except (json.JSONDecodeError, UnicodeDecodeError) as exc:
            self.error_count += 1
            logger.error("Invalid JSON on %s: %s", msg.topic, exc)
            return

        row = parse_enviro_payload(payload)
        if row is None:
            self.error_count += 1
            return

        try:
            self._ingestor.insert_row(row)
            self.message_count += 1
            if self.message_count % 50 == 0:
                logger.info("Ingested %d messages via REST", self.message_count)
        except Exception as exc:
            self.error_count += 1
            logger.error("REST ingest failed: %s", exc)
            if self.error_count >= self._max_errors:
                send_slack_alert(self._slack_webhook, f"REST ingest failures: {exc}", self._slack_channel)

    def start(self) -> None:
        """Start MQTT reader with REST API ingest."""
        self.running = True
        mqtt_cfg = self.cfg["mqtt"]

        self._ingestor = SnowflakeRESTIngestor(self.cfg)

        self._client = mqtt.Client(
            client_id=mqtt_cfg.get("client_id", "envirourban-edge-reader"),
            callback_api_version=mqtt.CallbackAPIVersion.VERSION2,
        )
        self._client.on_connect = self._on_connect
        self._client.on_disconnect = self._on_disconnect
        self._client.on_message = self._on_message

        if mqtt_cfg.get("username"):
            self._client.username_pw_set(mqtt_cfg["username"], mqtt_cfg.get("password", ""))

        self._client.reconnect_delay_set(
            min_delay=mqtt_cfg.get("reconnect_delay_min", 1),
            max_delay=mqtt_cfg.get("reconnect_delay_max", 120),
        )

        logger.info("Connecting to MQTT broker %s:%d (REST mode)", mqtt_cfg["broker"], mqtt_cfg.get("port", 1883))
        self._client.connect(mqtt_cfg["broker"], port=mqtt_cfg.get("port", 1883), keepalive=mqtt_cfg.get("keepalive", 60))
        self._client.loop_forever()

    def stop(self) -> None:
        """Graceful shutdown."""
        logger.info("Shutting down REST reader (ingested %d messages)", self.message_count)
        self.running = False
        if self._client:
            self._client.disconnect()
        if self._ingestor:
            self._ingestor.close()


def main() -> None:
    parser = argparse.ArgumentParser(description="Enviro MQTT → Snowflake REST API reader (edge devices)")
    parser.add_argument("--config", "-c", help="Path to config.yaml")
    args = parser.parse_args()

    cfg = load_config(args.config)
    setup_logging(cfg)

    reader = EnviroMQTTReaderREST(cfg)

    def _shutdown(signum: int, frame: Any) -> None:
        logger.info("Received signal %d, shutting down...", signum)
        reader.stop()
        sys.exit(0)

    signal.signal(signal.SIGINT, _shutdown)
    signal.signal(signal.SIGTERM, _shutdown)

    logger.info("Starting Enviro MQTT reader (REST API mode for edge)")
    try:
        reader.start()
    except KeyboardInterrupt:
        reader.stop()
    except Exception as exc:
        logger.critical("Fatal error: %s", exc)
        send_slack_alert(cfg.get("alerts", {}).get("slack_webhook", ""), f"Fatal: {exc}")
        raise


if __name__ == "__main__":
    main()
