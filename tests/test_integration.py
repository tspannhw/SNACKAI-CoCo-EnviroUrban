"""Integration tests for EnviroUrban MQTT → Snowflake pipeline.

These tests use mocked MQTT and Snowpipe Streaming to verify end-to-end
message flow without requiring live broker or Snowflake connections.
"""

import datetime
import json
import sys
from pathlib import Path
from unittest.mock import MagicMock, patch, call

import pytest

sys.path.insert(0, str(Path(__file__).parent.parent / "scripts"))

from mqtt_reader import (
    EnviroMQTTReader,
    parse_enviro_payload,
    ALL_READING_FIELDS,
    FIELD_TO_COLUMN,
)


@pytest.fixture
def mock_config():
    """Minimal config for testing."""
    return {
        "mqtt": {
            "broker": "localhost",
            "port": 1883,
            "username": "test",
            "password": "test",
            "topic": "enviro/#",
            "client_id": "test-reader",
            "keepalive": 60,
            "reconnect_delay_min": 1,
            "reconnect_delay_max": 10,
        },
        "snowflake": {
            "account": "test-account",
            "user": "test-user",
            "private_key_path": "/tmp/fake_key.p8",
            "role": "ACCOUNTADMIN",
            "warehouse": "INGEST",
            "database": "IOT_LAB",
            "schema": "SENSORS",
            "table": "ENVIRO_READINGS",
            "pipe": "ENVIRO_READINGS_PIPE",
        },
        "alerts": {
            "slack_webhook": "",
            "channel": "#test",
            "alert_on_disconnect": True,
            "alert_on_parse_error": True,
            "max_errors_before_alert": 3,
        },
        "logging": {
            "level": "DEBUG",
            "format": "text",
        },
    }


@pytest.fixture
def sample_mqtt_messages():
    """MQTT messages simulating all 4 board types."""
    return [
        {
            "topic": "enviro/office-south",
            "payload": json.dumps({
                "nickname": "office-south",
                "model": "urban",
                "uid": "aaa111",
                "timestamp": "2025-06-15T14:00:00+00:00",
                "readings": {
                    "temperature": 23.1,
                    "humidity": 42.0,
                    "pressure": 1015.0,
                    "noise": 38.5,
                    "pm1": 3.0,
                    "pm2_5": 8.0,
                    "pm10": 15.0,
                },
            }),
        },
        {
            "topic": "enviro/garden-north",
            "payload": json.dumps({
                "nickname": "garden-north",
                "model": "weather",
                "uid": "bbb222",
                "timestamp": "2025-06-15T14:00:01+00:00",
                "readings": {
                    "temperature": 18.5,
                    "humidity": 65.0,
                    "pressure": 1012.0,
                    "luminance": 45000.0,
                    "wind_speed": 3.8,
                    "rain": 0.0,
                    "rain_per_second": 0.0,
                    "wind_direction": 180.0,
                },
            }),
        },
        {
            "topic": "enviro/living-room",
            "payload": json.dumps({
                "nickname": "living-room",
                "model": "indoor",
                "uid": "ccc333",
                "timestamp": "2025-06-15T14:00:02+00:00",
                "readings": {
                    "temperature": 21.5,
                    "humidity": 48.0,
                    "pressure": 1013.0,
                    "gas_resistance": 180000.0,
                    "aqi": 0.8,
                    "luminance": 200.0,
                    "color_temperature": 3800.0,
                },
            }),
        },
        {
            "topic": "enviro/greenhouse-1",
            "payload": json.dumps({
                "nickname": "greenhouse-1",
                "model": "grow",
                "uid": "ddd444",
                "timestamp": "2025-06-15T14:00:03+00:00",
                "readings": {
                    "temperature": 28.0,
                    "humidity": 72.0,
                    "pressure": 1011.0,
                    "luminance": 12000.0,
                    "moisture_a": 0.65,
                    "moisture_b": 0.58,
                    "moisture_c": 0.71,
                },
            }),
        },
    ]


# -- Integration Tests ---------------------------------------------------------


class TestEndToEndParsing:
    """Verify full message flow from MQTT payload to Snowflake row shape."""

    def test_all_board_types_produce_valid_rows(self, sample_mqtt_messages):
        """Each board type produces a row with all required columns."""
        for msg in sample_mqtt_messages:
            payload = json.loads(msg["payload"])
            row = parse_enviro_payload(payload)

            assert row is not None, f"Failed to parse {payload['model']}"

            # Required metadata fields
            assert row["nickname"]
            assert row["model"]
            assert row["uid"]
            assert row["reading_ts"]
            assert row["ingest_ts"]
            assert row["raw_data"]

            # All table column fields present
            for field in ALL_READING_FIELDS:
                col_name = FIELD_TO_COLUMN[field]
                assert col_name in row, f"Missing column {col_name} for {payload['model']}"

    def test_row_matches_table_schema(self, sample_mqtt_messages):
        """Parsed row has exactly the columns expected by ENVIRO_READINGS."""
        expected_meta = {"nickname", "model", "uid", "reading_ts", "ingest_ts", "raw_data"}
        expected_sensors = set(FIELD_TO_COLUMN.values())
        expected_columns = expected_meta | expected_sensors

        for msg in sample_mqtt_messages:
            payload = json.loads(msg["payload"])
            row = parse_enviro_payload(payload)
            assert row is not None
            assert set(row.keys()) == expected_columns

    def test_urban_pm_values_numeric(self, sample_mqtt_messages):
        """Urban board PM values are floats (not strings)."""
        urban_msg = sample_mqtt_messages[0]
        payload = json.loads(urban_msg["payload"])
        row = parse_enviro_payload(payload)
        assert row is not None
        assert isinstance(row["pm1_ug_m3"], float)
        assert isinstance(row["pm2_5_ug_m3"], float)
        assert isinstance(row["pm10_ug_m3"], float)

    def test_cross_board_null_isolation(self, sample_mqtt_messages):
        """Board-specific fields are None for other board types."""
        results = {}
        for msg in sample_mqtt_messages:
            payload = json.loads(msg["payload"])
            row = parse_enviro_payload(payload)
            results[payload["model"]] = row

        # Urban should not have moisture
        assert results["urban"]["moisture_a"] is None

        # Weather should not have PM
        assert results["weather"]["pm2_5_ug_m3"] is None

        # Indoor should not have wind
        assert results["indoor"]["wind_speed_ms"] is None

        # Grow should not have noise
        assert results["grow"]["noise_db"] is None


class TestMalformedMessages:
    """Verify graceful handling of malformed MQTT messages."""

    def test_empty_payload(self):
        """Empty dict returns row with defaults."""
        row = parse_enviro_payload({})
        assert row is not None
        assert row["nickname"] == "unknown"
        assert row["model"] == "unknown"

    def test_missing_readings_key(self):
        """Payload without readings still produces a row."""
        payload = {
            "nickname": "test",
            "model": "urban",
            "uid": "xyz",
            "timestamp": "2025-01-01T00:00:00Z",
        }
        row = parse_enviro_payload(payload)
        assert row is not None
        assert row["temperature_c"] is None

    def test_extra_unknown_fields_ignored(self):
        """Unknown fields in readings are ignored."""
        payload = {
            "nickname": "test",
            "model": "urban",
            "uid": "xyz",
            "timestamp": "2025-01-01T00:00:00Z",
            "readings": {
                "temperature": 20.0,
                "unknown_sensor": 999.0,
                "bogus": "data",
            },
        }
        row = parse_enviro_payload(payload)
        assert row is not None
        assert row["temperature_c"] == 20.0
        assert "unknown_sensor" not in row


class TestReaderInitialization:
    """Test EnviroMQTTReader class initialization."""

    @patch("mqtt_reader.SnowpipeStreamingClient", None)
    @patch("mqtt_reader.mqtt.Client")
    def test_reader_creates_mqtt_client(self, mock_mqtt_class, mock_config):
        """Reader initializes with config and creates MQTT client."""
        reader = EnviroMQTTReader(mock_config)
        assert reader.cfg == mock_config
        assert reader.running is False
        assert reader.error_count == 0
        assert reader.message_count == 0
