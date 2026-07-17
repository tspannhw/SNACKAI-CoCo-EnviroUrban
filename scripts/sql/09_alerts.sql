-- =============================================================================
-- 09_alerts.sql — Budget alerts, warehouse monitors, anomaly notifications
-- Cost checks, monitoring, and alerting infrastructure
-- =============================================================================

USE DATABASE IOT_LAB;
USE SCHEMA SENSORS;
USE WAREHOUSE INGEST;

-- ---------------------------------------------------------------------------
-- Notification Integration: Slack webhook for alerts
-- ---------------------------------------------------------------------------
CREATE OR REPLACE NOTIFICATION INTEGRATION ENVIRO_SLACK_ALERTS
  TYPE = WEBHOOK
  ENABLED = TRUE
  WEBHOOK_URL = 'https://hooks.slack.com/services/YOUR/WEBHOOK/TOKEN'  -- Replace with your Slack webhook URL
  WEBHOOK_BODY_TEMPLATE = '{
    "text": "🌡️ EnviroUrban Alert: <SNOWFLAKE_WEBHOOK_MESSAGE>"
  }'
  WEBHOOK_HEADERS = ('Content-Type'='application/json')
  COMMENT = 'Slack notification integration for EnviroUrban alerts to #edge-alerts channel'
;

-- ---------------------------------------------------------------------------
-- Resource Monitor: INGEST warehouse credit limit
-- ---------------------------------------------------------------------------
CREATE OR REPLACE RESOURCE MONITOR ENVIRO_INGEST_MONITOR
  WITH
    CREDIT_QUOTA = 50
    FREQUENCY = MONTHLY
    START_TIMESTAMP = IMMEDIATELY
    TRIGGERS
      ON 75 PERCENT DO NOTIFY
      ON 90 PERCENT DO NOTIFY
      ON 100 PERCENT DO SUSPEND
;

-- Attach monitor to INGEST warehouse
ALTER WAREHOUSE INGEST SET RESOURCE_MONITOR = ENVIRO_INGEST_MONITOR;

-- ---------------------------------------------------------------------------
-- Alert: Device offline for more than 30 minutes
-- ---------------------------------------------------------------------------
CREATE OR REPLACE ALERT IOT_LAB.SENSORS.ALERT_DEVICE_OFFLINE
  WAREHOUSE = INGEST
  SCHEDULE = '10 MINUTE'
  COMMENT = 'Fires when any Enviro device has not reported in 30+ minutes'
  IF (EXISTS (
    SELECT NICKNAME, MODEL,
           DATEDIFF('minute', MAX(READING_TS), CURRENT_TIMESTAMP()) AS minutes_offline
    FROM IOT_LAB.SENSORS.ENVIRO_READINGS
    GROUP BY NICKNAME, MODEL
    HAVING minutes_offline > 30 AND minutes_offline <= 40
  ))
  THEN
    CALL SYSTEM$SEND_SNOWFLAKE_NOTIFICATION(
      INTEGRATION_NAME => 'ENVIRO_SLACK_ALERTS',
      MSG => (
        SELECT LISTAGG(NICKNAME || ' (' || MODEL || ') offline for ' || minutes_offline || ' min', ', ')
        FROM (
          SELECT NICKNAME, MODEL,
                 DATEDIFF('minute', MAX(READING_TS), CURRENT_TIMESTAMP()) AS minutes_offline
          FROM IOT_LAB.SENSORS.ENVIRO_READINGS
          GROUP BY NICKNAME, MODEL
          HAVING minutes_offline > 30 AND minutes_offline <= 40
        )
      )
    )
;

-- ---------------------------------------------------------------------------
-- Alert: Air quality exceeds unhealthy threshold (AQI > 150)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE ALERT IOT_LAB.SENSORS.ALERT_AIR_QUALITY_UNHEALTHY
  WAREHOUSE = INGEST
  SCHEDULE = '5 MINUTE'
  COMMENT = 'Fires when PM2.5 readings indicate unhealthy air quality (AQI > 150)'
  IF (EXISTS (
    SELECT NICKNAME, PM2_5_UG_M3
    FROM IOT_LAB.SENSORS.ENVIRO_READINGS
    WHERE MODEL = 'urban'
      AND READING_TS >= DATEADD('minute', -5, CURRENT_TIMESTAMP())
      AND PM2_5_UG_M3 > 55.4
  ))
  THEN
    CALL SYSTEM$SEND_SNOWFLAKE_NOTIFICATION(
      INTEGRATION_NAME => 'ENVIRO_SLACK_ALERTS',
      MSG => (
        SELECT '⚠️ Unhealthy air quality detected: ' ||
               LISTAGG(NICKNAME || ' PM2.5=' || ROUND(PM2_5_UG_M3, 1) || ' µg/m³', ', ')
        FROM IOT_LAB.SENSORS.ENVIRO_READINGS
        WHERE MODEL = 'urban'
          AND READING_TS >= DATEADD('minute', -5, CURRENT_TIMESTAMP())
          AND PM2_5_UG_M3 > 55.4
        QUALIFY ROW_NUMBER() OVER (PARTITION BY NICKNAME ORDER BY READING_TS DESC) = 1
      )
    )
;

-- ---------------------------------------------------------------------------
-- Alert: Temperature anomaly (extreme readings)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE ALERT IOT_LAB.SENSORS.ALERT_TEMPERATURE_EXTREME
  WAREHOUSE = INGEST
  SCHEDULE = '5 MINUTE'
  COMMENT = 'Fires when temperature exceeds safe thresholds (< -20C or > 50C)'
  IF (EXISTS (
    SELECT NICKNAME, TEMPERATURE_C
    FROM IOT_LAB.SENSORS.ENVIRO_READINGS
    WHERE READING_TS >= DATEADD('minute', -5, CURRENT_TIMESTAMP())
      AND (TEMPERATURE_C < -20 OR TEMPERATURE_C > 50)
  ))
  THEN
    CALL SYSTEM$SEND_SNOWFLAKE_NOTIFICATION(
      INTEGRATION_NAME => 'ENVIRO_SLACK_ALERTS',
      MSG => (
        SELECT '🌡️ Extreme temperature: ' ||
               LISTAGG(NICKNAME || '=' || ROUND(TEMPERATURE_C, 1) || '°C', ', ')
        FROM IOT_LAB.SENSORS.ENVIRO_READINGS
        WHERE READING_TS >= DATEADD('minute', -5, CURRENT_TIMESTAMP())
          AND (TEMPERATURE_C < -20 OR TEMPERATURE_C > 50)
        QUALIFY ROW_NUMBER() OVER (PARTITION BY NICKNAME ORDER BY READING_TS DESC) = 1
      )
    )
;

-- ---------------------------------------------------------------------------
-- Alert: Data quality degradation (high null rate indicates sensor issues)
-- Uses a simple query-based condition checking null rates in last hour
-- ---------------------------------------------------------------------------
CREATE OR REPLACE ALERT IOT_LAB.SENSORS.ALERT_DATA_QUALITY
  WAREHOUSE = INGEST
  SCHEDULE = '60 MINUTE'
  COMMENT = 'Fires when more than 20% of readings in the last hour have null temperature (indicates sensor failure)'
  IF (EXISTS (
    SELECT 1
    FROM IOT_LAB.SENSORS.ENVIRO_READINGS
    WHERE READING_TS >= DATEADD('hour', -1, CURRENT_TIMESTAMP())
    HAVING COUNT_IF(TEMPERATURE_C IS NULL) > COUNT(*) * 0.2
      AND COUNT(*) >= 10
  ))
  THEN
    CALL SYSTEM$SEND_SNOWFLAKE_NOTIFICATION(
      INTEGRATION_NAME => 'ENVIRO_SLACK_ALERTS',
      MSG => (
        SELECT '📊 Data quality issue: ' ||
               ROUND(COUNT_IF(TEMPERATURE_C IS NULL) * 100.0 / NULLIF(COUNT(*), 0), 1) ||
               '% null temperature readings in last hour (' || COUNT(*) || ' total readings)'
        FROM IOT_LAB.SENSORS.ENVIRO_READINGS
        WHERE READING_TS >= DATEADD('hour', -1, CURRENT_TIMESTAMP())
      )
    )
;

-- Resume alerts (they start suspended)
ALTER ALERT IOT_LAB.SENSORS.ALERT_DEVICE_OFFLINE RESUME;
ALTER ALERT IOT_LAB.SENSORS.ALERT_AIR_QUALITY_UNHEALTHY RESUME;
ALTER ALERT IOT_LAB.SENSORS.ALERT_TEMPERATURE_EXTREME RESUME;
-- Keep data quality alert suspended until initial data is flowing
-- ALTER ALERT IOT_LAB.SENSORS.ALERT_DATA_QUALITY RESUME;

SELECT 'Alerts created successfully' AS status;
SHOW ALERTS IN SCHEMA IOT_LAB.SENSORS;
