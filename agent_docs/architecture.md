# Architecture Reference — EnviroUrban IoT Pipeline

This document is for CoCo agent context. It describes the system architecture
so that future development tasks have grounding.

## Core Pipeline

1. **Enviro boards** (Urban/Weather/Indoor/Grow) publish JSON to MQTT topic `enviro/[nickname]`
2. **mqtt_reader.py** subscribes to `enviro/snowurban`, parses payloads, flattens into superset schema
3. **Snowpipe Streaming v2 SDK** (`insertRows()`) writes directly to `IOT_LAB.SENSORS.ENVIRO_READINGS`
4. **Views** provide latest readings, hourly aggregates, and AQI classification
5. **Cortex Agent** uses a Semantic View to answer natural-language queries
6. **MCP Server** exposes the agent as a tool for external consumers

## Key Objects

| Object | Type | Purpose |
|--------|------|---------|
| `IOT_LAB.SENSORS.ENVIRO_READINGS` | Table | Main storage (superset schema, clustered) |
| `IOT_LAB.SENSORS.ENVIRO_LATEST_READINGS` | View | Last reading per device |
| `IOT_LAB.SENSORS.ENVIRO_HOURLY_AGGREGATES` | View | Hourly rollups |
| `IOT_LAB.SENSORS.ENVIRO_AQI_STATUS` | View | AQI classification |
| `IOT_LAB.SENSORS.CALCULATE_AQI` | UDF | EPA AQI from PM2.5 |
| `IOT_LAB.SENSORS.ENVIRO_SEMANTIC_VIEW` | Semantic View | Cortex metadata |
| `IOT_LAB.SENSORS.ENVIRO_AGENT` | Cortex Agent | NL query interface |
| `IOT_LAB.SENSORS.ENVIRO_MCP_SERVER` | MCP Server | External tool access |

## MQTT Payload Format

```json
{
  "nickname": "living-room",
  "model": "indoor",
  "uid": "e6614c311b987c35",
  "timestamp": 1700000000,
  "readings": {
    "temperature": 22.5,
    "humidity": 45.2,
    "pressure": 1013.25,
    "gas_resistance": 150000,
    "aqi": 1.2,
    "luminance": 350.0,
    "color_temperature": 4500
  }
}
```

## Configuration

- Snowflake connection: `tspann1` (Snow CLI named connection)
- Warehouse: `INGEST` (X-Small, auto-suspend)
- Auth: RSA key-pair at `~/.snowflake/rsa_key.p8`
- MQTT broker: `YOUR_MQTT_BROKER:1883`
- Alerts: Slack webhook to `#edge-alerts`

## Extending

- Add new board types: extend the superset schema in `01_table.sql`, add parsing in `mqtt_reader.py`
- Add new views: create in `03_views.sql`, update semantic view in `06_semantic_view.sql`
- Add new UDFs: add to `04_functions.sql`
- Modify agent skills: update `07_cortex_agent.sql`
