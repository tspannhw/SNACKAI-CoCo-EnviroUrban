-- =============================================================================
-- 04_functions.sql — User-Defined Functions
-- AQI calculator, heat index, dew point, comfort index, wind chill
-- =============================================================================

USE DATABASE IOT_LAB;
USE SCHEMA SENSORS;
USE WAREHOUSE INGEST;

-- ---------------------------------------------------------------------------
-- Function: Calculate US EPA AQI from PM2.5 concentration
-- Based on EPA breakpoint table (2024 revised standards)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION IOT_LAB.SENSORS.CALC_AQI_PM25(pm25_ug_m3 FLOAT)
RETURNS FLOAT
LANGUAGE SQL
COMMENT = 'Calculates US EPA AQI index from PM2.5 µg/m³ concentration using 2024 breakpoints'
AS
$$
    CASE
        WHEN pm25_ug_m3 IS NULL THEN NULL
        WHEN pm25_ug_m3 < 0 THEN NULL
        WHEN pm25_ug_m3 <= 9.0   THEN ROUND((50.0 / 9.0) * pm25_ug_m3, 0)
        WHEN pm25_ug_m3 <= 35.4  THEN ROUND(50 + ((50.0 / 26.4) * (pm25_ug_m3 - 9.1)), 0)
        WHEN pm25_ug_m3 <= 55.4  THEN ROUND(100 + ((50.0 / 20.0) * (pm25_ug_m3 - 35.5)), 0)
        WHEN pm25_ug_m3 <= 125.4 THEN ROUND(150 + ((50.0 / 70.0) * (pm25_ug_m3 - 55.5)), 0)
        WHEN pm25_ug_m3 <= 225.4 THEN ROUND(200 + ((100.0 / 100.0) * (pm25_ug_m3 - 125.5)), 0)
        WHEN pm25_ug_m3 <= 325.4 THEN ROUND(300 + ((100.0 / 100.0) * (pm25_ug_m3 - 225.5)), 0)
        ELSE ROUND(400 + ((100.0 / 174.6) * (pm25_ug_m3 - 325.5)), 0)
    END
$$;

-- ---------------------------------------------------------------------------
-- Function: Calculate AQI category label
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION IOT_LAB.SENSORS.AQI_CATEGORY(aqi_value FLOAT)
RETURNS VARCHAR
LANGUAGE SQL
COMMENT = 'Returns EPA AQI category label from numeric AQI value'
AS
$$
    CASE
        WHEN aqi_value IS NULL THEN NULL
        WHEN aqi_value <= 50  THEN 'Good'
        WHEN aqi_value <= 100 THEN 'Moderate'
        WHEN aqi_value <= 150 THEN 'Unhealthy for Sensitive Groups'
        WHEN aqi_value <= 200 THEN 'Unhealthy'
        WHEN aqi_value <= 300 THEN 'Very Unhealthy'
        ELSE 'Hazardous'
    END
$$;

-- ---------------------------------------------------------------------------
-- Function: Calculate heat index (Rothfusz regression)
-- Temperature in Celsius, humidity in percent
-- Returns heat index in Celsius
-- Uses Python for cleaner multi-step calculation
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION IOT_LAB.SENSORS.CALC_HEAT_INDEX(temp_c FLOAT, humidity_pct FLOAT)
RETURNS FLOAT
LANGUAGE PYTHON
RUNTIME_VERSION = '3.11'
HANDLER = 'calc_heat_index'
COMMENT = 'Calculates heat index (feels-like temperature) in Celsius using Rothfusz regression'
AS
$$
def calc_heat_index(temp_c, humidity_pct):
    if temp_c is None or humidity_pct is None:
        return None
    if temp_c < 27.0:
        return temp_c
    # Convert to Fahrenheit for standard Rothfusz regression
    tf = (temp_c * 9.0 / 5.0) + 32.0
    rh = humidity_pct
    hi_f = (-42.379
            + 2.04901523 * tf
            + 10.14333127 * rh
            - 0.22475541 * tf * rh
            - 0.00683783 * tf * tf
            - 0.05481717 * rh * rh
            + 0.00122874 * tf * tf * rh
            + 0.00085282 * tf * rh * rh
            - 0.00000199 * tf * tf * rh * rh)
    # Convert back to Celsius
    return round((hi_f - 32.0) * 5.0 / 9.0, 1)
$$;

-- ---------------------------------------------------------------------------
-- Function: Calculate dew point using Magnus-Tetens formula
-- Temperature in Celsius, humidity in percent
-- Returns dew point in Celsius
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION IOT_LAB.SENSORS.CALC_DEW_POINT(temp_c FLOAT, humidity_pct FLOAT)
RETURNS FLOAT
LANGUAGE PYTHON
RUNTIME_VERSION = '3.11'
HANDLER = 'calc_dew_point'
COMMENT = 'Calculates dew point temperature in Celsius using Magnus-Tetens approximation'
AS
$$
import math

def calc_dew_point(temp_c, humidity_pct):
    if temp_c is None or humidity_pct is None:
        return None
    if humidity_pct <= 0:
        return None
    # Magnus formula constants (Alduchov and Eskridge, 1996)
    a = 17.625
    b = 243.04
    alpha = (a * temp_c) / (b + temp_c) + math.log(humidity_pct / 100.0)
    dew_point = (b * alpha) / (a - alpha)
    return round(dew_point, 1)
$$;

-- ---------------------------------------------------------------------------
-- Function: Comfort index (0-100 scale combining temp + humidity)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION IOT_LAB.SENSORS.CALC_COMFORT_INDEX(temp_c FLOAT, humidity_pct FLOAT)
RETURNS FLOAT
LANGUAGE SQL
COMMENT = 'Comfort index 0-100 where 100 is ideal (22C, 45% RH). Penalizes deviations.'
AS
$$
    CASE
        WHEN temp_c IS NULL OR humidity_pct IS NULL THEN NULL
        ELSE
            GREATEST(0, LEAST(100,
                100.0
                - ABS(temp_c - 22.0) * 3.0
                - ABS(humidity_pct - 45.0) * 0.8
            ))
    END
$$;

-- ---------------------------------------------------------------------------
-- Function: Wind chill calculation (for Weather boards)
-- Uses Environment Canada / NWS formula
-- Valid when temp <= 10C and wind > 1.3 m/s
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION IOT_LAB.SENSORS.CALC_WIND_CHILL(temp_c FLOAT, wind_speed_ms FLOAT)
RETURNS FLOAT
LANGUAGE PYTHON
RUNTIME_VERSION = '3.11'
HANDLER = 'calc_wind_chill'
COMMENT = 'Wind chill in Celsius (Environment Canada / NWS formula). Valid when temp <= 10C and wind > 1.3 m/s'
AS
$$
def calc_wind_chill(temp_c, wind_speed_ms):
    if temp_c is None or wind_speed_ms is None:
        return None
    if temp_c > 10.0 or wind_speed_ms <= 1.3:
        return temp_c
    # Convert wind to km/h
    wind_kmh = wind_speed_ms * 3.6
    wc = (13.12
          + 0.6215 * temp_c
          - 11.37 * (wind_kmh ** 0.16)
          + 0.3965 * temp_c * (wind_kmh ** 0.16))
    return round(wc, 1)
$$;

-- ---------------------------------------------------------------------------
-- Function: AQI color hex code for visualization
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION IOT_LAB.SENSORS.AQI_COLOR_HEX(aqi_value FLOAT)
RETURNS VARCHAR
LANGUAGE SQL
COMMENT = 'Returns hex color code for AQI value for dashboard visualization'
AS
$$
    CASE
        WHEN aqi_value IS NULL THEN NULL
        WHEN aqi_value <= 50  THEN '#00E400'
        WHEN aqi_value <= 100 THEN '#FFFF00'
        WHEN aqi_value <= 150 THEN '#FF7E00'
        WHEN aqi_value <= 200 THEN '#FF0000'
        WHEN aqi_value <= 300 THEN '#8F3F97'
        ELSE '#7E0023'
    END
$$;

SELECT 'Functions created successfully' AS status;
