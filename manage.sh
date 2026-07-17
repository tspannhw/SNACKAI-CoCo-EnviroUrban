#!/usr/bin/env bash
set -euo pipefail

# ============================================================================
# EnviroUrban IoT Pipeline — Management Script
# ============================================================================
# Usage: ./manage.sh <command>
# Commands: install, setup, install-sql, status, download, list, backup,
#           stop, stop-snowflake, start, deploy, test, validate, build,
#           run-dashboard, help
# ============================================================================

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS_DIR="${PROJECT_DIR}/scripts"
SQL_DIR="${SCRIPTS_DIR}/sql"
LOGS_DIR="${PROJECT_DIR}/logs"
BACKUPS_DIR="${PROJECT_DIR}/backups"
APP_DIR="${PROJECT_DIR}/app"
DASHBOARD_DIR="${PROJECT_DIR}/dashboard"
TESTS_DIR="${PROJECT_DIR}/tests"
PID_DIR="${PROJECT_DIR}/.pids"

# Load .env if present
if [[ -f "${PROJECT_DIR}/.env" ]]; then
    set -a
    source "${PROJECT_DIR}/.env"
    set +a
fi

# Snowflake connection (uses snow CLI connection name)
SNOW_CONNECTION="${SNOW_CONNECTION:-tspann1}"
SNOW_WAREHOUSE="${SNOWFLAKE_WAREHOUSE:-INGEST}"
SNOW_DATABASE="${SNOWFLAKE_DATABASE:-IOT_LAB}"
SNOW_SCHEMA="${SNOWFLAKE_SCHEMA:-SENSORS}"

# Service ports (configurable via env or .env)
DASHBOARD_PORT="${DASHBOARD_PORT:-8502}"
REACT_PORT="${REACT_PORT:-3456}"
API_PORT="${API_PORT:-8080}"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

log_info()  { echo -e "${GREEN}[INFO]${NC} $*"; }
log_warn()  { echo -e "${YELLOW}[WARN]${NC} $*"; }
log_error() { echo -e "${RED}[ERROR]${NC} $*"; }
log_header(){ echo -e "\n${BLUE}═══════════════════════════════════════════════════════════${NC}"; echo -e "${BLUE} $*${NC}"; echo -e "${BLUE}═══════════════════════════════════════════════════════════${NC}\n"; }

ensure_dirs() {
    mkdir -p "${LOGS_DIR}" "${BACKUPS_DIR}" "${PID_DIR}"
}

# ============================================================================
# install — Install Python + Node dependencies
# ============================================================================
cmd_install() {
    log_header "Installing Dependencies"

    # Python dependencies
    log_info "Installing Python dependencies..."
    if [[ -f "${PROJECT_DIR}/requirements.txt" ]]; then
        pip install -r "${PROJECT_DIR}/requirements.txt" --quiet
        log_info "Python packages installed."
    else
        log_warn "requirements.txt not found — skipping Python deps."
    fi

    # Node dependencies (React app)
    if [[ -f "${APP_DIR}/package.json" ]]; then
        log_info "Installing Node.js dependencies..."
        cd "${APP_DIR}" && npm install --silent
        cd "${PROJECT_DIR}"
        log_info "Node packages installed."
    else
        log_warn "app/package.json not found — skipping Node deps."
    fi

    log_info "All dependencies installed."
}

# ============================================================================
# setup — Generate keypair, create Snowflake objects, configure environment
# ============================================================================
cmd_setup() {
    log_header "Project Setup"

    ensure_dirs

    # Generate RSA key pair if not present
    local key_dir="${HOME}/.snowflake"
    local key_path="${key_dir}/rsa_key.p8"

    if [[ ! -f "${key_path}" ]]; then
        log_info "Generating RSA key pair for Snowflake auth..."
        mkdir -p "${key_dir}"
        openssl genrsa 2048 | openssl pkcs8 -topk8 -inform PEM -out "${key_path}" -nocrypt
        openssl rsa -in "${key_path}" -pubout -out "${key_dir}/rsa_key.pub"
        chmod 600 "${key_path}"
        log_info "Key pair generated at ${key_dir}/"
        log_warn "Register the public key with your Snowflake user:"
        echo ""
        echo "  ALTER USER kafkaguy SET RSA_PUBLIC_KEY='$(grep -v "^-" "${key_dir}/rsa_key.pub" | tr -d '\n')';"
        echo ""
    else
        log_info "RSA key pair already exists at ${key_path}"
    fi

    # Create config.yaml from template if not present
    if [[ ! -f "${SCRIPTS_DIR}/config.yaml" ]] && [[ -f "${SCRIPTS_DIR}/config.yaml.template" ]]; then
        cp "${SCRIPTS_DIR}/config.yaml.template" "${SCRIPTS_DIR}/config.yaml"
        log_info "Created scripts/config.yaml from template. Edit with your values."
    fi

    # Create .env from example if not present
    if [[ ! -f "${PROJECT_DIR}/.env" ]] && [[ -f "${PROJECT_DIR}/.env.example" ]]; then
        cp "${PROJECT_DIR}/.env.example" "${PROJECT_DIR}/.env"
        log_info "Created .env from .env.example. Edit with your values."
    fi

    # Install SQL objects
    cmd_install_sql

    log_info "Setup complete."
}

# ============================================================================
# install-sql — Execute all SQL scripts in order
# ============================================================================
cmd_install_sql() {
    log_header "Installing SQL Objects"

    if [[ ! -d "${SQL_DIR}" ]]; then
        log_error "SQL directory not found: ${SQL_DIR}"
        return 1
    fi

    local sql_files
    sql_files=$(find "${SQL_DIR}" -name "*.sql" -type f | sort)

    if [[ -z "${sql_files}" ]]; then
        log_warn "No SQL files found in ${SQL_DIR}"
        return 0
    fi

    for sql_file in ${sql_files}; do
        local filename
        filename=$(basename "${sql_file}")
        log_info "Executing ${filename}..."

        if snow sql --connection "${SNOW_CONNECTION}" \
            --warehouse "${SNOW_WAREHOUSE}" \
            --database "${SNOW_DATABASE}" \
            --schema "${SNOW_SCHEMA}" \
            -f "${sql_file}" 2>"${LOGS_DIR}/sql_${filename}.log"; then
            log_info "  ✓ ${filename} succeeded"
        else
            log_error "  ✗ ${filename} failed — see logs/sql_${filename}.log"
            return 1
        fi
    done

    log_info "All SQL scripts executed."
}

# ============================================================================
# status — Show running services and system health
# ============================================================================
cmd_status() {
    log_header "Service Status"

    # Check MQTT reader
    if [[ -f "${PID_DIR}/mqtt_reader.pid" ]]; then
        local pid
        pid=$(cat "${PID_DIR}/mqtt_reader.pid")
        if kill -0 "${pid}" 2>/dev/null; then
            log_info "MQTT Reader:    ${GREEN}RUNNING${NC} (PID: ${pid})"
        else
            log_warn "MQTT Reader:    ${RED}STOPPED${NC} (stale PID file)"
            rm -f "${PID_DIR}/mqtt_reader.pid"
        fi
    else
        log_info "MQTT Reader:    ${YELLOW}NOT STARTED${NC}"
    fi

    # Check React app
    if [[ -f "${PID_DIR}/react_app.pid" ]]; then
        local pid
        pid=$(cat "${PID_DIR}/react_app.pid")
        if kill -0 "${pid}" 2>/dev/null; then
            log_info "React App:      ${GREEN}RUNNING${NC} (PID: ${pid})"
        else
            log_warn "React App:      ${RED}STOPPED${NC} (stale PID file)"
            rm -f "${PID_DIR}/react_app.pid"
        fi
    else
        log_info "React App:      ${YELLOW}NOT STARTED${NC}"
    fi

    # Check Streamlit
    if [[ -f "${PID_DIR}/streamlit.pid" ]]; then
        local pid
        pid=$(cat "${PID_DIR}/streamlit.pid")
        if kill -0 "${pid}" 2>/dev/null; then
            log_info "Streamlit:      ${GREEN}RUNNING${NC} (PID: ${pid})"
        else
            log_warn "Streamlit:      ${RED}STOPPED${NC} (stale PID file)"
            rm -f "${PID_DIR}/streamlit.pid"
        fi
    else
        log_info "Streamlit:      ${YELLOW}NOT STARTED${NC}"
    fi

    echo ""

    # Snowflake connectivity check
    log_info "Snowflake Connection Test..."
    if snow sql --connection "${SNOW_CONNECTION}" \
        -q "SELECT CURRENT_TIMESTAMP() AS ts, CURRENT_WAREHOUSE() AS wh, CURRENT_DATABASE() AS db" \
        --warehouse "${SNOW_WAREHOUSE}" \
        --database "${SNOW_DATABASE}" 2>/dev/null; then
        log_info "Snowflake:      ${GREEN}CONNECTED${NC}"
    else
        log_error "Snowflake:      ${RED}DISCONNECTED${NC}"
    fi

    # Row count
    echo ""
    log_info "Recent data check..."
    snow sql --connection "${SNOW_CONNECTION}" \
        --warehouse "${SNOW_WAREHOUSE}" \
        --database "${SNOW_DATABASE}" \
        --schema "${SNOW_SCHEMA}" \
        -q "SELECT COUNT(*) AS total_rows, MAX(READING_TS) AS latest_reading FROM ENVIRO_READINGS" 2>/dev/null || true
}

# ============================================================================
# download — Pull latest from git
# ============================================================================
cmd_download() {
    log_header "Downloading Latest"

    if [[ -d "${PROJECT_DIR}/.git" ]]; then
        log_info "Pulling latest changes from remote..."
        cd "${PROJECT_DIR}"
        git pull --rebase
        log_info "Repository updated."
    else
        log_warn "Not a git repository. Initialize with:"
        echo "  git init && git remote add origin <url>"
    fi
}

# ============================================================================
# list — Show Snowflake objects in the project schema
# ============================================================================
cmd_list() {
    log_header "Snowflake Objects in ${SNOW_DATABASE}.${SNOW_SCHEMA}"

    local queries=(
        "SHOW TABLES IN ${SNOW_DATABASE}.${SNOW_SCHEMA}"
        "SHOW VIEWS IN ${SNOW_DATABASE}.${SNOW_SCHEMA}"
        "SHOW PIPES IN ${SNOW_DATABASE}.${SNOW_SCHEMA}"
        "SHOW FUNCTIONS IN ${SNOW_DATABASE}.${SNOW_SCHEMA}"
        "SHOW PROCEDURES IN ${SNOW_DATABASE}.${SNOW_SCHEMA}"
        "SHOW TASKS IN ${SNOW_DATABASE}.${SNOW_SCHEMA}"
        "SHOW ALERTS IN ${SNOW_DATABASE}.${SNOW_SCHEMA}"
    )

    for query in "${queries[@]}"; do
        echo ""
        log_info "${query}"
        snow sql --connection "${SNOW_CONNECTION}" \
            --warehouse "${SNOW_WAREHOUSE}" \
            -q "${query}" 2>/dev/null || log_warn "  (query failed or no results)"
    done
}

# ============================================================================
# backup — Export data to local backup files
# ============================================================================
cmd_backup() {
    log_header "Backing Up Data"

    ensure_dirs

    local timestamp
    timestamp=$(date +"%Y%m%d_%H%M%S")
    local backup_file="${BACKUPS_DIR}/enviro_readings_${timestamp}.csv"

    log_info "Exporting recent data to ${backup_file}..."

    snow sql --connection "${SNOW_CONNECTION}" \
        --warehouse "${SNOW_WAREHOUSE}" \
        --database "${SNOW_DATABASE}" \
        --schema "${SNOW_SCHEMA}" \
        -q "SELECT * FROM ENVIRO_READINGS ORDER BY READING_TS DESC LIMIT 10000" \
        --format csv > "${backup_file}" 2>/dev/null

    if [[ -s "${backup_file}" ]]; then
        local size
        size=$(du -h "${backup_file}" | cut -f1)
        log_info "Backup complete: ${backup_file} (${size})"
    else
        log_warn "No data exported (table may be empty)."
        rm -f "${backup_file}"
    fi

    # Clean old backups (keep last 10)
    local count
    count=$(find "${BACKUPS_DIR}" -name "enviro_readings_*.csv" | wc -l | tr -d ' ')
    if [[ "${count}" -gt 10 ]]; then
        log_info "Cleaning old backups (keeping last 10)..."
        find "${BACKUPS_DIR}" -name "enviro_readings_*.csv" | sort | head -n -10 | xargs rm -f
    fi
}

# ============================================================================
# stop — Stop running services
# ============================================================================
cmd_stop() {
    log_header "Stopping Services"

    local service="${1:-all}"

    stop_service() {
        local name="$1"
        local pid_file="${PID_DIR}/${name}.pid"

        if [[ -f "${pid_file}" ]]; then
            local pid
            pid=$(cat "${pid_file}")
            if kill -0 "${pid}" 2>/dev/null; then
                log_info "Stopping ${name} (PID: ${pid})..."
                kill "${pid}" 2>/dev/null || true
                sleep 2
                # Force kill if still running
                if kill -0 "${pid}" 2>/dev/null; then
                    kill -9 "${pid}" 2>/dev/null || true
                fi
                log_info "  ✓ ${name} stopped"
            else
                log_warn "${name} not running (stale PID)."
            fi
            rm -f "${pid_file}"
        else
            log_info "${name} is not running."
        fi
    }

    case "${service}" in
        mqtt|mqtt_reader)
            stop_service "mqtt_reader"
            ;;
        react|app)
            stop_service "react_app"
            stop_service "api_server"
            ;;
        api)
            stop_service "api_server"
            ;;
        streamlit|dashboard)
            stop_service "streamlit"
            ;;
        all)
            stop_service "mqtt_reader"
            stop_service "api_server"
            stop_service "react_app"
            stop_service "streamlit"
            ;;
        *)
            log_error "Unknown service: ${service}"
            echo "  Available: mqtt, react, api, streamlit, all"
            return 1
            ;;
    esac
}

# ============================================================================
# stop-snowflake — Suspend/stop ALL Snowflake objects (tasks, alerts, warehouses, etc.)
# ============================================================================
cmd_stop_snowflake() {
    log_header "Stopping All Snowflake Objects"

    local db="${SNOW_DATABASE}"
    local schema="${SNOW_SCHEMA}"
    local fqn="${db}.${schema}"
    local errors=0

    run_sf_sql() {
        local desc="$1"
        local sql="$2"
        log_info "  ${desc}..."
        if snow sql --connection "${SNOW_CONNECTION}" \
            --query "${sql}" 2>/dev/null; then
            log_info "    ✓ Done"
        else
            log_warn "    ⚠ Failed or nothing to stop: ${desc}"
            ((errors++)) || true
        fi
    }

    # --- 1. Suspend Tasks ---
    log_info "Suspending tasks in ${fqn}..."
    local tasks
    tasks=$(snow sql --connection "${SNOW_CONNECTION}" \
        --query "SELECT '\"' || DATABASE_NAME || '\".\"' || SCHEMA_NAME || '\".\"' || NAME || '\"' AS FQN FROM TABLE(INFORMATION_SCHEMA.TASK_DEPENDENTS(TASK_NAME => NULL, RECURSIVE => FALSE)) WHERE DATABASE_NAME = '${db}' AND SCHEMA_NAME = '${schema}' AND STATE = 'started'" \
        --format json 2>/dev/null || echo "[]")

    if [[ "${tasks}" != "[]" && -n "${tasks}" ]]; then
        echo "${tasks}" | python3 -c "
import sys, json
try:
    rows = json.load(sys.stdin)
    for r in rows:
        fqn = r.get('FQN', '')
        if fqn:
            print(fqn)
except: pass
" | while IFS= read -r task_fqn; do
            run_sf_sql "Suspending task ${task_fqn}" "ALTER TASK ${task_fqn} SUSPEND"
        done
    else
        # Fallback: suspend all tasks via SHOW
        log_info "  Using SHOW TASKS fallback..."
        snow sql --connection "${SNOW_CONNECTION}" \
            --query "SHOW TASKS IN ${fqn}" --format json 2>/dev/null | \
            python3 -c "
import sys, json
try:
    rows = json.load(sys.stdin)
    for r in rows:
        if r.get('state', '').lower() in ('started', 'running'):
            name = r.get('name', '')
            if name:
                print(name)
except: pass
" | while IFS= read -r tname; do
            run_sf_sql "Suspending task ${tname}" "ALTER TASK ${fqn}.${tname} SUSPEND"
        done
    fi

    # --- 2. Suspend Alerts ---
    log_info "Suspending alerts in ${fqn}..."
    snow sql --connection "${SNOW_CONNECTION}" \
        --query "SHOW ALERTS IN ${fqn}" --format json 2>/dev/null | \
        python3 -c "
import sys, json
try:
    rows = json.load(sys.stdin)
    for r in rows:
        if r.get('state', '').lower() == 'started':
            print(r.get('name', ''))
except: pass
" | while IFS= read -r alert_name; do
        run_sf_sql "Suspending alert ${alert_name}" "ALTER ALERT ${fqn}.${alert_name} SUSPEND"
    done

    # --- 3. Suspend Warehouses ---
    log_info "Suspending warehouse ${SNOW_WAREHOUSE}..."
    run_sf_sql "Suspending warehouse ${SNOW_WAREHOUSE}" \
        "ALTER WAREHOUSE ${SNOW_WAREHOUSE} SUSPEND"

    # --- 4. Drop Search Optimization ---
    log_info "Removing search optimization on tables in ${fqn}..."
    snow sql --connection "${SNOW_CONNECTION}" \
        --query "SHOW TABLES IN ${fqn}" --format json 2>/dev/null | \
        python3 -c "
import sys, json
try:
    rows = json.load(sys.stdin)
    for r in rows:
        if r.get('search_optimization', '') == 'ON':
            print(r.get('name', ''))
except: pass
" | while IFS= read -r tbl_name; do
        run_sf_sql "Removing search optimization on ${tbl_name}" \
            "ALTER TABLE ${fqn}.${tbl_name} DROP SEARCH OPTIMIZATION"
    done

    # --- 5. Pause Pipes (Snowpipe) ---
    log_info "Pausing pipes in ${fqn}..."
    snow sql --connection "${SNOW_CONNECTION}" \
        --query "SHOW PIPES IN ${fqn}" --format json 2>/dev/null | \
        python3 -c "
import sys, json
try:
    rows = json.load(sys.stdin)
    for r in rows:
        if r.get('notification_channel', '') or True:
            print(r.get('name', ''))
except: pass
" | while IFS= read -r pipe_name; do
        run_sf_sql "Pausing pipe ${pipe_name}" \
            "ALTER PIPE ${fqn}.${pipe_name} SET PIPE_EXECUTION_PAUSED = TRUE"
    done

    # --- 6. Disable Notification Integrations ---
    log_info "Disabling notification integrations..."
    snow sql --connection "${SNOW_CONNECTION}" \
        --query "SHOW NOTIFICATION INTEGRATIONS" --format json 2>/dev/null | \
        python3 -c "
import sys, json
try:
    rows = json.load(sys.stdin)
    for r in rows:
        if r.get('enabled', '').lower() == 'true':
            print(r.get('name', ''))
except: pass
" | while IFS= read -r ni_name; do
        run_sf_sql "Disabling notification integration ${ni_name}" \
            "ALTER NOTIFICATION INTEGRATION ${ni_name} SET ENABLED = FALSE"
    done

    # --- 7. Suspend Dynamic Tables ---
    log_info "Suspending dynamic tables in ${fqn}..."
    snow sql --connection "${SNOW_CONNECTION}" \
        --query "SHOW DYNAMIC TABLES IN ${fqn}" --format json 2>/dev/null | \
        python3 -c "
import sys, json
try:
    rows = json.load(sys.stdin)
    for r in rows:
        if r.get('scheduling_state', '').lower() == 'running':
            print(r.get('name', ''))
except: pass
" | while IFS= read -r dt_name; do
        run_sf_sql "Suspending dynamic table ${dt_name}" \
            "ALTER DYNAMIC TABLE ${fqn}.${dt_name} SUSPEND"
    done

    # --- 8. Suspend Cortex Search Services ---
    log_info "Suspending Cortex Search services in ${fqn}..."
    snow sql --connection "${SNOW_CONNECTION}" \
        --query "SHOW CORTEX SEARCH SERVICES IN ${fqn}" --format json 2>/dev/null | \
        python3 -c "
import sys, json
try:
    rows = json.load(sys.stdin)
    for r in rows:
        print(r.get('name', ''))
except: pass
" | while IFS= read -r cs_name; do
        run_sf_sql "Suspending Cortex Search ${cs_name}" \
            "ALTER CORTEX SEARCH SERVICE ${fqn}.${cs_name} SUSPEND"
    done

    # --- 9. Suspend Streams (note: streams auto-stop when consumers stop) ---
    log_info "Checking streams in ${fqn}..."
    snow sql --connection "${SNOW_CONNECTION}" \
        --query "SHOW STREAMS IN ${fqn}" --format json 2>/dev/null | \
        python3 -c "
import sys, json
try:
    rows = json.load(sys.stdin)
    count = len(rows)
    if count > 0:
        print(f'  {count} stream(s) found — streams auto-pause when consuming tasks are suspended')
except: pass
"

    # --- Summary ---
    echo ""
    if [[ ${errors} -eq 0 ]]; then
        log_info "All Snowflake objects stopped/suspended successfully."
    else
        log_warn "${errors} operation(s) had warnings — review output above."
    fi
    log_info "To restart, use: ./manage.sh start-snowflake"
}

# ============================================================================
# start — Start services
# ============================================================================
cmd_start() {
    log_header "Starting Services"

    ensure_dirs

    local service="${1:-all}"

    start_mqtt() {
        if [[ -f "${PID_DIR}/mqtt_reader.pid" ]] && kill -0 "$(cat "${PID_DIR}/mqtt_reader.pid")" 2>/dev/null; then
            log_warn "MQTT Reader already running."
            return 0
        fi

        if [[ ! -f "${SCRIPTS_DIR}/mqtt_reader.py" ]]; then
            log_error "scripts/mqtt_reader.py not found."
            return 1
        fi

        log_info "Starting MQTT Reader..."
        nohup python "${SCRIPTS_DIR}/mqtt_reader.py" \
            >> "${LOGS_DIR}/mqtt_reader.log" 2>&1 &
        echo $! > "${PID_DIR}/mqtt_reader.pid"
        log_info "  ✓ MQTT Reader started (PID: $(cat "${PID_DIR}/mqtt_reader.pid"))"
    }

    start_react() {
        if [[ -f "${PID_DIR}/react_app.pid" ]] && kill -0 "$(cat "${PID_DIR}/react_app.pid")" 2>/dev/null; then
            log_warn "React app already running."
            return 0
        fi

        if [[ ! -f "${APP_DIR}/package.json" ]]; then
            log_error "app/package.json not found."
            return 1
        fi

        log_info "Starting React app on port ${REACT_PORT}..."
        cd "${APP_DIR}"
        nohup npx vite --port "${REACT_PORT}" --host >> "${LOGS_DIR}/react_app.log" 2>&1 &
        echo $! > "${PID_DIR}/react_app.pid"
        cd "${PROJECT_DIR}"
        log_info "  ✓ React app started (PID: $(cat "${PID_DIR}/react_app.pid"))"
        log_info "  App: http://localhost:${REACT_PORT}"
    }

    start_api() {
        if [[ -f "${PID_DIR}/api_server.pid" ]] && kill -0 "$(cat "${PID_DIR}/api_server.pid")" 2>/dev/null; then
            log_warn "API server already running."
            return 0
        fi

        log_info "Starting API server on port ${API_PORT}..."
        nohup python "${SCRIPTS_DIR}/api_server.py" \
            >> "${LOGS_DIR}/api_server.log" 2>&1 &
        echo $! > "${PID_DIR}/api_server.pid"
        sleep 1
        if kill -0 "$(cat "${PID_DIR}/api_server.pid")" 2>/dev/null; then
            log_info "  ✓ API server started (PID: $(cat "${PID_DIR}/api_server.pid"))"
            log_info "  API: http://localhost:${API_PORT}/api/health"
        else
            log_error "  ✗ API server failed to start — check logs/api_server.log"
        fi
    }

    start_streamlit() {
        if [[ -f "${PID_DIR}/streamlit.pid" ]] && kill -0 "$(cat "${PID_DIR}/streamlit.pid")" 2>/dev/null; then
            log_warn "Streamlit already running."
            return 0
        fi

        if [[ ! -f "${DASHBOARD_DIR}/dashboard.py" ]]; then
            log_error "dashboard/dashboard.py not found."
            return 1
        fi

        log_info "Starting Streamlit dashboard..."
        nohup streamlit run "${DASHBOARD_DIR}/dashboard.py" \
            --server.port ${DASHBOARD_PORT} \
            --server.headless true \
            >> "${LOGS_DIR}/streamlit.log" 2>&1 &
        echo $! > "${PID_DIR}/streamlit.pid"
        log_info "  ✓ Streamlit started (PID: $(cat "${PID_DIR}/streamlit.pid"))"
        log_info "  Dashboard: http://localhost:${DASHBOARD_PORT}"
    }

    case "${service}" in
        mqtt|mqtt_reader)
            start_mqtt
            ;;
        react|app)
            start_api
            start_react
            ;;
        api)
            start_api
            ;;
        streamlit|dashboard)
            start_streamlit
            ;;
        all)
            start_mqtt
            start_api
            start_react
            start_streamlit
            ;;
        *)
            log_error "Unknown service: ${service}"
            echo "  Available: mqtt, react, api, streamlit, all"
            return 1
            ;;
    esac
}

# ============================================================================
# deploy — Full deployment (install + setup + start)
# ============================================================================
cmd_deploy() {
    log_header "Full Deployment"

    cmd_install
    cmd_install_sql
    cmd_start all

    echo ""
    log_info "Deployment complete. Run './manage.sh status' to verify."
}

# ============================================================================
# test — Run pytest + SQL validation
# ============================================================================
cmd_test() {
    log_header "Running Tests"

    local exit_code=0

    # Python unit tests
    if [[ -d "${TESTS_DIR}" ]]; then
        log_info "Running Python tests..."
        if python -m pytest "${TESTS_DIR}" -v --tb=short 2>&1; then
            log_info "  ✓ Python tests passed"
        else
            log_error "  ✗ Python tests failed"
            exit_code=1
        fi
    else
        log_warn "No tests directory found."
    fi

    # SQL validation
    if [[ -f "${TESTS_DIR}/test_sql.sql" ]]; then
        echo ""
        log_info "Running SQL validation..."
        if snow sql --connection "${SNOW_CONNECTION}" \
            --warehouse "${SNOW_WAREHOUSE}" \
            --database "${SNOW_DATABASE}" \
            --schema "${SNOW_SCHEMA}" \
            -f "${TESTS_DIR}/test_sql.sql" 2>"${LOGS_DIR}/test_sql.log"; then
            log_info "  ✓ SQL validation passed"
        else
            log_error "  ✗ SQL validation failed — see logs/test_sql.log"
            exit_code=1
        fi
    fi

    echo ""
    if [[ ${exit_code} -eq 0 ]]; then
        log_info "All tests passed."
    else
        log_error "Some tests failed."
    fi

    return ${exit_code}
}

# ============================================================================
# validate — Verify Snowflake objects exist and are configured
# ============================================================================
cmd_validate() {
    log_header "Validating Snowflake Objects"

    local exit_code=0

    validate_object() {
        local object_type="$1"
        local object_name="$2"
        local query="SELECT COUNT(*) AS cnt FROM INFORMATION_SCHEMA.${object_type}S WHERE TABLE_SCHEMA = '${SNOW_SCHEMA}' AND TABLE_NAME = '${object_name}'"

        if [[ "${object_type}" == "TABLE" ]] || [[ "${object_type}" == "VIEW" ]]; then
            query="SELECT COUNT(*) AS cnt FROM ${SNOW_DATABASE}.INFORMATION_SCHEMA.${object_type}S WHERE TABLE_SCHEMA = '${SNOW_SCHEMA}' AND TABLE_NAME = '${object_name}'"
        fi

        local result
        result=$(snow sql --connection "${SNOW_CONNECTION}" \
            --warehouse "${SNOW_WAREHOUSE}" \
            --database "${SNOW_DATABASE}" \
            -q "${query}" --format csv 2>/dev/null | tail -1 || echo "0")

        if [[ "${result}" == *"1"* ]]; then
            log_info "  ✓ ${object_type}: ${object_name}"
        else
            log_error "  ✗ ${object_type}: ${object_name} — NOT FOUND"
            exit_code=1
        fi
    }

    # Validate tables
    log_info "Checking tables..."
    validate_object "TABLE" "ENVIRO_READINGS"

    # Validate views
    echo ""
    log_info "Checking views..."
    validate_object "VIEW" "ENVIRO_LATEST_READINGS"
    validate_object "VIEW" "ENVIRO_HOURLY_AGGREGATES"
    validate_object "VIEW" "ENVIRO_AQI_STATUS"

    # Validate pipes
    echo ""
    log_info "Checking pipes..."
    local pipe_result
    pipe_result=$(snow sql --connection "${SNOW_CONNECTION}" \
        --warehouse "${SNOW_WAREHOUSE}" \
        --database "${SNOW_DATABASE}" \
        -q "SHOW PIPES LIKE 'ENVIRO%' IN ${SNOW_DATABASE}.${SNOW_SCHEMA}" --format csv 2>/dev/null | wc -l || echo "0")
    if [[ "${pipe_result}" -gt 1 ]]; then
        log_info "  ✓ PIPE: ENVIRO pipe(s) found"
    else
        log_warn "  - PIPE: No ENVIRO pipes found (may use SDK direct insert)"
    fi

    # Validate functions
    echo ""
    log_info "Checking functions..."
    local func_result
    func_result=$(snow sql --connection "${SNOW_CONNECTION}" \
        --warehouse "${SNOW_WAREHOUSE}" \
        --database "${SNOW_DATABASE}" \
        -q "SHOW USER FUNCTIONS IN ${SNOW_DATABASE}.${SNOW_SCHEMA}" --format csv 2>/dev/null | grep -ci "enviro\|aqi\|heat_index\|dew_point" || echo "0")
    if [[ "${func_result}" -gt 0 ]]; then
        log_info "  ✓ FUNCTIONS: ${func_result} enviro-related function(s) found"
    else
        log_warn "  - FUNCTIONS: No enviro functions found"
    fi

    # Validate tasks
    echo ""
    log_info "Checking tasks..."
    local task_result
    task_result=$(snow sql --connection "${SNOW_CONNECTION}" \
        --warehouse "${SNOW_WAREHOUSE}" \
        --database "${SNOW_DATABASE}" \
        -q "SHOW TASKS IN ${SNOW_DATABASE}.${SNOW_SCHEMA}" --format csv 2>/dev/null | grep -ci "enviro\|data_quality" || echo "0")
    if [[ "${task_result}" -gt 0 ]]; then
        log_info "  ✓ TASKS: ${task_result} enviro-related task(s) found"
    else
        log_warn "  - TASKS: No enviro tasks found"
    fi

    echo ""
    if [[ ${exit_code} -eq 0 ]]; then
        log_info "Validation passed — all required objects exist."
    else
        log_error "Validation failed — some objects are missing."
        log_info "Run './manage.sh install-sql' to create missing objects."
    fi

    return ${exit_code}
}

# ============================================================================
# build — Alias for install + test
# ============================================================================
cmd_build() {
    log_header "Build"
    cmd_install
    cmd_test
}

# ============================================================================
# run-dashboard — Run Streamlit dashboard locally (foreground)
# ============================================================================
cmd_run_dashboard() {
    log_header "Running Streamlit Dashboard"

    if [[ ! -f "${DASHBOARD_DIR}/dashboard.py" ]]; then
        log_error "dashboard/dashboard.py not found."
        return 1
    fi

    log_info "Starting Streamlit on http://localhost:${DASHBOARD_PORT} (Ctrl+C to stop)..."
    streamlit run "${DASHBOARD_DIR}/dashboard.py" --server.port ${DASHBOARD_PORT}
}

# ============================================================================
# help — Show usage
# ============================================================================
cmd_help() {
    cat <<EOF

${BLUE}EnviroUrban IoT Pipeline — Management Script${NC}

Usage: ./manage.sh <command> [options]

${GREEN}Commands:${NC}
  install        Install Python and Node.js dependencies
  setup          Generate keys, create config files, install SQL objects
  install-sql    Execute all SQL scripts (scripts/sql/*.sql) in order
  status         Show running services and Snowflake connectivity
  download       Pull latest changes from git remote
  list           Show all Snowflake objects in the project schema
  backup         Export recent data to local CSV backup
  stop [svc]     Stop local services (mqtt, react, streamlit, or all)
  stop-snowflake Stop ALL Snowflake objects (tasks, alerts, warehouses, search, pipes, etc.)
  start [svc]    Start services (mqtt, react, streamlit, or all)
  deploy         Full deployment (install + SQL + start all)
  test           Run Python tests + SQL validation
  validate       Verify all Snowflake objects exist and are configured
  build          Install dependencies and run tests
  run-dashboard  Run Streamlit dashboard in foreground
  help           Show this help message

${YELLOW}Services:${NC}
  mqtt / mqtt_reader   — MQTT to Snowpipe Streaming ingest
  react / app          — React web application
  streamlit / dashboard — Streamlit monitoring dashboard

${YELLOW}Examples:${NC}
  ./manage.sh deploy           # Full setup and start everything
  ./manage.sh start mqtt       # Start only MQTT reader
  ./manage.sh stop all         # Stop all services
  ./manage.sh test             # Run all tests
  ./manage.sh validate         # Check Snowflake objects

EOF
}

# ============================================================================
# Main dispatcher
# ============================================================================
main() {
    local command="${1:-help}"
    shift || true

    case "${command}" in
        install)        cmd_install "$@" ;;
        setup)          cmd_setup "$@" ;;
        install-sql)    cmd_install_sql "$@" ;;
        status)         cmd_status "$@" ;;
        download)       cmd_download "$@" ;;
        list)           cmd_list "$@" ;;
        backup)         cmd_backup "$@" ;;
        stop)           cmd_stop "$@" ;;
        stop-snowflake) cmd_stop_snowflake "$@" ;;
        start)          cmd_start "$@" ;;
        deploy)         cmd_deploy "$@" ;;
        test)           cmd_test "$@" ;;
        validate)       cmd_validate "$@" ;;
        build)          cmd_build "$@" ;;
        run-dashboard)  cmd_run_dashboard "$@" ;;
        help|--help|-h) cmd_help ;;
        *)
            log_error "Unknown command: ${command}"
            cmd_help
            return 1
            ;;
    esac
}

main "$@"
