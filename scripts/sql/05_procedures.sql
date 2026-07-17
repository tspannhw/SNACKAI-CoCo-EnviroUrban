-- =============================================================================
-- 05_procedures.sql — Stored Procedures
-- Data quality check, anomaly detection, raw data purge
-- Uses $$ delimiters for snow sql -f compatibility
-- =============================================================================

USE DATABASE IOT_LAB;
USE SCHEMA SENSORS;
USE WAREHOUSE INGEST;

-- ---------------------------------------------------------------------------
-- Procedure: Data quality check
-- Validates recent readings for null rates, out-of-range values, duplicates
-- Returns a VARIANT report with quality metrics
-- ---------------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE IOT_LAB.SENSORS.SP_DATA_QUALITY_CHECK(
    P_LOOKBACK_HOURS NUMBER DEFAULT 24
)
RETURNS VARIANT
LANGUAGE SQL
COMMENT = 'Runs data quality checks on ENVIRO_READINGS. Returns JSON report.'
EXECUTE AS CALLER
AS
$$
BEGIN
    LET v_cutoff TIMESTAMP_NTZ := DATEADD('hour', -:P_LOOKBACK_HOURS, CURRENT_TIMESTAMP());
    LET v_total NUMBER := 0;
    LET v_null_temp NUMBER := 0;
    LET v_null_humidity NUMBER := 0;
    LET v_range_temp NUMBER := 0;
    LET v_range_humidity NUMBER := 0;
    LET v_range_pressure NUMBER := 0;
    LET v_duplicates NUMBER := 0;
    LET v_devices NUMBER := 0;
    LET v_null_temp_pct FLOAT := 0;
    LET v_null_hum_pct FLOAT := 0;
    LET v_quality_score FLOAT := 0;

    -- Total rows in window
    SELECT COUNT(*) INTO :v_total
    FROM IOT_LAB.SENSORS.ENVIRO_READINGS
    WHERE READING_TS >= :v_cutoff;

    -- Null rates for critical columns
    SELECT COUNT_IF(TEMPERATURE_C IS NULL), COUNT_IF(HUMIDITY_PCT IS NULL)
    INTO :v_null_temp, :v_null_humidity
    FROM IOT_LAB.SENSORS.ENVIRO_READINGS
    WHERE READING_TS >= :v_cutoff;

    -- Range violations (physically impossible values)
    SELECT
        COUNT_IF(TEMPERATURE_C < -60 OR TEMPERATURE_C > 70),
        COUNT_IF(HUMIDITY_PCT < 0 OR HUMIDITY_PCT > 100),
        COUNT_IF(PRESSURE_HPA < 850 OR PRESSURE_HPA > 1100)
    INTO :v_range_temp, :v_range_humidity, :v_range_pressure
    FROM IOT_LAB.SENSORS.ENVIRO_READINGS
    WHERE READING_TS >= :v_cutoff;

    -- Exact duplicates (same device, same timestamp)
    SELECT COUNT(*) INTO :v_duplicates
    FROM (
        SELECT NICKNAME, READING_TS, COUNT(*) AS cnt
        FROM IOT_LAB.SENSORS.ENVIRO_READINGS
        WHERE READING_TS >= :v_cutoff
        GROUP BY NICKNAME, READING_TS
        HAVING cnt > 1
    );

    -- Active devices
    SELECT COUNT(DISTINCT NICKNAME) INTO :v_devices
    FROM IOT_LAB.SENSORS.ENVIRO_READINGS
    WHERE READING_TS >= :v_cutoff;

    -- Compute percentages and quality score
    IF (:v_total > 0) THEN
        v_null_temp_pct := ROUND(:v_null_temp * 100.0 / :v_total, 2);
        v_null_hum_pct := ROUND(:v_null_humidity * 100.0 / :v_total, 2);
        v_quality_score := ROUND(100.0 - (
            (:v_null_temp + :v_null_humidity) * 5.0 / :v_total
            + (:v_range_temp + :v_range_humidity + :v_range_pressure) * 10.0 / :v_total
            + :v_duplicates * 2.0 / :v_total
        ), 1);
    END IF;

    RETURN OBJECT_CONSTRUCT(
        'check_timestamp', CURRENT_TIMESTAMP()::VARCHAR,
        'lookback_hours', :P_LOOKBACK_HOURS,
        'total_rows', :v_total,
        'active_devices', :v_devices,
        'null_temp_count', :v_null_temp,
        'null_humidity_count', :v_null_humidity,
        'null_temp_pct', :v_null_temp_pct,
        'null_humidity_pct', :v_null_hum_pct,
        'range_temp_violations', :v_range_temp,
        'range_humidity_violations', :v_range_humidity,
        'range_pressure_violations', :v_range_pressure,
        'duplicates', :v_duplicates,
        'quality_score', :v_quality_score
    );
END;
$$;

-- ---------------------------------------------------------------------------
-- Procedure: Anomaly detection using z-score
-- Identifies readings that deviate significantly from recent device history
-- ---------------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE IOT_LAB.SENSORS.SP_DETECT_ANOMALIES(
    P_LOOKBACK_HOURS NUMBER DEFAULT 24,
    P_ZSCORE_THRESHOLD FLOAT DEFAULT 3.0
)
RETURNS TABLE (
    READING_ID NUMBER,
    NICKNAME VARCHAR,
    MODEL VARCHAR,
    READING_TS TIMESTAMP_NTZ,
    METRIC_NAME VARCHAR,
    METRIC_VALUE FLOAT,
    DEVICE_MEAN FLOAT,
    DEVICE_STDDEV FLOAT,
    ZSCORE FLOAT,
    SEVERITY VARCHAR
)
LANGUAGE SQL
COMMENT = 'Detects anomalous sensor readings using z-score deviation from device mean.'
EXECUTE AS CALLER
AS
$$
BEGIN
    LET v_cutoff TIMESTAMP_NTZ := DATEADD('hour', -:P_LOOKBACK_HOURS, CURRENT_TIMESTAMP());
    LET v_threshold FLOAT := :P_ZSCORE_THRESHOLD;

    LET res RESULTSET := (
        WITH device_stats AS (
            SELECT
                NICKNAME,
                AVG(TEMPERATURE_C) AS mean_temp,
                STDDEV(TEMPERATURE_C) AS std_temp,
                AVG(HUMIDITY_PCT) AS mean_humidity,
                STDDEV(HUMIDITY_PCT) AS std_humidity,
                AVG(PM2_5_UG_M3) AS mean_pm25,
                STDDEV(PM2_5_UG_M3) AS std_pm25
            FROM IOT_LAB.SENSORS.ENVIRO_READINGS
            WHERE READING_TS >= :v_cutoff
            GROUP BY NICKNAME
            HAVING COUNT(*) >= 10
        ),
        anomalies AS (
            -- Temperature anomalies
            SELECT
                r.READING_ID, r.NICKNAME, r.MODEL, r.READING_TS,
                'temperature_c' AS metric_name,
                r.TEMPERATURE_C AS metric_value,
                s.mean_temp AS device_mean,
                s.std_temp AS device_stddev,
                ABS(r.TEMPERATURE_C - s.mean_temp) / s.std_temp AS zscore
            FROM IOT_LAB.SENSORS.ENVIRO_READINGS r
            JOIN device_stats s ON r.NICKNAME = s.NICKNAME
            WHERE r.READING_TS >= :v_cutoff AND s.std_temp > 0
              AND ABS(r.TEMPERATURE_C - s.mean_temp) / s.std_temp >= :v_threshold

            UNION ALL

            -- Humidity anomalies
            SELECT
                r.READING_ID, r.NICKNAME, r.MODEL, r.READING_TS,
                'humidity_pct' AS metric_name,
                r.HUMIDITY_PCT AS metric_value,
                s.mean_humidity AS device_mean,
                s.std_humidity AS device_stddev,
                ABS(r.HUMIDITY_PCT - s.mean_humidity) / s.std_humidity AS zscore
            FROM IOT_LAB.SENSORS.ENVIRO_READINGS r
            JOIN device_stats s ON r.NICKNAME = s.NICKNAME
            WHERE r.READING_TS >= :v_cutoff AND s.std_humidity > 0
              AND ABS(r.HUMIDITY_PCT - s.mean_humidity) / s.std_humidity >= :v_threshold

            UNION ALL

            -- PM2.5 anomalies (Urban boards only)
            SELECT
                r.READING_ID, r.NICKNAME, r.MODEL, r.READING_TS,
                'pm2_5_ug_m3' AS metric_name,
                r.PM2_5_UG_M3 AS metric_value,
                s.mean_pm25 AS device_mean,
                s.std_pm25 AS device_stddev,
                ABS(r.PM2_5_UG_M3 - s.mean_pm25) / s.std_pm25 AS zscore
            FROM IOT_LAB.SENSORS.ENVIRO_READINGS r
            JOIN device_stats s ON r.NICKNAME = s.NICKNAME
            WHERE r.READING_TS >= :v_cutoff AND r.MODEL = 'urban' AND s.std_pm25 > 0
              AND ABS(r.PM2_5_UG_M3 - s.mean_pm25) / s.std_pm25 >= :v_threshold
        )
        SELECT
            READING_ID, NICKNAME, MODEL, READING_TS,
            metric_name AS METRIC_NAME,
            metric_value AS METRIC_VALUE,
            device_mean AS DEVICE_MEAN,
            device_stddev AS DEVICE_STDDEV,
            zscore AS ZSCORE,
            IFF(zscore >= 5.0, 'CRITICAL', IFF(zscore >= 4.0, 'HIGH', 'MEDIUM')) AS SEVERITY
        FROM anomalies
        ORDER BY zscore DESC
    );

    RETURN TABLE(res);
END;
$$;

-- ---------------------------------------------------------------------------
-- Procedure: Purge old raw data (keep structured columns, clear RAW_DATA)
-- Saves storage for records older than N days
-- ---------------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE IOT_LAB.SENSORS.SP_PURGE_RAW_DATA(
    P_RETENTION_DAYS NUMBER DEFAULT 30
)
RETURNS VARCHAR
LANGUAGE SQL
COMMENT = 'Nullifies RAW_DATA column for records older than P_RETENTION_DAYS to save storage.'
EXECUTE AS CALLER
AS
$$
BEGIN
    LET v_cutoff TIMESTAMP_NTZ := DATEADD('day', -:P_RETENTION_DAYS, CURRENT_TIMESTAMP());
    LET v_count NUMBER := 0;

    SELECT COUNT(*) INTO :v_count
    FROM IOT_LAB.SENSORS.ENVIRO_READINGS
    WHERE READING_TS < :v_cutoff AND RAW_DATA IS NOT NULL;

    UPDATE IOT_LAB.SENSORS.ENVIRO_READINGS
    SET RAW_DATA = NULL
    WHERE READING_TS < :v_cutoff AND RAW_DATA IS NOT NULL;

    RETURN 'Purged RAW_DATA for ' || :v_count::VARCHAR || ' rows older than ' || :P_RETENTION_DAYS::VARCHAR || ' days';
END;
$$;

SELECT 'Procedures created successfully' AS status;
