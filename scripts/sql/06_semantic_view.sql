-- =============================================================================
-- 06_semantic_view.sql — Semantic View for Cortex Agent / Analyst
-- Full documentation, synonyms, verified queries, examples
-- =============================================================================

USE DATABASE IOT_LAB;
USE SCHEMA SENSORS;
USE WAREHOUSE INGEST;

-- ---------------------------------------------------------------------------
-- Semantic View: ENVIRO_SENSOR_DATA
-- Provides a natural-language-friendly interface to environmental sensor data
-- ---------------------------------------------------------------------------
CREATE OR REPLACE SEMANTIC VIEW IOT_LAB.SENSORS.ENVIRO_SENSOR_DATA

  TABLES (
    readings AS IOT_LAB.SENSORS.ENVIRO_READINGS
      PRIMARY KEY (READING_ID)
      WITH SYNONYMS = ('sensor data', 'enviro data', 'readings', 'measurements')
      COMMENT = 'Raw sensor readings from Pimoroni Enviro boards ingested via Snowpipe Streaming v2'
  )

  DIMENSIONS (
    readings.NICKNAME AS NICKNAME
      WITH SYNONYMS = ('device', 'device name', 'sensor', 'board', 'board name')
      COMMENT = 'Name of the sensor device that produced this reading',

    readings.MODEL AS MODEL
      WITH SYNONYMS = ('board type', 'device type', 'sensor type')
      COMMENT = 'Type of Enviro board: urban, weather, indoor, grow',

    readings.UID AS UID
      WITH SYNONYMS = ('device id', 'hardware id', 'serial number')
      COMMENT = 'Unique hardware identifier for the physical board',

    readings.READING_TS AS READING_TS
      WITH SYNONYMS = ('time', 'timestamp', 'date', 'when', 'reading time')
      COMMENT = 'Timestamp when the sensor reading was taken',

    readings.INGEST_TS AS INGEST_TS
      WITH SYNONYMS = ('ingest time', 'received at', 'loaded at')
      COMMENT = 'Timestamp when the reading was ingested into Snowflake',

    readings.WIND_DIRECTION_DEG AS WIND_DIRECTION_DEG
      WITH SYNONYMS = ('wind direction', 'wind heading')
      COMMENT = 'Wind direction in degrees 0-360 (Weather boards only)'
  )

  METRICS (
    readings.AVG_TEMPERATURE AS AVG(TEMPERATURE_C)
      WITH SYNONYMS = ('temperature', 'temp', 'degrees', 'celsius', 'how hot', 'how cold')
      COMMENT = 'Average temperature in Celsius',

    readings.AVG_HUMIDITY AS AVG(HUMIDITY_PCT)
      WITH SYNONYMS = ('humidity', 'moisture level', 'relative humidity', 'how humid')
      COMMENT = 'Average relative humidity percentage',

    readings.AVG_PRESSURE AS AVG(PRESSURE_HPA)
      WITH SYNONYMS = ('pressure', 'barometric pressure', 'air pressure')
      COMMENT = 'Average atmospheric pressure in hPa',

    readings.AVG_NOISE AS AVG(NOISE_DB)
      WITH SYNONYMS = ('noise', 'sound level', 'decibels', 'how loud')
      COMMENT = 'Average noise level in dB (Urban boards only)',

    readings.AVG_PM1 AS AVG(PM1_UG_M3)
      WITH SYNONYMS = ('pm1', 'pm 1.0', 'ultrafine particles')
      COMMENT = 'Average PM1.0 in ug/m3 (Urban boards only)',

    readings.AVG_PM25 AS AVG(PM2_5_UG_M3)
      WITH SYNONYMS = ('pm2.5', 'pm 2.5', 'fine particulate', 'air quality')
      COMMENT = 'Average PM2.5 in ug/m3 - key air quality indicator (Urban boards only)',

    readings.AVG_PM10 AS AVG(PM10_UG_M3)
      WITH SYNONYMS = ('pm10', 'pm 10', 'coarse particles', 'dust')
      COMMENT = 'Average PM10 in ug/m3 (Urban boards only)',

    readings.AVG_LUMINANCE AS AVG(LUMINANCE_LUX)
      WITH SYNONYMS = ('light', 'brightness', 'lux', 'how bright')
      COMMENT = 'Average luminance in lux (Weather, Indoor, Grow boards)',

    readings.AVG_WIND_SPEED AS AVG(WIND_SPEED_MS)
      WITH SYNONYMS = ('wind speed', 'wind', 'how windy', 'breeze')
      COMMENT = 'Average wind speed in m/s (Weather boards only)',

    readings.TOTAL_RAIN AS SUM(RAIN_MM)
      WITH SYNONYMS = ('rain', 'rainfall', 'precipitation', 'how much rain')
      COMMENT = 'Total rainfall in mm (Weather boards only)',

    readings.AVG_GAS_RESISTANCE AS AVG(GAS_RESISTANCE_OHMS)
      WITH SYNONYMS = ('gas resistance', 'voc sensor', 'air quality sensor')
      COMMENT = 'Average gas sensor resistance in Ohms (Indoor boards only)',

    readings.AVG_AQI AS AVG(AQI_RAW)
      WITH SYNONYMS = ('aqi', 'air quality index', 'indoor air quality')
      COMMENT = 'Average raw AQI from BME688 (Indoor boards only)',

    readings.AVG_COLOR_TEMP AS AVG(COLOR_TEMPERATURE_K)
      WITH SYNONYMS = ('color temperature', 'light warmth', 'kelvin')
      COMMENT = 'Average color temperature in Kelvin (Indoor boards only)',

    readings.AVG_MOISTURE_A AS AVG(MOISTURE_A)
      WITH SYNONYMS = ('moisture a', 'soil moisture 1', 'pot 1')
      COMMENT = 'Average soil moisture channel A (Grow boards only)',

    readings.AVG_MOISTURE_B AS AVG(MOISTURE_B)
      WITH SYNONYMS = ('moisture b', 'soil moisture 2', 'pot 2')
      COMMENT = 'Average soil moisture channel B (Grow boards only)',

    readings.AVG_MOISTURE_C AS AVG(MOISTURE_C)
      WITH SYNONYMS = ('moisture c', 'soil moisture 3', 'pot 3')
      COMMENT = 'Average soil moisture channel C (Grow boards only)',

    readings.READING_COUNT AS COUNT(*)
      WITH SYNONYMS = ('count', 'number of readings', 'samples', 'how many')
      COMMENT = 'Total number of readings'
  )

  COMMENT = 'Environmental sensor data from Pimoroni Enviro boards (Urban, Weather, Indoor, Grow). Supports natural language queries about temperature, humidity, air quality, weather conditions, and soil moisture.'

  AI_SQL_GENERATION 'When no date filter is specified, default to the last 24 hours. When asking about air quality, use the PM2_5_UG_M3 column and the CALC_AQI_PM25 function. Wind direction should be shown as compass directions (N/NE/E/SE/S/SW/W/NW). If the user asks about a specific device, filter by NICKNAME. If asking about board type, filter by MODEL.'

  AI_VERIFIED_QUERIES (
    current_temperature AS (
      QUESTION 'What is the current temperature?'
      VERIFIED_AT 1752710400
      ONBOARDING_QUESTION TRUE
      VERIFIED_BY '(STEWARD = tspann)'
      SQL 'SELECT NICKNAME, TEMPERATURE_C, READING_TS FROM IOT_LAB.SENSORS.ENVIRO_READINGS WHERE TEMPERATURE_C IS NOT NULL QUALIFY ROW_NUMBER() OVER (PARTITION BY NICKNAME ORDER BY READING_TS DESC) = 1'
    ),
    avg_temp_today AS (
      QUESTION 'What was the average temperature today?'
      VERIFIED_AT 1752710400
      ONBOARDING_QUESTION TRUE
      VERIFIED_BY '(STEWARD = tspann)'
      SQL 'SELECT NICKNAME, ROUND(AVG(TEMPERATURE_C), 1) AS avg_temp_c FROM IOT_LAB.SENSORS.ENVIRO_READINGS WHERE READING_TS >= CURRENT_DATE() GROUP BY NICKNAME ORDER BY NICKNAME'
    ),
    current_air_quality AS (
      QUESTION 'What is the current air quality?'
      VERIFIED_AT 1752710400
      ONBOARDING_QUESTION TRUE
      VERIFIED_BY '(STEWARD = tspann)'
      SQL 'SELECT NICKNAME, PM2_5_UG_M3, IOT_LAB.SENSORS.CALC_AQI_PM25(PM2_5_UG_M3) AS aqi, IOT_LAB.SENSORS.AQI_CATEGORY(IOT_LAB.SENSORS.CALC_AQI_PM25(PM2_5_UG_M3)) AS category, READING_TS FROM IOT_LAB.SENSORS.ENVIRO_READINGS WHERE MODEL = ''urban'' AND PM2_5_UG_M3 IS NOT NULL QUALIFY ROW_NUMBER() OVER (PARTITION BY NICKNAME ORDER BY READING_TS DESC) = 1'
    ),
    device_status AS (
      QUESTION 'Which devices are online?'
      VERIFIED_AT 1752710400
      ONBOARDING_QUESTION TRUE
      VERIFIED_BY '(STEWARD = tspann)'
      SQL 'SELECT NICKNAME, MODEL, MAX(READING_TS) AS last_seen, DATEDIFF(''minute'', MAX(READING_TS), CURRENT_TIMESTAMP()) AS minutes_ago FROM IOT_LAB.SENSORS.ENVIRO_READINGS GROUP BY NICKNAME, MODEL ORDER BY last_seen DESC'
    ),
    wind_speed AS (
      QUESTION 'What is the wind speed?'
      VERIFIED_AT 1752710400
      VERIFIED_BY '(STEWARD = tspann)'
      SQL 'SELECT NICKNAME, WIND_SPEED_MS, WIND_DIRECTION_DEG, READING_TS FROM IOT_LAB.SENSORS.ENVIRO_READINGS WHERE MODEL = ''weather'' AND WIND_SPEED_MS IS NOT NULL QUALIFY ROW_NUMBER() OVER (PARTITION BY NICKNAME ORDER BY READING_TS DESC) = 1'
    ),
    daily_rainfall AS (
      QUESTION 'How much rain has fallen today?'
      VERIFIED_AT 1752710400
      VERIFIED_BY '(STEWARD = tspann)'
      SQL 'SELECT NICKNAME, SUM(RAIN_MM) AS total_rain_mm FROM IOT_LAB.SENSORS.ENVIRO_READINGS WHERE MODEL = ''weather'' AND READING_TS >= CURRENT_DATE() GROUP BY NICKNAME'
    ),
    plant_water_check AS (
      QUESTION 'Do my plants need water?'
      VERIFIED_AT 1752710400
      ONBOARDING_QUESTION TRUE
      VERIFIED_BY '(STEWARD = tspann)'
      SQL 'SELECT NICKNAME, MOISTURE_A, MOISTURE_B, MOISTURE_C, READING_TS FROM IOT_LAB.SENSORS.ENVIRO_READINGS WHERE MODEL = ''grow'' QUALIFY ROW_NUMBER() OVER (PARTITION BY NICKNAME ORDER BY READING_TS DESC) = 1'
    ),
    temp_trend_24h AS (
      QUESTION 'Show me the temperature trend for the last 24 hours'
      VERIFIED_AT 1752710400
      VERIFIED_BY '(STEWARD = tspann)'
      SQL 'SELECT DATE_TRUNC(''hour'', READING_TS) AS hour_ts, NICKNAME, ROUND(AVG(TEMPERATURE_C), 1) AS avg_temp FROM IOT_LAB.SENSORS.ENVIRO_READINGS WHERE READING_TS >= DATEADD(''hour'', -24, CURRENT_TIMESTAMP()) AND TEMPERATURE_C IS NOT NULL GROUP BY hour_ts, NICKNAME ORDER BY hour_ts'
    ),
    device_count AS (
      QUESTION 'How many sensors do we have?'
      VERIFIED_AT 1752710400
      VERIFIED_BY '(STEWARD = tspann)'
      SQL 'SELECT MODEL, COUNT(DISTINCT NICKNAME) AS device_count FROM IOT_LAB.SENSORS.ENVIRO_READINGS GROUP BY MODEL ORDER BY MODEL'
    )
  )
;

SELECT 'Semantic view ENVIRO_SENSOR_DATA created successfully' AS status;
