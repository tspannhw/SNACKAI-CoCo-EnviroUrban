-- =============================================================================
-- 10_tasks.sql — Snowflake Tasks for periodic data quality and maintenance
-- Automated data quality checks, anomaly detection, storage purge
-- =============================================================================

USE DATABASE IOT_LAB;
USE SCHEMA SENSORS;
USE WAREHOUSE INGEST;

-- ---------------------------------------------------------------------------
-- Log tables for task results
-- ---------------------------------------------------------------------------
CREATE OR REPLACE TABLE IOT_LAB.SENSORS.DATA_QUALITY_LOG (
    CHECK_TS        TIMESTAMP_NTZ DEFAULT CURRENT_TIMESTAMP(),
    REPORT          VARIANT,
    QUALITY_SCORE   FLOAT
)
COMMENT = 'Historical log of data quality check results for trend analysis'
;

CREATE OR REPLACE TABLE IOT_LAB.SENSORS.ANOMALY_LOG (
    DETECTED_TS     TIMESTAMP_NTZ DEFAULT CURRENT_TIMESTAMP(),
    READING_ID      NUMBER,
    NICKNAME        VARCHAR,
    MODEL           VARCHAR,
    READING_TS      TIMESTAMP_NTZ,
    METRIC_NAME     VARCHAR,
    METRIC_VALUE    FLOAT,
    DEVICE_MEAN     FLOAT,
    DEVICE_STDDEV   FLOAT,
    ZSCORE          FLOAT,
    SEVERITY        VARCHAR
)
COMMENT = 'Log of detected anomalies from periodic anomaly detection runs'
;

-- ---------------------------------------------------------------------------
-- Task: Hourly data quality check
-- Calls SP_DATA_QUALITY_CHECK and logs result via INSERT + RESULT_SCAN
-- ---------------------------------------------------------------------------
CREATE OR REPLACE TASK IOT_LAB.SENSORS.TASK_DATA_QUALITY_HOURLY
  WAREHOUSE = INGEST
  SCHEDULE = '60 MINUTE'
  COMMENT = 'Runs data quality check every hour and logs the result'
  ALLOW_OVERLAPPING_EXECUTION = FALSE
AS
  CALL IOT_LAB.SENSORS.SP_DATA_QUALITY_CHECK(1);

-- ---------------------------------------------------------------------------
-- Task: Log quality results (chained after quality check)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE TASK IOT_LAB.SENSORS.TASK_LOG_QUALITY_RESULT
  WAREHOUSE = INGEST
  COMMENT = 'Logs data quality check result from predecessor task'
  AFTER IOT_LAB.SENSORS.TASK_DATA_QUALITY_HOURLY
AS
  INSERT INTO IOT_LAB.SENSORS.DATA_QUALITY_LOG (CHECK_TS, REPORT, QUALITY_SCORE)
    SELECT CURRENT_TIMESTAMP(), *,
           PARSE_JSON(*):"quality_score"::FLOAT
    FROM TABLE(RESULT_SCAN(LAST_QUERY_ID()));

-- ---------------------------------------------------------------------------
-- Task: Weekly raw data purge
-- Removes RAW_DATA VARIANT for records older than 30 days
-- ---------------------------------------------------------------------------
CREATE OR REPLACE TASK IOT_LAB.SENSORS.TASK_PURGE_RAW_DATA_WEEKLY
  WAREHOUSE = INGEST
  SCHEDULE = 'USING CRON 0 2 * * 0 America/New_York'
  COMMENT = 'Purges RAW_DATA column for records older than 30 days every Sunday at 2 AM ET'
  ALLOW_OVERLAPPING_EXECUTION = FALSE
AS
  CALL IOT_LAB.SENSORS.SP_PURGE_RAW_DATA(30);

-- ---------------------------------------------------------------------------
-- Task: Daily anomaly detection
-- Inserts detected anomalies into log table
-- ---------------------------------------------------------------------------
CREATE OR REPLACE TASK IOT_LAB.SENSORS.TASK_ANOMALY_DETECTION_DAILY
  WAREHOUSE = INGEST
  SCHEDULE = 'USING CRON 0 6 * * * America/New_York'
  COMMENT = 'Runs anomaly detection daily at 6 AM ET and logs results'
  ALLOW_OVERLAPPING_EXECUTION = FALSE
AS
  INSERT INTO IOT_LAB.SENSORS.ANOMALY_LOG
    (READING_ID, NICKNAME, MODEL, READING_TS, METRIC_NAME, METRIC_VALUE, DEVICE_MEAN, DEVICE_STDDEV, ZSCORE, SEVERITY)
  SELECT * FROM TABLE(IOT_LAB.SENSORS.SP_DETECT_ANOMALIES(24, 3.0));

-- ---------------------------------------------------------------------------
-- Note: Tasks are created SUSPENDED by default.
-- Resume when ready for production:
--   ALTER TASK IOT_LAB.SENSORS.TASK_LOG_QUALITY_RESULT RESUME;
--   ALTER TASK IOT_LAB.SENSORS.TASK_DATA_QUALITY_HOURLY RESUME;
--   ALTER TASK IOT_LAB.SENSORS.TASK_ANOMALY_DETECTION_DAILY RESUME;
--   ALTER TASK IOT_LAB.SENSORS.TASK_PURGE_RAW_DATA_WEEKLY RESUME;
-- ---------------------------------------------------------------------------

SELECT 'Tasks created successfully' AS status;
SHOW TASKS IN SCHEMA IOT_LAB.SENSORS;
