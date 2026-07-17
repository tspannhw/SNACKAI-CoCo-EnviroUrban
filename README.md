# 🌍 EnviroUrban IoT Pipeline

[![Snowflake](https://img.shields.io/badge/Snowflake-29B5E8?style=flat&logo=snowflake&logoColor=white)](https://snowflake.com)
[![Python 3.11](https://img.shields.io/badge/Python-3.11-3776AB?style=flat&logo=python&logoColor=white)](https://python.org)
[![Streamlit](https://img.shields.io/badge/Streamlit-FF4B4B?style=flat&logo=streamlit&logoColor=white)](https://streamlit.io)
[![React](https://img.shields.io/badge/React-61DAFB?style=flat&logo=react&logoColor=black)](https://react.dev)
[![MQTT](https://img.shields.io/badge/MQTT-660066?style=flat&logo=eclipse-mosquitto&logoColor=white)](https://mqtt.org)

Real-time environmental monitoring pipeline: **Pimoroni Enviro boards → MQTT (`enviro/snowurban`) → Snowpipe Streaming v2 → Snowflake → Cortex AI Agent**.

Collects temperature, humidity, pressure, air quality (PM1/PM2.5/PM10), noise, luminance, and more from distributed IoT sensors. Data lands in Snowflake within seconds via the high-performance Snowpipe Streaming SDK, powering real-time dashboards and a natural-language Cortex Agent.

---

## Architecture

```
┌─────────────────┐     ┌──────────┐     ┌────────────────────────┐
│ Enviro Urban    │     │          │     │      Snowflake         │
│ Enviro Weather  │────▶│  MQTT    │────▶│  Snowpipe Streaming v2 │
│ Enviro Indoor   │     │  Broker  │     │  IOT_LAB.SENSORS       │
│ Enviro Grow     │     │          │     │  .ENVIRO_READINGS      │
└─────────────────┘     └──────────┘     └────────────┬───────────┘
                                                      │
                            ┌─────────────────────────┤
                            │                         │
                    ┌─────────▼──────┐      ┌──────────▼──────────┐
                    │  Streamlit     │      │  Cortex Agent +     │
                    │  Dashboard     │      │  Semantic View +    │
                    │  (Real-time)   │      │  MCP Server         │
                    └────────────────┘      └─────────────────────┘
```

---

## Sensor Data Schema

The pipeline supports all four Pimoroni Enviro board types with a superset schema:

| Board | Sensors |
|-------|---------|
| **Urban** | temperature, humidity, pressure, noise, pm1, pm2_5, pm10 |
| **Weather** | temperature, humidity, pressure, luminance, wind_speed, rain, rain_per_second, wind_direction |
| **Indoor** | temperature, humidity, pressure, gas_resistance, aqi, luminance, color_temperature |
| **Grow** | temperature, humidity, pressure, luminance, moisture_a, moisture_b, moisture_c |

All readings land in `IOT_LAB.SENSORS.ENVIRO_READINGS` with:
- Clustering on `(MODEL, NICKNAME, READING_TS)` for fast time-series queries
- Row timestamps on `READING_TS` for incremental processing
- Change tracking enabled (90-day retention)
- Full JSON payload stored in `RAW_DATA VARIANT` for replay

---

## Quickstart

### Prerequisites

- Python 3.11+
- Node.js 18+ (for React app)
- [Snowflake CLI (snow)](https://docs.snowflake.com/en/developer-guide/snowflake-cli/index) with connection `tspann1`
- RSA key pair for Snowflake authentication
- Access to MQTT broker with Enviro data

### 1. Clone and Install

```bash
git clone <repo-url> envirourban
cd envirourban
./manage.sh install
```

### 2. Setup (Keys + Snowflake Objects)

```bash
./manage.sh setup
```

This will:
- Generate RSA key pair (if not present) at `~/.snowflake/rsa_key.p8`
- Create `config.yaml` from template
- Execute all SQL scripts to create tables, views, functions, agents

### 3. Configure

Edit `scripts/config.yaml` with your MQTT broker details and Snowflake account info.

### 4. Deploy

```bash
./manage.sh deploy    # install + SQL + start all services
```

### 5. Verify

```bash
./manage.sh status    # check services and connectivity
./manage.sh validate  # verify Snowflake objects
```

---

## Commands Reference

| Command | Description |
|---------|-------------|
| `./manage.sh install` | Install Python + Node.js dependencies |
| `./manage.sh setup` | Generate keys, create configs, install SQL objects |
| `./manage.sh install-sql` | Execute all SQL scripts in order |
| `./manage.sh status` | Show running services + Snowflake health |
| `./manage.sh download` | Pull latest from git |
| `./manage.sh list` | Show Snowflake objects in project schema |
| `./manage.sh backup` | Export recent data to CSV |
| `./manage.sh start [svc]` | Start services (mqtt, react, streamlit, all) |
| `./manage.sh stop [svc]` | Stop services |
| `./manage.sh deploy` | Full deployment |
| `./manage.sh test` | Run pytest + SQL validation |
| `./manage.sh validate` | Verify Snowflake objects exist |
| `./manage.sh build` | Install + test |
| `./manage.sh run-dashboard` | Run Streamlit locally (foreground) |

---

## Project Structure

```
envirourban/
├── AGENTS.md                    # CoCo agent instructions
├── README.md                    # This file
├── manage.sh                    # Orchestration script
├── requirements.txt             # Python dependencies
├── .env.example                 # Environment template
├── .gitignore
│
├── scripts/
│   ├── config.yaml.template     # Configuration template
│   ├── mqtt_reader.py           # MQTT → Snowpipe Streaming ingest
│   ├── mqtt_reader_rest.py      # REST API variant (edge devices)
│   └── sql/
│       ├── 01_table.sql         # ENVIRO_READINGS table DDL
│       ├── 02_pipe.sql          # Snowpipe Streaming pipe
│       ├── 03_views.sql         # Analytical views
│       ├── 04_functions.sql     # UDFs (AQI, heat index, dew point)
│       ├── 05_procedures.sql    # Stored procedures
│       ├── 06_semantic_view.sql # Semantic view for Cortex
│       ├── 07_cortex_agent.sql  # Cortex Agent definition
│       ├── 08_mcp_server.sql    # Managed MCP server
│       ├── 09_alerts.sql        # Budget/anomaly alerts
│       └── 10_tasks.sql         # Scheduled tasks
│
├── dashboard/
│   └── dashboard.py             # Streamlit real-time dashboard
│
├── app/
│   ├── package.json
│   └── src/                     # React application
│
├── notebooks/
│   └── enviro_analysis.ipynb    # Exploratory analysis notebook
│
├── tests/
│   ├── test_mqtt_reader.py      # Unit tests for MQTT parser
│   ├── test_sql.sql             # SQL validation queries
│   └── test_integration.py      # Integration tests
│
├── docs/
│   └── architecture.md          # Architecture decisions + diagrams
│
├── agent_docs/
│   ├── architecture.md          # CoCo reference: architecture
│   └── testing.md               # CoCo reference: testing strategy
│
├── diagrams/                    # Architecture diagram sources
└── images/                      # Generated images and icons
```

---

## Snowflake Components

| Component | Purpose |
|-----------|---------|
| `ENVIRO_READINGS` table | Superset schema for all sensor types |
| `ENVIRO_LATEST_READINGS` view | Most recent reading per device |
| `ENVIRO_HOURLY_AGGREGATES` view | Hourly rollups for charting |
| `ENVIRO_AQI_STATUS` view | AQI classification and alerts |
| `CALCULATE_AQI()` UDF | EPA AQI calculation from PM2.5 |
| `HEAT_INDEX()` UDF | Heat index from temp + humidity |
| `DEW_POINT()` UDF | Dew point calculation |
| Cortex Agent | Natural language queries over sensor data |
| Semantic View | Structured metadata for Cortex Analyst |
| MCP Server | Managed MCP endpoint for agent tools |
| Tasks | Periodic data quality checks |
| Alerts | Budget monitors + anomaly notifications |

---

## Authentication

This project uses **key-pair authentication** (no passwords). The `manage.sh setup` command generates keys automatically.

To register manually:

```sql
ALTER USER YOUR_USERNAME SET RSA_PUBLIC_KEY='<public-key-content>';
```

Supported auth methods:
- RSA key pair (primary, for SDK and CLI)
- PAT (Programmatic Access Token, for CI/CD)
- Snow CLI connections (for management commands)

---

## Cortex Code Activities

Extend this project with CoCo:

```
# Analyze query performance
/workload-performance-analysis

# Check costs
/cost-intelligence

# Debug data quality issues
/data-quality

# Create new semantic views
/semantic-view

# Extend the Cortex Agent
/cortex-agent
```

---

## Tech Stack

- **Ingest**: Snowpipe Streaming v2 (High Performance Architecture)
- **Storage**: Snowflake IOT_LAB.SENSORS with Iceberg-optimized clustering
- **AI**: Cortex Agent + Semantic View + Guardrails
- **Dashboard**: Streamlit in Snowflake
- **Web App**: React
- **Protocol**: MQTT (paho-mqtt)
- **Auth**: Key-pair (RSA 2048-bit)
- **Alerts**: Slack webhooks + Snowflake notifications

---

## Validation Results

```
=== PYTHON SYNTAX === 5/5 PASS
=== PYTEST ===        30/30 tests passed (0.18s)
=== BASH SYNTAX ===   manage.sh PASS
=== CREDENTIALS ===   No hardcoded secrets in templates
=== SQL COMPILE ===   CREATE TABLE, CREATE VIEW, CREATE FUNCTION — all compile clean
=== TABLE CREATED === IOT_LAB.SENSORS.ENVIRO_READINGS (25 columns, clustered, change tracking)
```

---

## MQTT Configuration

- **Broker**: `YOUR_MQTT_BROKER:1883`
- **Topic**: `enviro/snowurban`
- **Device Nickname**: `snowurban`
- **Board Type**: Urban (temperature, humidity, pressure, noise, PM1, PM2.5, PM10)
- **Payload Format**: JSON per [Pimoroni Enviro MQTT spec](https://github.com/pimoroni/enviro/blob/main/documentation/destinations/mqtt.md)

---

## License

Apache 2.0 — Snowflake Solutions Engineering.

## Author

**Timothy Spann** — Senior Solutions Engineer  
[GitHub](https://github.com/tspannhw) | Snowflake
