#!/usr/bin/env python3
"""Enviro Urban API Server — serves live Snowflake data to the React app.

Provides REST endpoints for sensor readings, historical data, and device status.
Uses key-pair auth from ~/.snowflake/connections.toml.

Usage:
    python api_server.py                    # default port 8080
    API_PORT=9090 python api_server.py      # custom port
"""

from __future__ import annotations

import json
import os
import tomllib
from http.server import HTTPServer, BaseHTTPRequestHandler
from urllib.parse import urlparse, parse_qs

import snowflake.connector
from cryptography.hazmat.primitives import serialization


def get_snowflake_connection():
    """Create Snowflake connection using key-pair auth from connections.toml."""
    conn_name = os.environ.get("SNOW_CONNECTION", "tspann1")
    conn_toml = os.path.expanduser("~/.snowflake/connections.toml")

    conn_cfg = {}
    if os.path.exists(conn_toml):
        with open(conn_toml, "rb") as f:
            conn_cfg = tomllib.load(f).get(conn_name, {})

    key_path = os.path.expanduser(
        conn_cfg.get("private_key_path",
                     os.environ.get("SNOWFLAKE_PRIVATE_KEY_PATH",
                                    "~/.snowflake/keys/snowflake_private_key.p8"))
    )
    with open(key_path, "rb") as f:
        private_key = serialization.load_pem_private_key(f.read(), password=None)
    pk_bytes = private_key.private_bytes(
        encoding=serialization.Encoding.DER,
        format=serialization.PrivateFormat.PKCS8,
        encryption_algorithm=serialization.NoEncryption(),
    )

    return snowflake.connector.connect(
        account=conn_cfg.get("account", os.environ.get("SNOWFLAKE_ACCOUNT", "SFSENORTHAMERICA-TSPANN-AWS1")),
        user=conn_cfg.get("user", os.environ.get("SNOWFLAKE_USER", "kafkaguy")),
        private_key=pk_bytes,
        role=conn_cfg.get("role", os.environ.get("SNOWFLAKE_ROLE", "ACCOUNTADMIN")),
        warehouse=conn_cfg.get("warehouse", os.environ.get("SNOWFLAKE_WAREHOUSE", "INGEST")),
        database=os.environ.get("SNOWFLAKE_DATABASE", "IOT_LAB"),
        schema=os.environ.get("SNOWFLAKE_SCHEMA", "SENSORS"),
    )


def query_to_dicts(conn, sql: str) -> list[dict]:
    """Execute SQL and return list of dicts."""
    cur = conn.cursor()
    try:
        cur.execute(sql)
        cols = [desc[0].lower() for desc in cur.description]
        return [dict(zip(cols, row)) for row in cur.fetchall()]
    finally:
        cur.close()


class APIHandler(BaseHTTPRequestHandler):
    conn = None

    def do_GET(self):
        parsed = urlparse(self.path)
        path = parsed.path
        params = parse_qs(parsed.query)

        try:
            if path == "/api/sensors/latest":
                data = self.get_latest_readings()
            elif path == "/api/sensors/history":
                hours = int(params.get("hours", [24])[0])
                data = self.get_historical_data(hours)
            elif path == "/api/devices":
                data = self.get_devices()
            elif path == "/api/health":
                data = {"status": "ok", "connection": "snowflake"}
            else:
                self.send_error(404, "Not found")
                return

            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Access-Control-Allow-Origin", "*")
            self.end_headers()
            self.wfile.write(json.dumps(data, default=str).encode())
        except Exception as e:
            self.send_response(500)
            self.send_header("Content-Type", "application/json")
            self.send_header("Access-Control-Allow-Origin", "*")
            self.end_headers()
            self.wfile.write(json.dumps({"error": str(e)}).encode())

    def do_OPTIONS(self):
        self.send_response(200)
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Methods", "GET, OPTIONS")
        self.send_header("Access-Control-Allow-Headers", "Content-Type")
        self.end_headers()

    def get_latest_readings(self) -> list[dict]:
        return query_to_dicts(self.__class__.conn, """
            SELECT
                NICKNAME, MODEL, UID, READING_TS,
                TEMPERATURE_C AS temperature,
                HUMIDITY_PCT AS humidity,
                PRESSURE_HPA AS pressure,
                NOISE_DB AS noise,
                PM1_UG_M3 AS pm1,
                PM2_5_UG_M3 AS pm2_5,
                PM10_UG_M3 AS pm10,
                LUMINANCE_LUX AS luminance,
                WIND_SPEED_MS AS wind_speed,
                WIND_DIRECTION_DEG AS wind_direction,
                RAIN_MM AS rain,
                GAS_RESISTANCE_OHMS AS gas_resistance,
                AQI_RAW AS aqi,
                COLOR_TEMPERATURE_K AS color_temperature,
                MOISTURE_A, MOISTURE_B, MOISTURE_C
            FROM IOT_LAB.SENSORS.ENVIRO_READINGS
            QUALIFY ROW_NUMBER() OVER (PARTITION BY NICKNAME ORDER BY READING_TS DESC) = 1
            ORDER BY READING_TS DESC
        """)

    def get_historical_data(self, hours: int = 24) -> list[dict]:
        return query_to_dicts(self.__class__.conn, f"""
            SELECT
                DATE_TRUNC('hour', READING_TS) AS reading_ts,
                ROUND(AVG(TEMPERATURE_C), 1) AS temperature,
                ROUND(AVG(HUMIDITY_PCT), 1) AS humidity,
                ROUND(AVG(PRESSURE_HPA), 1) AS pressure,
                ROUND(AVG(PM2_5_UG_M3), 1) AS pm2_5,
                ROUND(AVG(NOISE_DB), 1) AS noise,
                COUNT(*) AS reading_count
            FROM IOT_LAB.SENSORS.ENVIRO_READINGS
            WHERE READING_TS >= DATEADD('hour', -{int(hours)}, CURRENT_TIMESTAMP())
            GROUP BY 1
            ORDER BY 1
        """)

    def get_devices(self) -> list[dict]:
        return query_to_dicts(self.__class__.conn, """
            SELECT
                NICKNAME,
                MODEL,
                UID,
                MAX(READING_TS) AS last_seen,
                COUNT(*) AS reading_count,
                DATEDIFF('minute', MAX(READING_TS), CURRENT_TIMESTAMP()) AS minutes_since_last
            FROM IOT_LAB.SENSORS.ENVIRO_READINGS
            GROUP BY NICKNAME, MODEL, UID
            ORDER BY last_seen DESC
        """)

    def log_message(self, format, *args):
        print(f"[API] {args[0]}")


def main():
    port = int(os.environ.get("API_PORT", "8080"))

    print(f"[API] Connecting to Snowflake...")
    APIHandler.conn = get_snowflake_connection()
    print(f"[API] Connected to IOT_LAB.SENSORS")

    server = HTTPServer(("0.0.0.0", port), APIHandler)
    print(f"[API] Serving on http://localhost:{port}")
    print(f"[API] Endpoints: /api/sensors/latest, /api/sensors/history, /api/devices, /api/health")

    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\n[API] Shutting down...")
        APIHandler.conn.close()
        server.shutdown()


if __name__ == "__main__":
    main()
