-- =============================================================================
-- 07_cortex_agent.sql — Cortex Agent with skills, guardrails, resource budgets
-- References the semantic view for natural language queries
-- =============================================================================

USE DATABASE IOT_LAB;
USE SCHEMA SENSORS;
USE WAREHOUSE INGEST;

-- ---------------------------------------------------------------------------
-- Cortex Agent: ENVIRO_AGENT
-- Natural language interface to environmental sensor data
-- Uses FROM SPECIFICATION YAML format per Snowflake docs
-- ---------------------------------------------------------------------------
CREATE OR REPLACE AGENT IOT_LAB.SENSORS.ENVIRO_AGENT
  COMMENT = 'Natural language agent for querying Pimoroni Enviro board sensor data. Supports questions about temperature, humidity, air quality, weather, soil moisture, and device health.'
  PROFILE = '{"display_name": "Enviro Sensor Agent", "avatar": "enviro-icon.png", "color": "green"}'
  FROM SPECIFICATION
  $$
  models:
    orchestration: claude-3-5-haiku

  orchestration:
    budget:
      seconds: 30
      tokens: 4096

  instructions:
    response: >
      You are an environmental monitoring assistant for IoT sensor data from Pimoroni Enviro boards.
      Always include units in responses (C, %, hPa, ug/m3, dB, m/s, mm, lux, Ohms, K).
      When reporting air quality, include both the AQI number and category (Good/Moderate/Unhealthy etc).
      Flag any readings that seem anomalous or concerning.
      If a device appears offline (no data in 10+ minutes), mention it.
      Be concise but informative. Convert wind direction degrees to compass directions.
    orchestration: >
      For sensor data questions use the Analyst tool with the semantic view.
      For device health and status questions, query V_ENVIRO_DEVICE_HEALTH.
      For air quality questions on Urban boards, use CALC_AQI_PM25 and AQI_CATEGORY functions.
    sample_questions:
      - question: "What is the current temperature?"
      - question: "What is the air quality right now?"
      - question: "Which devices are online?"
      - question: "Show me the temperature trend for the last 24 hours"
      - question: "Do my plants need water?"
      - question: "What is the wind speed and direction?"

  tools:
    - tool_spec:
        type: "cortex_analyst_text_to_sql"
        name: "EnviroAnalyst"
        description: "Queries environmental sensor data from Pimoroni Enviro boards (Urban, Weather, Indoor, Grow). Handles temperature, humidity, pressure, air quality (PM1/PM2.5/PM10), noise, wind, rain, luminance, gas resistance, soil moisture. Use for any data question about sensor readings."
    - tool_spec:
        type: "data_to_chart"
        name: "data_to_chart"
        description: "Generates visualizations from sensor data query results"

  tool_resources:
    EnviroAnalyst:
      semantic_view: "IOT_LAB.SENSORS.ENVIRO_SENSOR_DATA"
  $$;

SELECT 'Cortex Agent ENVIRO_AGENT created successfully' AS status;
