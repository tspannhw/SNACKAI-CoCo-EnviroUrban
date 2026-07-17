-- =============================================================================
-- 01_table.sql — ENVIRO_READINGS table
-- Superset schema for all Pimoroni Enviro board types (Urban, Weather, Indoor, Grow)
-- Clustering: (MODEL, NICKNAME, READING_TS)
-- Row timestamp: READING_TS
-- Change tracking: ON, 90-day retention
-- =============================================================================

USE DATABASE IOT_LAB;
USE SCHEMA SENSORS;
USE WAREHOUSE INGEST;

CREATE OR REPLACE TABLE IOT_LAB.SENSORS.ENVIRO_READINGS (
    -- Identity / metadata
    READING_ID          NUMBER AUTOINCREMENT PRIMARY KEY,
    NICKNAME            VARCHAR(128)    NOT NULL COMMENT 'Device nickname from MQTT payload',
    MODEL               VARCHAR(32)     NOT NULL COMMENT 'Board model: urban, weather, indoor, grow',
    UID                 VARCHAR(64)     NOT NULL COMMENT 'Unique board identifier',
    READING_TS          TIMESTAMP_NTZ   NOT NULL COMMENT 'Timestamp from device payload',
    INGEST_TS           TIMESTAMP_NTZ   DEFAULT CURRENT_TIMESTAMP() COMMENT 'Server-side ingest timestamp',

    -- Common sensors (all boards)
    TEMPERATURE_C       FLOAT           COMMENT 'Temperature in Celsius',
    HUMIDITY_PCT        FLOAT           COMMENT 'Relative humidity percentage',
    PRESSURE_HPA        FLOAT           COMMENT 'Atmospheric pressure in hPa',

    -- Urban sensors
    NOISE_DB            FLOAT           COMMENT 'Noise level in dB (Urban only)',
    PM1_UG_M3           FLOAT           COMMENT 'PM1.0 µg/m³ (Urban only)',
    PM2_5_UG_M3         FLOAT           COMMENT 'PM2.5 µg/m³ (Urban only)',
    PM10_UG_M3          FLOAT           COMMENT 'PM10 µg/m³ (Urban only)',

    -- Weather sensors
    LUMINANCE_LUX       FLOAT           COMMENT 'Luminance in lux (Weather, Indoor, Grow)',
    WIND_SPEED_MS       FLOAT           COMMENT 'Wind speed m/s (Weather only)',
    WIND_DIRECTION_DEG  FLOAT           COMMENT 'Wind direction degrees (Weather only)',
    RAIN_MM             FLOAT           COMMENT 'Total rain mm (Weather only)',
    RAIN_PER_SECOND_MM  FLOAT           COMMENT 'Rain rate mm/s (Weather only)',

    -- Indoor sensors
    GAS_RESISTANCE_OHMS FLOAT           COMMENT 'Gas resistance Ohms (Indoor only)',
    AQI_RAW             FLOAT           COMMENT 'Raw AQI from BME688 (Indoor only)',
    COLOR_TEMPERATURE_K FLOAT           COMMENT 'Color temperature Kelvin (Indoor only)',

    -- Grow sensors
    MOISTURE_A          FLOAT           COMMENT 'Moisture channel A (Grow only)',
    MOISTURE_B          FLOAT           COMMENT 'Moisture channel B (Grow only)',
    MOISTURE_C          FLOAT           COMMENT 'Moisture channel C (Grow only)',

    -- Raw payload for replay/debugging
    RAW_DATA            VARIANT         COMMENT 'Full original JSON payload'
)
CLUSTER BY (MODEL, NICKNAME, READING_TS)
ENABLE_SCHEMA_EVOLUTION = TRUE
CHANGE_TRACKING = TRUE
DATA_RETENTION_TIME_IN_DAYS = 90
COMMENT = 'Pimoroni Enviro board readings ingested via Snowpipe Streaming v2. Superset schema covers Urban, Weather, Indoor, and Grow board types.'
;

-- Enable row timestamp for pipeline latency measurement
-- Exposes METADATA$ROW_LAST_COMMIT_TIME for ingestion latency tracking
ALTER TABLE IOT_LAB.SENSORS.ENVIRO_READINGS SET ROW_TIMESTAMP = TRUE;

-- Verify table was created
SELECT 'ENVIRO_READINGS table created successfully' AS status;
DESCRIBE TABLE IOT_LAB.SENSORS.ENVIRO_READINGS;
