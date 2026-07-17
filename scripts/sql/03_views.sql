-- =============================================================================
-- 03_views.sql — Analytical views
-- Latest readings per device, hourly aggregates, AQI classification
-- =============================================================================

USE DATABASE IOT_LAB;
USE SCHEMA SENSORS;
USE WAREHOUSE INGEST;

-- ---------------------------------------------------------------------------
-- View: Latest reading per device (most recent row per NICKNAME)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW IOT_LAB.SENSORS.V_ENVIRO_LATEST_READINGS
    COMMENT = 'Most recent reading from each Enviro device, one row per NICKNAME'
AS
WITH ranked AS (
    SELECT
        *,
        ROW_NUMBER() OVER (PARTITION BY NICKNAME ORDER BY READING_TS DESC) AS rn
    FROM IOT_LAB.SENSORS.ENVIRO_READINGS
)
SELECT
    READING_ID,
    NICKNAME,
    MODEL,
    UID,
    READING_TS,
    INGEST_TS,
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
    DATEDIFF('second', READING_TS, CURRENT_TIMESTAMP()) AS seconds_since_last_reading
FROM ranked
WHERE rn = 1
;

-- ---------------------------------------------------------------------------
-- View: Hourly aggregates per device
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW IOT_LAB.SENSORS.V_ENVIRO_HOURLY_AGGREGATES
    COMMENT = 'Hourly min/max/avg aggregates per device and model type'
AS
SELECT
    DATE_TRUNC('hour', READING_TS)          AS hour_ts,
    NICKNAME,
    MODEL,
    COUNT(*)                                AS reading_count,
    -- Temperature
    AVG(TEMPERATURE_C)                      AS avg_temperature_c,
    MIN(TEMPERATURE_C)                      AS min_temperature_c,
    MAX(TEMPERATURE_C)                      AS max_temperature_c,
    -- Humidity
    AVG(HUMIDITY_PCT)                       AS avg_humidity_pct,
    MIN(HUMIDITY_PCT)                       AS min_humidity_pct,
    MAX(HUMIDITY_PCT)                       AS max_humidity_pct,
    -- Pressure
    AVG(PRESSURE_HPA)                       AS avg_pressure_hpa,
    MIN(PRESSURE_HPA)                       AS min_pressure_hpa,
    MAX(PRESSURE_HPA)                       AS max_pressure_hpa,
    -- Air quality (Urban)
    AVG(PM2_5_UG_M3)                        AS avg_pm2_5,
    MAX(PM2_5_UG_M3)                        AS max_pm2_5,
    AVG(PM10_UG_M3)                         AS avg_pm10,
    AVG(NOISE_DB)                           AS avg_noise_db,
    MAX(NOISE_DB)                           AS max_noise_db,
    -- Light
    AVG(LUMINANCE_LUX)                      AS avg_luminance_lux,
    -- Wind/Rain (Weather)
    AVG(WIND_SPEED_MS)                      AS avg_wind_speed_ms,
    MAX(WIND_SPEED_MS)                      AS max_wind_speed_ms,
    MAX(RAIN_MM)                            AS max_rain_mm,
    -- Moisture (Grow)
    AVG(MOISTURE_A)                         AS avg_moisture_a,
    AVG(MOISTURE_B)                         AS avg_moisture_b,
    AVG(MOISTURE_C)                         AS avg_moisture_c
FROM IOT_LAB.SENSORS.ENVIRO_READINGS
GROUP BY DATE_TRUNC('hour', READING_TS), NICKNAME, MODEL
;

-- ---------------------------------------------------------------------------
-- View: AQI classification based on US EPA PM2.5 breakpoints
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW IOT_LAB.SENSORS.V_ENVIRO_AQI_CLASSIFICATION
    COMMENT = 'EPA AQI classification for Urban board PM2.5 readings'
AS
SELECT
    READING_ID,
    NICKNAME,
    READING_TS,
    PM2_5_UG_M3,
    PM10_UG_M3,
    CASE
        WHEN PM2_5_UG_M3 IS NULL THEN NULL
        WHEN PM2_5_UG_M3 <= 12.0  THEN 'Good'
        WHEN PM2_5_UG_M3 <= 35.4  THEN 'Moderate'
        WHEN PM2_5_UG_M3 <= 55.4  THEN 'Unhealthy for Sensitive Groups'
        WHEN PM2_5_UG_M3 <= 150.4 THEN 'Unhealthy'
        WHEN PM2_5_UG_M3 <= 250.4 THEN 'Very Unhealthy'
        ELSE 'Hazardous'
    END AS aqi_category,
    CASE
        WHEN PM2_5_UG_M3 IS NULL THEN NULL
        WHEN PM2_5_UG_M3 <= 12.0  THEN ROUND((50.0 / 12.0) * PM2_5_UG_M3, 0)
        WHEN PM2_5_UG_M3 <= 35.4  THEN ROUND(50 + ((50.0 / 23.4) * (PM2_5_UG_M3 - 12.1)), 0)
        WHEN PM2_5_UG_M3 <= 55.4  THEN ROUND(100 + ((50.0 / 20.0) * (PM2_5_UG_M3 - 35.5)), 0)
        WHEN PM2_5_UG_M3 <= 150.4 THEN ROUND(150 + ((50.0 / 95.0) * (PM2_5_UG_M3 - 55.5)), 0)
        WHEN PM2_5_UG_M3 <= 250.4 THEN ROUND(200 + ((100.0 / 100.0) * (PM2_5_UG_M3 - 150.5)), 0)
        ELSE ROUND(300 + ((200.0 / 249.6) * (PM2_5_UG_M3 - 250.5)), 0)
    END AS aqi_index,
    CASE
        WHEN PM2_5_UG_M3 IS NULL THEN NULL
        WHEN PM2_5_UG_M3 <= 12.0  THEN '#00E400'
        WHEN PM2_5_UG_M3 <= 35.4  THEN '#FFFF00'
        WHEN PM2_5_UG_M3 <= 55.4  THEN '#FF7E00'
        WHEN PM2_5_UG_M3 <= 150.4 THEN '#FF0000'
        WHEN PM2_5_UG_M3 <= 250.4 THEN '#8F3F97'
        ELSE '#7E0023'
    END AS aqi_color_hex
FROM IOT_LAB.SENSORS.ENVIRO_READINGS
WHERE MODEL = 'urban'
;

-- ---------------------------------------------------------------------------
-- View: Device health status
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW IOT_LAB.SENSORS.V_ENVIRO_DEVICE_HEALTH
    COMMENT = 'Device health: last seen, reading frequency, staleness'
AS
SELECT
    NICKNAME,
    MODEL,
    UID,
    MAX(READING_TS)                                             AS last_reading_ts,
    DATEDIFF('second', MAX(READING_TS), CURRENT_TIMESTAMP())    AS seconds_since_last,
    COUNT(*)                                                     AS total_readings,
    COUNT(DISTINCT DATE_TRUNC('hour', READING_TS))              AS active_hours,
    MIN(READING_TS)                                             AS first_seen,
    CASE
        WHEN DATEDIFF('minute', MAX(READING_TS), CURRENT_TIMESTAMP()) < 10  THEN 'ONLINE'
        WHEN DATEDIFF('minute', MAX(READING_TS), CURRENT_TIMESTAMP()) < 60  THEN 'STALE'
        ELSE 'OFFLINE'
    END AS device_status
FROM IOT_LAB.SENSORS.ENVIRO_READINGS
GROUP BY NICKNAME, MODEL, UID
;

SELECT 'Views created successfully' AS status;
