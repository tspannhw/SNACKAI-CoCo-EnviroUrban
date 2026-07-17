# Testing Reference — EnviroUrban IoT Pipeline

This document is for CoCo agent context. It describes the testing strategy
so that future test-related tasks have grounding.

## Test Commands

```bash
./manage.sh test       # Run all tests (pytest + SQL validation)
./manage.sh validate   # Verify Snowflake objects exist
```

## Test Structure

### Unit Tests (`tests/test_mqtt_reader.py`)

Tests the MQTT message parsing logic without requiring live connections:
- Parses all 4 board types (Urban, Weather, Indoor, Grow)
- Handles malformed JSON gracefully
- Validates field mapping to superset schema
- Tests timestamp conversion
- Tests error alerting logic

### SQL Validation (`tests/test_sql.sql`)

Executes against live Snowflake to verify:
- Table exists with correct columns and clustering
- Views return expected structure
- UDFs compute correct values (known inputs → expected outputs)
- Tasks and alerts are configured
- Row timestamps are active

### Integration Tests (`tests/test_integration.py`)

End-to-end verification with mocked MQTT:
- Publishes test message to mock broker
- Verifies mqtt_reader parses and attempts insert
- Validates the row shape matches table schema

## Test Data

Test fixtures use known sensor values:
- Temperature: 22.5°C (standard room temp)
- Humidity: 45.2% (normal indoor)
- PM2.5: 12.0 µg/m³ (EPA "Good" category, AQI ~50)
- Pressure: 1013.25 hPa (standard atmosphere)

## Adding Tests

1. Unit tests: add to `tests/test_mqtt_reader.py` using pytest fixtures
2. SQL tests: add queries to `tests/test_sql.sql` (each must return rows to pass)
3. Integration: add scenarios to `tests/test_integration.py`

## CI/CD Considerations

- Tests run without MQTT broker access (mocked)
- SQL validation requires Snowflake connection (`tspann1`)
- Integration tests use pytest-mock for external dependencies
- No secrets in test files — use environment variables
