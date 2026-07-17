"""Unit tests for mqtt_reader.py parsing logic."""

import datetime
import json
import sys
from pathlib import Path
from unittest.mock import MagicMock, patch

import pytest

# Add scripts dir to path so we can import mqtt_reader
sys.path.insert(0, str(Path(__file__).parent.parent / "scripts"))

from mqtt_reader import (
    ALL_READING_FIELDS,
    FIELD_TO_COLUMN,
    SENSOR_FIELDS,
    EnviroMQTTReader,
    parse_enviro_payload,
    load_config,
    send_slack_alert,
)


# -- Fixtures ------------------------------------------------------------------


@pytest.fixture
def urban_payload():
    """Valid Enviro Urban MQTT payload."""
    return {
        "nickname": "office-south",
        "model": "urban",
        "uid": "e6614c311b987c35",
        "timestamp": "2025-01-15T10:30:00+00:00",
        "readings": {
            "temperature": 22.5,
            "humidity": 45.2,
            "pressure": 1013.25,
            "noise": 42.1,
            "pm1": 5.0,
            "pm2_5": 12.0,
            "pm10": 18.5,
        },
    }


@pytest.fixture
def weather_payload():
    """Valid Enviro Weather MQTT payload."""
    return {
        "nickname": "garden-north",
        "model": "weather",
        "uid": "a1b2c3d4e5f6a7b8",
        "timestamp": "2025-01-15T10:30:00+00:00",
        "readings": {
            "temperature": 8.3,
            "humidity": 78.5,
            "pressure": 1008.1,
            "luminance": 12000.0,
            "wind_speed": 5.2,
            "rain": 1.5,
            "rain_per_second": 0.02,
            "wind_direction": 225.0,
        },
    }


@pytest.fixture
def indoor_payload():
    """Valid Enviro Indoor MQTT payload."""
    return {
        "nickname": "living-room",
        "model": "indoor",
        "uid": "f1e2d3c4b5a6f7e8",
        "timestamp": "2025-01-15T10:30:00+00:00",
        "readings": {
            "temperature": 21.0,
            "humidity": 50.0,
            "pressure": 1012.5,
            "gas_resistance": 150000.0,
            "aqi": 1.2,
            "luminance": 350.0,
            "color_temperature": 4500.0,
        },
    }


@pytest.fixture
def grow_payload():
    """Valid Enviro Grow MQTT payload."""
    return {
        "nickname": "greenhouse-1",
        "model": "grow",
        "uid": "1a2b3c4d5e6f1a2b",
        "timestamp": "2025-01-15T10:30:00+00:00",
        "readings": {
            "temperature": 25.0,
            "humidity": 60.0,
            "pressure": 1010.0,
            "luminance": 8000.0,
            "moisture_a": 0.45,
            "moisture_b": 0.52,
            "moisture_c": 0.38,
        },
    }


# -- Tests: Payload Parsing ----------------------------------------------------


class TestParseEnviroPayload:
    """Tests for parse_enviro_payload function."""

    def test_parse_urban(self, urban_payload):
        """Urban board payload parsed correctly."""
        row = parse_enviro_payload(urban_payload)
        assert row is not None
        assert row["nickname"] == "office-south"
        assert row["model"] == "urban"
        assert row["uid"] == "e6614c311b987c35"
        assert row["temperature_c"] == 22.5
        assert row["humidity_pct"] == 45.2
        assert row["pressure_hpa"] == 1013.25
        assert row["noise_db"] == 42.1
        assert row["pm1_ug_m3"] == 5.0
        assert row["pm2_5_ug_m3"] == 12.0
        assert row["pm10_ug_m3"] == 18.5

    def test_parse_weather(self, weather_payload):
        """Weather board payload parsed correctly."""
        row = parse_enviro_payload(weather_payload)
        assert row is not None
        assert row["model"] == "weather"
        assert row["wind_speed_ms"] == 5.2
        assert row["rain_mm"] == 1.5
        assert row["wind_direction_deg"] == 225.0
        # Urban-only fields should be None
        assert row["noise_db"] is None
        assert row["pm2_5_ug_m3"] is None

    def test_parse_indoor(self, indoor_payload):
        """Indoor board payload parsed correctly."""
        row = parse_enviro_payload(indoor_payload)
        assert row is not None
        assert row["model"] == "indoor"
        assert row["gas_resistance_ohms"] == 150000.0
        assert row["aqi_raw"] == 1.2
        assert row["color_temperature_k"] == 4500.0
        # Outdoor-only fields should be None
        assert row["wind_speed_ms"] is None
        assert row["moisture_a"] is None

    def test_parse_grow(self, grow_payload):
        """Grow board payload parsed correctly."""
        row = parse_enviro_payload(grow_payload)
        assert row is not None
        assert row["model"] == "grow"
        assert row["moisture_a"] == 0.45
        assert row["moisture_b"] == 0.52
        assert row["moisture_c"] == 0.38
        # Non-grow fields should be None
        assert row["noise_db"] is None
        assert row["pm10_ug_m3"] is None

    def test_raw_data_preserved(self, urban_payload):
        """Full payload stored as raw_data JSON string."""
        row = parse_enviro_payload(urban_payload)
        assert row is not None
        raw = json.loads(row["raw_data"])
        assert raw["nickname"] == "office-south"
        assert raw["readings"]["temperature"] == 22.5

    def test_timestamp_parsing(self, urban_payload):
        """ISO timestamp parsed into reading_ts."""
        row = parse_enviro_payload(urban_payload)
        assert row is not None
        assert "2025-01-15" in row["reading_ts"]
        assert "10:30:00" in row["reading_ts"]

    def test_timestamp_fallback_on_invalid(self):
        """Invalid timestamp falls back to current UTC time."""
        payload = {
            "nickname": "test",
            "model": "urban",
            "uid": "abc",
            "timestamp": "not-a-date",
            "readings": {"temperature": 20.0},
        }
        row = parse_enviro_payload(payload)
        assert row is not None
        # Should have a valid ISO timestamp (current time)
        dt = datetime.datetime.fromisoformat(row["reading_ts"])
        assert dt.year >= 2025

    def test_ingest_ts_present(self, urban_payload):
        """Ingest timestamp added to row."""
        row = parse_enviro_payload(urban_payload)
        assert row is not None
        assert "ingest_ts" in row
        dt = datetime.datetime.fromisoformat(row["ingest_ts"])
        assert dt.year >= 2025

    def test_missing_readings_field(self):
        """Payload with empty readings returns row with all-None sensors."""
        payload = {
            "nickname": "test",
            "model": "urban",
            "uid": "abc",
            "timestamp": "2025-01-15T10:00:00Z",
            "readings": {},
        }
        row = parse_enviro_payload(payload)
        assert row is not None
        assert row["temperature_c"] is None
        assert row["humidity_pct"] is None

    def test_model_normalized_lowercase(self):
        """Model name is lowercased."""
        payload = {
            "nickname": "test",
            "model": "URBAN",
            "uid": "abc",
            "timestamp": "2025-01-15T10:00:00Z",
            "readings": {"temperature": 20.0},
        }
        row = parse_enviro_payload(payload)
        assert row is not None
        assert row["model"] == "urban"

    def test_non_numeric_reading_becomes_none(self):
        """Non-numeric sensor values become None."""
        payload = {
            "nickname": "test",
            "model": "urban",
            "uid": "abc",
            "timestamp": "2025-01-15T10:00:00Z",
            "readings": {"temperature": "hot", "humidity": 50.0},
        }
        row = parse_enviro_payload(payload)
        assert row is not None
        assert row["temperature_c"] is None
        assert row["humidity_pct"] == 50.0

    def test_all_reading_fields_present_in_output(self, urban_payload):
        """All table column fields appear in row dict (even if None)."""
        row = parse_enviro_payload(urban_payload)
        assert row is not None
        for field in ALL_READING_FIELDS:
            col_name = FIELD_TO_COLUMN[field]
            assert col_name in row


# -- Tests: Sensor Field Definitions -------------------------------------------


class TestSensorFields:
    """Tests for sensor field configuration."""

    def test_four_board_types(self):
        """All 4 board types defined."""
        assert set(SENSOR_FIELDS.keys()) == {"urban", "weather", "indoor", "grow"}

    def test_common_fields(self):
        """Temperature, humidity, pressure common to all boards."""
        for model, fields in SENSOR_FIELDS.items():
            assert "temperature" in fields, f"{model} missing temperature"
            assert "humidity" in fields, f"{model} missing humidity"
            assert "pressure" in fields, f"{model} missing pressure"

    def test_urban_unique_fields(self):
        """Urban has PM and noise sensors."""
        assert "pm1" in SENSOR_FIELDS["urban"]
        assert "pm2_5" in SENSOR_FIELDS["urban"]
        assert "pm10" in SENSOR_FIELDS["urban"]
        assert "noise" in SENSOR_FIELDS["urban"]

    def test_all_reading_fields_is_union(self):
        """ALL_READING_FIELDS is the sorted union of all board fields."""
        union = set()
        for fields in SENSOR_FIELDS.values():
            union.update(fields)
        assert set(ALL_READING_FIELDS) == union


# -- Tests: Slack Alert --------------------------------------------------------


class TestSlackAlert:
    """Tests for send_slack_alert."""

    @patch("mqtt_reader.requests.post")
    def test_alert_sends_post(self, mock_post):
        """Alert sends POST to webhook."""
        mock_post.return_value = MagicMock(status_code=200)
        send_slack_alert("https://hooks.slack.com/test", "test message")
        mock_post.assert_called_once()
        call_kwargs = mock_post.call_args
        assert "test message" in call_kwargs[1]["json"]["text"]

    @patch("mqtt_reader.requests.post")
    def test_alert_skipped_without_webhook(self, mock_post):
        """No request if webhook is empty."""
        send_slack_alert("", "test message")
        mock_post.assert_not_called()

    @patch("mqtt_reader.requests.post", side_effect=Exception("network error"))
    def test_alert_handles_exception(self, mock_post):
        """Network errors don't crash the reader."""
        # Should not raise
        send_slack_alert("https://hooks.slack.com/test", "test message")


# -- Tests: Config Loading -----------------------------------------------------


class TestLoadConfig:
    """Tests for load_config with env var overrides."""

    def test_loads_yaml(self, tmp_path):
        """Loads config from YAML file."""
        cfg_file = tmp_path / "config.yaml"
        cfg_file.write_text(
            "mqtt:\n  broker: localhost\n  port: 1883\nsnowflake:\n  account: test\n"
        )
        cfg = load_config(str(cfg_file))
        assert cfg["mqtt"]["broker"] == "localhost"
        assert cfg["mqtt"]["port"] == 1883

    def test_env_override(self, tmp_path, monkeypatch):
        """Environment variables override YAML values."""
        cfg_file = tmp_path / "config.yaml"
        cfg_file.write_text("mqtt:\n  broker: original\n  port: 1883\n")
        monkeypatch.setenv("MQTT_BROKER", "override-host")
        cfg = load_config(str(cfg_file))
        assert cfg["mqtt"]["broker"] == "override-host"

    def test_port_cast_to_int(self, tmp_path, monkeypatch):
        """MQTT_PORT env var is cast to integer."""
        cfg_file = tmp_path / "config.yaml"
        cfg_file.write_text("mqtt:\n  broker: test\n  port: 1883\n")
        monkeypatch.setenv("MQTT_PORT", "8883")
        cfg = load_config(str(cfg_file))
        assert cfg["mqtt"]["port"] == 8883
        assert isinstance(cfg["mqtt"]["port"], int)


# -- Tests: Connector Insert (PARSE_JSON for VARIANT) -------------------------


class TestConnectorInsert:
    """Tests for _insert_via_connector VARIANT handling."""

    def test_insert_uses_parse_json_for_raw_data(self, urban_payload):
        """Connector fallback wraps raw_data with PARSE_JSON(%s) in SELECT."""
        cfg = {
            "snowflake": {
                "account": "test",
                "user": "test",
                "private_key_path": "/tmp/fake.p8",
                "database": "IOT_LAB",
                "schema": "SENSORS",
                "table": "ENVIRO_READINGS",
            },
            "mqtt": {"broker": "localhost", "port": 1883, "topic": "t"},
            "alerts": {},
        }
        reader = EnviroMQTTReader(cfg)
        # Mock the connector
        mock_cursor = MagicMock()
        mock_conn = MagicMock()
        mock_conn.cursor.return_value = mock_cursor
        reader._sf_conn = mock_conn

        row = parse_enviro_payload(urban_payload)
        reader._insert_via_connector(row)

        # Verify the SQL uses INSERT INTO ... SELECT with PARSE_JSON
        sql_used = mock_cursor.execute.call_args[0][0]
        assert "PARSE_JSON(%s)" in sql_used
        assert "SELECT" in sql_used
        assert "VALUES" not in sql_used
        # Verify raw_data value is a JSON string passed to PARSE_JSON
        cols = list(row.keys())
        raw_data_idx = cols.index("raw_data")
        values_used = mock_cursor.execute.call_args[0][1]
        assert isinstance(values_used[raw_data_idx], str)
        json.loads(values_used[raw_data_idx])  # must be valid JSON
