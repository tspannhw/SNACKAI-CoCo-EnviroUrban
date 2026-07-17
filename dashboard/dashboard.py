"""
Enviro Urban IoT Dashboard — Streamlit
Works both inside Snowflake (SiS) and locally via snowflake-connector-python.
Real-time environmental sensor monitoring for Pimoroni Enviro boards.

Local usage:
    streamlit run dashboard.py -- --port 8502
    DASHBOARD_PORT=8502 streamlit run dashboard.py
"""

import os
import streamlit as st
import pandas as pd
import plotly.express as px
import plotly.graph_objects as go


# --- Page Config ---
st.set_page_config(
    page_title="Enviro Urban IoT Monitor",
    page_icon="🌍",
    layout="wide",
    initial_sidebar_state="expanded",
)


# --- Session (SiS or local) ---
@st.cache_resource
def get_session():
    """Get Snowpark session — works in SiS or locally via key-pair auth."""
    # Try SiS first (Streamlit in Snowflake)
    try:
        from snowflake.snowpark.context import get_active_session
        return get_active_session()
    except Exception:
        pass

    # Local mode: key-pair auth using connections.toml config
    from snowflake.snowpark import Session
    from cryptography.hazmat.primitives import serialization
    import tomllib

    # Read connection config
    conn_name = os.environ.get("SNOW_CONNECTION", "tspann1")
    conn_toml = os.path.expanduser("~/.snowflake/connections.toml")
    conn_cfg = {}
    if os.path.exists(conn_toml):
        with open(conn_toml, "rb") as f:
            all_conns = tomllib.load(f)
        conn_cfg = all_conns.get(conn_name, {})

    account = conn_cfg.get("account", os.environ.get("SNOWFLAKE_ACCOUNT", "SFSENORTHAMERICA-TSPANN-AWS1"))
    user = conn_cfg.get("user", os.environ.get("SNOWFLAKE_USER", "kafkaguy"))
    role = conn_cfg.get("role", os.environ.get("SNOWFLAKE_ROLE", "ACCOUNTADMIN"))
    warehouse = conn_cfg.get("warehouse", os.environ.get("SNOWFLAKE_WAREHOUSE", "INGEST"))
    key_path = conn_cfg.get("private_key_path", os.environ.get(
        "SNOWFLAKE_PRIVATE_KEY_PATH", os.path.expanduser("~/.snowflake/keys/snowflake_private_key.p8")))

    # Load the private key
    key_path = os.path.expanduser(key_path)
    if not os.path.exists(key_path):
        st.error(f"Private key not found at: {key_path}")
        st.info("Generate keys with: openssl genrsa 2048 | openssl pkcs8 -topk8 -inform PEM -out ~/.snowflake/keys/snowflake_private_key.p8 -nocrypt")
        st.stop()

    with open(key_path, "rb") as f:
        private_key = serialization.load_pem_private_key(f.read(), password=None)
    pk_bytes = private_key.private_bytes(
        encoding=serialization.Encoding.DER,
        format=serialization.PrivateFormat.PKCS8,
        encryption_algorithm=serialization.NoEncryption(),
    )

    try:
        session = Session.builder.configs({
            "account": account,
            "user": user,
            "private_key": pk_bytes,
            "role": role,
            "warehouse": warehouse,
            "database": os.environ.get("SNOWFLAKE_DATABASE", "IOT_LAB"),
            "schema": os.environ.get("SNOWFLAKE_SCHEMA", "SENSORS"),
        }).create()
        return session
    except Exception as e:
        st.error(f"Snowflake connection failed: {e}")
        st.stop()


session = get_session()


# --- Helper Functions ---
def run_query(sql: str) -> pd.DataFrame:
    return session.sql(sql).to_pandas()


def safe_metric(value, fmt="{:.1f}"):
    if value is None or pd.isna(value):
        return "—"
    return fmt.format(value)


# --- Sidebar Filters ---
st.sidebar.title("🌍 Enviro Urban")
st.sidebar.markdown("---")

# Device filter
devices_df = run_query("""
    SELECT DISTINCT NICKNAME
    FROM IOT_LAB.SENSORS.ENVIRO_READINGS
    WHERE NICKNAME IS NOT NULL
    ORDER BY NICKNAME
""")
device_options = ["All Devices"] + devices_df["NICKNAME"].tolist()
selected_device = st.sidebar.selectbox("Device", device_options)

# Model filter
models_df = run_query("""
    SELECT DISTINCT MODEL
    FROM IOT_LAB.SENSORS.ENVIRO_READINGS
    WHERE MODEL IS NOT NULL
    ORDER BY MODEL
""")
model_options = ["All Models"] + models_df["MODEL"].tolist()
selected_model = st.sidebar.selectbox("Board Model", model_options)

# Time range filter
time_ranges = {
    "Last 15 minutes": 15,
    "Last 1 hour": 60,
    "Last 6 hours": 360,
    "Last 24 hours": 1440,
    "Last 7 days": 10080,
    "Last 30 days": 43200,
}
selected_range = st.sidebar.selectbox("Time Range", list(time_ranges.keys()), index=2)
minutes_back = time_ranges[selected_range]

# Build WHERE clause (values from selectboxes are pre-validated against DB results)
def sanitize_identifier(val: str) -> str:
    return val.replace("'", "''").replace(";", "").replace("--", "")

where_clauses = [f"READING_TS > DATEADD('minute', -{int(minutes_back)}, CURRENT_TIMESTAMP())"]
if selected_device != "All Devices":
    where_clauses.append(f"NICKNAME = '{sanitize_identifier(selected_device)}'")
if selected_model != "All Models":
    where_clauses.append(f"MODEL = '{sanitize_identifier(selected_model)}'")
where_sql = " AND ".join(where_clauses)

st.sidebar.markdown("---")
st.sidebar.caption(f"Data window: {selected_range}")
if st.sidebar.button("🔄 Refresh"):
    st.rerun()


# --- Header ---
st.title("🌍 Enviro Urban IoT Dashboard")
st.caption("Real-time environmental sensor monitoring • Pimoroni Enviro boards → Snowpipe Streaming v2 → Snowflake")

# --- Key Metrics (Latest Readings) ---
latest_sql = f"""
    SELECT
        NICKNAME,
        MODEL,
        TEMPERATURE_C,
        HUMIDITY_PCT,
        PRESSURE_HPA,
        PM2_5_UG_M3,
        PM10_UG_M3,
        PM1_UG_M3,
        NOISE_DB,
        LUMINANCE_LUX,
        GAS_RESISTANCE_OHMS,
        AQI_RAW,
        WIND_SPEED_MS,
        RAIN_MM,
        READING_TS,
        DATEDIFF('second', READING_TS, CURRENT_TIMESTAMP()) AS AGE_SECONDS
    FROM IOT_LAB.SENSORS.ENVIRO_READINGS
    WHERE {where_sql}
    QUALIFY ROW_NUMBER() OVER (PARTITION BY NICKNAME ORDER BY READING_TS DESC) = 1
    ORDER BY NICKNAME
"""
latest_df = run_query(latest_sql)

if latest_df.empty:
    st.warning("No data found for the selected filters. Try expanding the time range.")
    st.stop()

# --- Real-time Sensor Grid ---
st.subheader("📡 Device Status — Latest Readings")

cols = st.columns(min(len(latest_df), 4))
for idx, row in latest_df.iterrows():
    col = cols[idx % len(cols)]
    with col:
        age_sec = row["AGE_SECONDS"]
        if age_sec < 300:
            status_icon = "🟢"
        elif age_sec < 900:
            status_icon = "🟡"
        else:
            status_icon = "🔴"

        st.markdown(f"### {status_icon} {row['NICKNAME']}")
        st.caption(f"{row['MODEL']} • Last seen {int(age_sec)}s ago")

        m1, m2 = st.columns(2)
        m1.metric("🌡️ Temp", safe_metric(row.get("TEMPERATURE_C"), "{:.1f}°C"))
        m2.metric("💧 Humidity", safe_metric(row.get("HUMIDITY_PCT"), "{:.0f}%"))

        m3, m4 = st.columns(2)
        m3.metric("🔵 Pressure", safe_metric(row.get("PRESSURE_HPA"), "{:.0f} hPa"))
        if row.get("PM2_5_UG_M3") is not None and not pd.isna(row.get("PM2_5_UG_M3")):
            m4.metric("🫁 PM2.5", safe_metric(row.get("PM2_5_UG_M3"), "{:.1f} µg/m³"))
        elif row.get("LUMINANCE_LUX") is not None and not pd.isna(row.get("LUMINANCE_LUX")):
            m4.metric("☀️ Light", safe_metric(row.get("LUMINANCE_LUX"), "{:.0f} lux"))
        else:
            m4.metric("🔊 Noise", safe_metric(row.get("NOISE_DB"), "{:.0f} dB"))

        st.markdown("---")


# --- Time-series Charts ---
st.subheader("📈 Time-Series Trends")

ts_sql = f"""
    SELECT
        READING_TS,
        NICKNAME,
        MODEL,
        TEMPERATURE_C,
        HUMIDITY_PCT,
        PRESSURE_HPA,
        PM2_5_UG_M3,
        PM10_UG_M3,
        NOISE_DB,
        LUMINANCE_LUX,
        AQI_RAW
    FROM IOT_LAB.SENSORS.ENVIRO_READINGS
    WHERE {where_sql}
    ORDER BY READING_TS ASC
"""
ts_df = run_query(ts_sql)

if not ts_df.empty:
    tab_temp, tab_humid, tab_press, tab_air = st.tabs(
        ["🌡️ Temperature", "💧 Humidity", "🔵 Pressure", "🫁 Air Quality"]
    )

    with tab_temp:
        fig = px.line(
            ts_df,
            x="READING_TS",
            y="TEMPERATURE_C",
            color="NICKNAME",
            title="Temperature Over Time",
            labels={"READING_TS": "Time", "TEMPERATURE_C": "°C"},
        )
        fig.update_layout(height=400, hovermode="x unified")
        st.plotly_chart(fig, use_container_width=True)

    with tab_humid:
        fig = px.line(
            ts_df,
            x="READING_TS",
            y="HUMIDITY_PCT",
            color="NICKNAME",
            title="Humidity Over Time",
            labels={"READING_TS": "Time", "HUMIDITY_PCT": "%"},
        )
        fig.update_layout(height=400, hovermode="x unified")
        st.plotly_chart(fig, use_container_width=True)

    with tab_press:
        fig = px.line(
            ts_df,
            x="READING_TS",
            y="PRESSURE_HPA",
            color="NICKNAME",
            title="Barometric Pressure Over Time",
            labels={"READING_TS": "Time", "PRESSURE_HPA": "hPa"},
        )
        fig.update_layout(height=400, hovermode="x unified")
        st.plotly_chart(fig, use_container_width=True)

    with tab_air:
        pm_df = ts_df[ts_df["PM2_5_UG_M3"].notna()]
        if not pm_df.empty:
            fig = px.line(
                pm_df,
                x="READING_TS",
                y="PM2_5_UG_M3",
                color="NICKNAME",
                title="PM2.5 Particulate Matter Over Time",
                labels={"READING_TS": "Time", "PM2_5_UG_M3": "µg/m³"},
            )
            fig.add_hline(y=12, line_dash="dash", line_color="green", annotation_text="Good (EPA)")
            fig.add_hline(y=35.4, line_dash="dash", line_color="orange", annotation_text="Moderate")
            fig.add_hline(y=55.4, line_dash="dash", line_color="red", annotation_text="Unhealthy (Sensitive)")
            fig.update_layout(height=400, hovermode="x unified")
            st.plotly_chart(fig, use_container_width=True)
        else:
            st.info("No PM2.5 data available for selected devices (Urban boards only).")


# --- AQI Gauge ---
st.subheader("🎯 Air Quality Index")

aqi_sql = f"""
    SELECT
        NICKNAME,
        PM2_5_UG_M3,
        PM10_UG_M3,
        CASE
            WHEN PM2_5_UG_M3 <= 12.0 THEN 'Good'
            WHEN PM2_5_UG_M3 <= 35.4 THEN 'Moderate'
            WHEN PM2_5_UG_M3 <= 55.4 THEN 'Unhealthy (Sensitive Groups)'
            WHEN PM2_5_UG_M3 <= 150.4 THEN 'Unhealthy'
            WHEN PM2_5_UG_M3 <= 250.4 THEN 'Very Unhealthy'
            ELSE 'Hazardous'
        END AS AQI_CATEGORY,
        CASE
            WHEN PM2_5_UG_M3 <= 12.0 THEN 1
            WHEN PM2_5_UG_M3 <= 35.4 THEN 2
            WHEN PM2_5_UG_M3 <= 55.4 THEN 3
            WHEN PM2_5_UG_M3 <= 150.4 THEN 4
            WHEN PM2_5_UG_M3 <= 250.4 THEN 5
            ELSE 6
        END AS AQI_LEVEL
    FROM IOT_LAB.SENSORS.ENVIRO_READINGS
    WHERE {where_sql} AND PM2_5_UG_M3 IS NOT NULL
    QUALIFY ROW_NUMBER() OVER (PARTITION BY NICKNAME ORDER BY READING_TS DESC) = 1
"""
aqi_df = run_query(aqi_sql)

if not aqi_df.empty:
    aqi_cols = st.columns(min(len(aqi_df), 4))
    color_map = {1: "green", 2: "gold", 3: "orange", 4: "red", 5: "purple", 6: "maroon"}

    for idx, row in aqi_df.iterrows():
        with aqi_cols[idx % len(aqi_cols)]:
            pm_val = row["PM2_5_UG_M3"]
            level = row["AQI_LEVEL"]
            color = color_map.get(level, "gray")

            fig = go.Figure(go.Indicator(
                mode="gauge+number",
                value=pm_val,
                title={"text": f"{row['NICKNAME']}<br><span style='font-size:0.7em'>{row['AQI_CATEGORY']}</span>"},
                gauge={
                    "axis": {"range": [0, 300]},
                    "bar": {"color": color},
                    "steps": [
                        {"range": [0, 12], "color": "lightgreen"},
                        {"range": [12, 35.4], "color": "lightyellow"},
                        {"range": [35.4, 55.4], "color": "navajowhite"},
                        {"range": [55.4, 150.4], "color": "lightsalmon"},
                        {"range": [150.4, 250.4], "color": "plum"},
                        {"range": [250.4, 300], "color": "lightcoral"},
                    ],
                    "threshold": {
                        "line": {"color": "black", "width": 3},
                        "thickness": 0.8,
                        "value": pm_val,
                    },
                },
                number={"suffix": " µg/m³"},
            ))
            fig.update_layout(height=250, margin=dict(t=80, b=20, l=20, r=20))
            st.plotly_chart(fig, use_container_width=True)
else:
    st.info("No AQI data available. AQI requires Urban boards with PM2.5 sensors.")


# --- Device Health Status ---
st.subheader("🏥 Device Health")

health_sql = f"""
    SELECT
        NICKNAME,
        MODEL,
        MIN(READING_TS) AS FIRST_SEEN,
        MAX(READING_TS) AS LAST_SEEN,
        COUNT(*) AS TOTAL_READINGS,
        DATEDIFF('second', MAX(READING_TS), CURRENT_TIMESTAMP()) AS SECONDS_SINCE_LAST,
        ROUND(COUNT(*) / GREATEST(DATEDIFF('hour', MIN(READING_TS), MAX(READING_TS)), 1), 1) AS READINGS_PER_HOUR,
        CASE
            WHEN DATEDIFF('minute', MAX(READING_TS), CURRENT_TIMESTAMP()) < 5 THEN 'Online'
            WHEN DATEDIFF('minute', MAX(READING_TS), CURRENT_TIMESTAMP()) < 30 THEN 'Delayed'
            ELSE 'Offline'
        END AS STATUS
    FROM IOT_LAB.SENSORS.ENVIRO_READINGS
    WHERE READING_TS > DATEADD('day', -30, CURRENT_TIMESTAMP())
    GROUP BY NICKNAME, MODEL
    ORDER BY LAST_SEEN DESC
"""
health_df = run_query(health_sql)

if not health_df.empty:
    status_colors = {"Online": "🟢", "Delayed": "🟡", "Offline": "🔴"}
    health_df["STATUS_ICON"] = health_df["STATUS"].map(status_colors)
    health_df["DISPLAY_STATUS"] = health_df["STATUS_ICON"] + " " + health_df["STATUS"]

    st.dataframe(
        health_df[["NICKNAME", "MODEL", "DISPLAY_STATUS", "LAST_SEEN", "TOTAL_READINGS", "READINGS_PER_HOUR"]].rename(
            columns={
                "NICKNAME": "Device",
                "MODEL": "Board",
                "DISPLAY_STATUS": "Status",
                "LAST_SEEN": "Last Reading",
                "TOTAL_READINGS": "Total Readings",
                "READINGS_PER_HOUR": "Readings/hr",
            }
        ),
        use_container_width=True,
        hide_index=True,
    )
else:
    st.info("No device health data available.")


# --- Anomaly Alerts Panel ---
st.subheader("⚠️ Anomaly Alerts")

anomaly_sql = f"""
    SELECT * FROM (
        SELECT
            NICKNAME,
            MODEL,
            READING_TS,
            TEMPERATURE_C,
            HUMIDITY_PCT,
            PM2_5_UG_M3,
            CASE
                WHEN TEMPERATURE_C > 50 THEN 'Extreme Temperature (>50°C)'
                WHEN TEMPERATURE_C < -20 THEN 'Extreme Cold (<-20°C)'
                WHEN HUMIDITY_PCT > 100 THEN 'Invalid Humidity (>100%)'
                WHEN HUMIDITY_PCT < 0 THEN 'Invalid Humidity (<0%)'
                WHEN PM2_5_UG_M3 > 150 THEN 'Unhealthy Air Quality (PM2.5 > 150)'
                WHEN PM2_5_UG_M3 > 55.4 THEN 'Poor Air Quality (PM2.5 > 55.4)'
                WHEN PRESSURE_HPA < 900 THEN 'Low Pressure (<900 hPa)'
                WHEN PRESSURE_HPA > 1100 THEN 'High Pressure (>1100 hPa)'
                ELSE NULL
            END AS ANOMALY_TYPE
        FROM IOT_LAB.SENSORS.ENVIRO_READINGS
        WHERE {where_sql}
    )
    WHERE ANOMALY_TYPE IS NOT NULL
    ORDER BY READING_TS DESC
    LIMIT 50
"""
anomaly_df = run_query(anomaly_sql)

if not anomaly_df.empty:
    st.warning(f"Found {len(anomaly_df)} anomalies in the selected time range.")
    st.dataframe(
        anomaly_df[["READING_TS", "NICKNAME", "MODEL", "ANOMALY_TYPE", "TEMPERATURE_C", "HUMIDITY_PCT", "PM2_5_UG_M3"]].rename(
            columns={
                "READING_TS": "Time",
                "NICKNAME": "Device",
                "MODEL": "Board",
                "ANOMALY_TYPE": "Alert",
                "TEMPERATURE_C": "Temp (°C)",
                "HUMIDITY_PCT": "Humidity (%)",
                "PM2_5_UG_M3": "PM2.5 (µg/m³)",
            }
        ),
        use_container_width=True,
        hide_index=True,
    )
else:
    st.success("No anomalies detected in the selected time range.")


# --- Data Volume Stats ---
st.subheader("📊 Data Volume")

vol_col1, vol_col2 = st.columns(2)

with vol_col1:
    count_sql = f"""
        SELECT
            COUNT(*) AS TOTAL_ROWS,
            COUNT(DISTINCT NICKNAME) AS UNIQUE_DEVICES,
            COUNT(DISTINCT MODEL) AS UNIQUE_MODELS,
            MIN(READING_TS) AS EARLIEST,
            MAX(READING_TS) AS LATEST
        FROM IOT_LAB.SENSORS.ENVIRO_READINGS
        WHERE {where_sql}
    """
    stats_df = run_query(count_sql)
    if not stats_df.empty:
        row = stats_df.iloc[0]
        st.metric("Total Readings", f"{int(row['TOTAL_ROWS']):,}")
        st.metric("Unique Devices", int(row["UNIQUE_DEVICES"]))
        st.metric("Board Models", int(row["UNIQUE_MODELS"]))

with vol_col2:
    hourly_sql = f"""
        SELECT
            DATE_TRUNC('hour', READING_TS) AS HOUR,
            COUNT(*) AS READINGS
        FROM IOT_LAB.SENSORS.ENVIRO_READINGS
        WHERE {where_sql}
        GROUP BY HOUR
        ORDER BY HOUR ASC
    """
    hourly_df = run_query(hourly_sql)
    if not hourly_df.empty:
        fig = px.bar(
            hourly_df,
            x="HOUR",
            y="READINGS",
            title="Readings Per Hour",
            labels={"HOUR": "Time", "READINGS": "Count"},
        )
        fig.update_layout(height=250, showlegend=False)
        st.plotly_chart(fig, use_container_width=True)


# --- Footer ---
st.markdown("---")
st.caption(
    "Built with Streamlit in Snowflake • Data via Snowpipe Streaming v2 • "
    "Pimoroni Enviro Urban/Weather/Indoor/Grow boards"
)
