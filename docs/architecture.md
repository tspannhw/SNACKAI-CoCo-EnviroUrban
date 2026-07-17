# Architecture — EnviroUrban IoT Pipeline

## Overview

The EnviroUrban pipeline ingests environmental sensor data from Pimoroni Enviro boards via MQTT, streams it into Snowflake using the high-performance Snowpipe Streaming v2 SDK, and exposes it through real-time dashboards and a Cortex AI Agent.

---

## Data Flow

```mermaid
flowchart LR
    subgraph Edge["Edge Devices"]
        EU[Enviro Urban]
        EW[Enviro Weather]
        EI[Enviro Indoor]
        EG[Enviro Grow]
    end

    subgraph Broker["MQTT Broker"]
        MB[Mosquitto<br/>YOUR_MQTT_BROKER:1883]
    end

    subgraph Ingest["Ingest Layer"]
        MR[mqtt_reader.py<br/>Snowpipe Streaming v2 SDK]
    end

    subgraph Snowflake["Snowflake"]
        T[ENVIRO_READINGS<br/>Clustered Table]
        V1[Latest Readings View]
        V2[Hourly Aggregates View]
        V3[AQI Status View]
        SV[Semantic View]
        CA[Cortex Agent]
        MCP[MCP Server]
    end

    subgraph Consumers["Consumers"]
        ST[Streamlit Dashboard]
        RA[React App]
        NL[Natural Language<br/>Queries]
    end

    EU & EW & EI & EG -->|MQTT JSON| MB
    MB -->|Subscribe enviro/snowurban| MR
    MR -->|insertRows()| T
    T --> V1 & V2 & V3
    V1 & V2 & V3 --> ST & RA
    SV --> CA
    CA --> MCP
    MCP --> NL
```

---

## System Components

```mermaid
graph TB
    subgraph Hardware["Hardware Layer"]
        S1[Enviro Urban<br/>PM sensors + noise]
        S2[Enviro Weather<br/>Wind + rain]
        S3[Enviro Indoor<br/>VOC + light]
        S4[Enviro Grow<br/>Soil moisture]
    end

    subgraph Transport["Transport Layer"]
        MQTT[MQTT Broker<br/>Topic: enviro/snowurban]
    end

    subgraph Application["Application Layer"]
        PY[Python MQTT Reader<br/>paho-mqtt + snowpipe-streaming]
        REST[REST API Variant<br/>For Raspberry Pi / Jetson]
    end

    subgraph Storage["Storage Layer"]
        ICE[Snowflake Table<br/>Iceberg-optimized<br/>Clustered + Row Timestamps]
        RAW[RAW_DATA VARIANT<br/>Full payload archive]
    end

    subgraph Compute["Compute Layer"]
        UDF[UDFs<br/>AQI, Heat Index, Dew Point]
        PROC[Procedures<br/>Data Quality, Anomaly Detection]
        TASK[Tasks<br/>Scheduled Quality Checks]
    end

    subgraph Intelligence["AI Layer"]
        SEM[Semantic View<br/>Documented metrics + synonyms]
        AGT[Cortex Agent<br/>Skills + Guardrails]
        MCPS[MCP Server<br/>Tool exposure]
    end

    subgraph Presentation["Presentation Layer"]
        DASH[Streamlit Dashboard<br/>Real-time monitoring]
        APP[React App<br/>Historical analysis]
        ALERT[Slack Alerts<br/>Anomaly notifications]
    end

    S1 & S2 & S3 & S4 --> MQTT
    MQTT --> PY & REST
    PY & REST --> ICE
    ICE --> RAW
    ICE --> UDF & PROC
    PROC --> TASK
    ICE --> SEM
    SEM --> AGT --> MCPS
    ICE --> DASH & APP
    TASK --> ALERT
```

---

## Deployment Topology

```mermaid
graph TB
    subgraph Local["Developer Machine / Server"]
        MQR[mqtt_reader.py<br/>Long-running process]
        SL[Streamlit<br/>localhost:8501]
        RC[React Dev Server<br/>localhost:3000]
        CLI[Snow CLI<br/>Connection: tspann1]
    end

    subgraph Cloud["Snowflake Cloud"]
        WH[Warehouse: INGEST<br/>X-Small]
        DB[(IOT_LAB.SENSORS)]
        SIS[Streamlit in Snowflake<br/>Production dashboard]
        CAGT[Cortex Agent<br/>Serverless]
        MCPSVR[MCP Server<br/>Managed]
        ALERTS[Alert Notifications<br/>Slack webhook]
    end

    subgraph Edge["Edge Network"]
        BROKER[MQTT Broker<br/>YOUR_MQTT_BROKER]
        BOARDS[Enviro Boards<br/>WiFi connected]
    end

    BOARDS -->|WiFi| BROKER
    BROKER -->|TCP 1883| MQR
    MQR -->|Snowpipe Streaming| DB
    CLI -->|Key-pair auth| WH
    DB --> SIS & CAGT
    CAGT --> MCPSVR
    WH --> ALERTS
```

---

## Design Decisions

### Why Snowpipe Streaming v2 (not Snowpipe or COPY INTO)?

| Criteria | Snowpipe Classic | COPY INTO | Snowpipe Streaming v2 |
|----------|-----------------|-----------|----------------------|
| Latency | ~1 minute | Manual/scheduled | **Sub-second** |
| Cost | Per-file serverless | Warehouse time | **Minimal (no staging)** |
| Complexity | Needs stage + notification | Needs orchestration | **SDK call only** |
| Throughput | Limited by file size | Batch dependent | **High (100K+ rows/sec)** |

Streaming v2 is ideal for IoT: continuous small payloads needing real-time availability.

### Why superset schema (not per-board tables)?

- Simpler queries across all devices
- Single semantic view covers all metrics
- NULL columns for absent sensors are cheap in columnar storage
- Clustering on `(MODEL, NICKNAME, READING_TS)` enables efficient per-board queries

### Why Cortex Agent over Cortex Analyst?

- Agent supports skills (data retrieval + computation)
- Guardrails ensure safe responses
- MCP Server enables external tool integration
- Semantic View provides the structured context Analyst needs, Agent can use it too

### Why MQTT (not HTTP/REST for ingest)?

- Enviro boards natively publish MQTT — zero firmware changes needed
- Pub/sub decouples producers from consumers
- QoS levels handle unreliable WiFi
- Wildcard subscriptions (`enviro/snowurban`) catch all board types automatically
- REST variant provided for edge devices that can't reach the MQTT broker

---

## Security Model

- **No passwords** — RSA key-pair authentication only
- Private keys stored at `~/.snowflake/rsa_key.p8` (mode 600)
- MQTT credentials isolated in `.env` (gitignored)
- Snowflake connection via named Snow CLI connection
- Cortex Guardrails prevent prompt injection and data leakage
- Resource budgets limit agent token consumption

---

## Cost Controls

- Warehouse: INGEST (X-Small, auto-suspend 60s)
- Budget alerts at 80% and 100% thresholds
- Resource budgets on Cortex Agent calls
- Smallest viable model selected for AI functions
- Tasks run on serverless compute (pay-per-use)
- Monitoring via `SNOWFLAKE.ACCOUNT_USAGE` views
