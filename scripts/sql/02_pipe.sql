-- =============================================================================
-- 02_pipe.sql — Snowpipe Streaming configuration
-- Default pipe object for the Snowpipe Streaming v2 SDK to target.
-- The SDK uses channel-based ingestion; this pipe object serves as the
-- logical container and enables monitoring/status queries.
-- =============================================================================

USE DATABASE IOT_LAB;
USE SCHEMA SENSORS;
USE WAREHOUSE INGEST;

-- Create a stage for any file-based fallback ingestion (JSON files from edge devices)
CREATE OR REPLACE STAGE IOT_LAB.SENSORS.ENVIRO_STAGE
    FILE_FORMAT = (TYPE = 'JSON' STRIP_OUTER_ARRAY = TRUE)
    COMMENT = 'Fallback stage for edge device JSON file uploads'
;

-- Snowpipe for file-based fallback (REST API edge devices)
CREATE OR REPLACE PIPE IOT_LAB.SENSORS.ENVIRO_PIPE
    AUTO_INGEST = FALSE
    COMMENT = 'Fallback file-based pipe for edge devices (Raspberry Pi, Jetson). Primary ingest uses Snowpipe Streaming v2 SDK channels.'
AS
COPY INTO IOT_LAB.SENSORS.ENVIRO_READINGS (
    NICKNAME,
    MODEL,
    UID,
    READING_TS,
    TEMPERATURE_C,
    HUMIDITY_PCT,
    PRESSURE_HPA,
    NOISE_DB,
    PM1_UG_M3,
    PM2_5_UG_M3,
    PM10_UG_M3,
    LUMINANCE_LUX,
    WIND_SPEED_MS,
    WIND_DIRECTION_DEG,
    RAIN_MM,
    RAIN_PER_SECOND_MM,
    GAS_RESISTANCE_OHMS,
    AQI_RAW,
    COLOR_TEMPERATURE_K,
    MOISTURE_A,
    MOISTURE_B,
    MOISTURE_C,
    RAW_DATA
)
FROM (
    SELECT
        $1:nickname::VARCHAR,
        $1:model::VARCHAR,
        $1:uid::VARCHAR,
        TRY_TO_TIMESTAMP_NTZ($1:timestamp::STRING, 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
        $1:readings.temperature::FLOAT,
        $1:readings.humidity::FLOAT,
        $1:readings.pressure::FLOAT,
        $1:readings.noise::FLOAT,
        $1:readings.pm1::FLOAT,
        $1:readings.pm2_5::FLOAT,
        $1:readings.pm10::FLOAT,
        $1:readings.luminance::FLOAT,
        $1:readings.wind_speed::FLOAT,
        $1:readings.wind_direction::FLOAT,
        $1:readings.rain::FLOAT,
        $1:readings.rain_per_second::FLOAT,
        $1:readings.gas_resistance::FLOAT,
        $1:readings.aqi::FLOAT,
        $1:readings.color_temperature::FLOAT,
        $1:readings.moisture_a::FLOAT,
        $1:readings.moisture_b::FLOAT,
        $1:readings.moisture_c::FLOAT,
        $1
    FROM @IOT_LAB.SENSORS.ENVIRO_STAGE
);

-- Verify pipe created
SELECT 'ENVIRO_PIPE created successfully' AS status;
SHOW PIPES LIKE 'ENVIRO_PIPE' IN SCHEMA IOT_LAB.SENSORS;
