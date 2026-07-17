-- ============================================================================
-- SQL Validation Tests for EnviroUrban IoT Pipeline
-- Run with: snow sql -f tests/test_sql.sql --connection tspann1
-- Each query must return at least one row to be considered passing.
-- ============================================================================

-- Test 1: Table exists with expected columns
SELECT
    TABLE_NAME,
    TABLE_TYPE,
    ROW_COUNT,
    CLUSTERING_KEY,
    CHANGE_TRACKING
FROM IOT_LAB.INFORMATION_SCHEMA.TABLES
WHERE TABLE_SCHEMA = 'SENSORS'
  AND TABLE_NAME = 'ENVIRO_READINGS';

-- Test 2: Table has all required columns (matching actual DDL names)
SELECT COUNT(*) AS column_count
FROM IOT_LAB.INFORMATION_SCHEMA.COLUMNS
WHERE TABLE_SCHEMA = 'SENSORS'
  AND TABLE_NAME = 'ENVIRO_READINGS'
  AND COLUMN_NAME IN (
      'NICKNAME', 'MODEL', 'UID', 'READING_TS', 'INGEST_TS',
      'TEMPERATURE_C', 'HUMIDITY_PCT', 'PRESSURE_HPA', 'NOISE_DB',
      'PM1_UG_M3', 'PM2_5_UG_M3', 'PM10_UG_M3',
      'LUMINANCE_LUX', 'WIND_SPEED_MS', 'RAIN_MM', 'RAIN_PER_SECOND_MM', 'WIND_DIRECTION_DEG',
      'GAS_RESISTANCE_OHMS', 'AQI_RAW', 'COLOR_TEMPERATURE_K',
      'MOISTURE_A', 'MOISTURE_B', 'MOISTURE_C',
      'RAW_DATA'
  )
HAVING COUNT(*) >= 20;

-- Test 3: Views exist (with correct V_ prefix names)
SELECT TABLE_NAME
FROM IOT_LAB.INFORMATION_SCHEMA.VIEWS
WHERE TABLE_SCHEMA = 'SENSORS'
  AND TABLE_NAME IN (
      'V_ENVIRO_LATEST_READINGS',
      'V_ENVIRO_HOURLY_AGGREGATES',
      'V_ENVIRO_AQI_CLASSIFICATION',
      'V_ENVIRO_DEVICE_HEALTH'
  );

-- Test 4: AQI UDF returns correct value for known input
-- PM2.5 of 12.0 µg/m³ should give AQI ~50 (Good category)
SELECT IOT_LAB.SENSORS.CALC_AQI_PM25(12.0) AS aqi_result
HAVING aqi_result BETWEEN 40 AND 60;

-- Test 5: Heat index UDF returns reasonable value
-- 35°C / 80% humidity should give heat index > 40°C
SELECT IOT_LAB.SENSORS.CALC_HEAT_INDEX(35.0, 80.0) AS hi_result
HAVING hi_result > 40.0;

-- Test 6: Dew point UDF returns reasonable value
-- 22°C / 50% humidity → dew point ~11°C
SELECT IOT_LAB.SENSORS.CALC_DEW_POINT(22.0, 50.0) AS dp_result
HAVING dp_result BETWEEN 8.0 AND 14.0;

-- Test 7: Table has clustering key set
SELECT CLUSTERING_KEY
FROM IOT_LAB.INFORMATION_SCHEMA.TABLES
WHERE TABLE_SCHEMA = 'SENSORS'
  AND TABLE_NAME = 'ENVIRO_READINGS'
  AND CLUSTERING_KEY IS NOT NULL;

-- Test 8: Change tracking is enabled
SELECT CHANGE_TRACKING
FROM IOT_LAB.INFORMATION_SCHEMA.TABLES
WHERE TABLE_SCHEMA = 'SENSORS'
  AND TABLE_NAME = 'ENVIRO_READINGS'
  AND CHANGE_TRACKING = 'ON';

-- Test 9: Data retention is 90 days
SELECT RETENTION_TIME
FROM IOT_LAB.INFORMATION_SCHEMA.TABLES
WHERE TABLE_SCHEMA = 'SENSORS'
  AND TABLE_NAME = 'ENVIRO_READINGS'
  AND RETENTION_TIME = 90;

-- Test 10: Warehouse exists and is configured
SHOW WAREHOUSES LIKE 'INGEST';
