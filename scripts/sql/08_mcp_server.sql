-- =============================================================================
-- 08_mcp_server.sql — Snowflake-managed MCP Server
-- Exposes Cortex Agent + Semantic View via Model Context Protocol
-- =============================================================================

USE DATABASE IOT_LAB;
USE SCHEMA SENSORS;
USE WAREHOUSE INGEST;

-- ---------------------------------------------------------------------------
-- MCP Server: ENVIRO_MCP_SERVER
-- Exposes the Enviro agent and semantic view as MCP tools
-- ---------------------------------------------------------------------------
CREATE OR REPLACE MCP SERVER IOT_LAB.SENSORS.ENVIRO_MCP_SERVER
  FROM SPECIFICATION $$
    tools:
      - title: "Enviro Sensor Agent"
        name: "enviro_agent"
        type: "CORTEX_AGENT_RUN"
        identifier: "IOT_LAB.SENSORS.ENVIRO_AGENT"
        description: "AI agent for natural language queries about environmental sensor data from Pimoroni Enviro boards (temperature, humidity, air quality, weather, soil moisture)."

      - title: "Enviro Sensor Analyst"
        name: "enviro_analyst"
        type: "CORTEX_ANALYST_MESSAGE"
        identifier: "IOT_LAB.SENSORS.ENVIRO_SENSOR_DATA"
        description: "Semantic view for structured SQL queries over environmental sensor readings. Supports all Enviro board types: Urban (PM2.5, noise), Weather (wind, rain), Indoor (AQI, gas), Grow (moisture)."

      - title: "Enviro SQL Executor"
        name: "enviro_sql"
        type: "SYSTEM_EXECUTE_SQL"
        description: "Execute SQL queries against the IOT_LAB.SENSORS schema for environmental sensor data analysis."
  $$;

-- Grant usage to appropriate roles
GRANT USAGE ON MCP SERVER IOT_LAB.SENSORS.ENVIRO_MCP_SERVER TO ROLE SYSADMIN;

SELECT 'MCP Server ENVIRO_MCP_SERVER created successfully' AS status;
SHOW MCP SERVERS LIKE 'ENVIRO_MCP_SERVER' IN SCHEMA IOT_LAB.SENSORS;
