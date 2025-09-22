#!/bin/bash

# Enhanced CPU Monitor Script with JSON Output
# Based on original cpu_monitor.sh but adds real-time JSON logging
# Maintains full compatibility with original while adding Zabbix-friendly JSON output

# Configuration Variables
SCRIPT_NAME="cpu_monitor"
LOG_DIR="/etc/zabbix/logs"
JSON_LOG_DIR="/etc/zabbix/logs/json"
LOG_FILE=""
JSON_LOG_FILE=""
INTERVAL=30
CPU_THRESHOLD=80
MAX_PROCESSES=10
MAX_LOG_SIZE=10485760
FORENSIC_MODE=false
FORENSIC_DURATION=300

# JSON logging enabled by default
JSON_OUTPUT=true
REAL_TIME_JSON=true

# Color codes for terminal output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
NC='\033[0m'

# Function: Setup logging with JSON support
setup_logging() {
    # Setup regular txt logging
    if [ -w "$LOG_DIR" ]; then
        LOG_FILE="$LOG_DIR/${SCRIPT_NAME}.log"
    elif [ -w "/tmp" ]; then
        LOG_FILE="/tmp/${SCRIPT_NAME}.log"
        echo "Warning: Using /tmp for logging - /var/log not writable"
    else
        LOG_FILE="./${SCRIPT_NAME}.log"
        echo "Warning: Using current directory for logging"
    fi
    
    # Setup JSON logging
    if [ "$JSON_OUTPUT" = "true" ]; then
        mkdir -p "$JSON_LOG_DIR" 2>/dev/null
        if [ -w "$JSON_LOG_DIR" ]; then
            JSON_LOG_FILE="$JSON_LOG_DIR/${SCRIPT_NAME}.json"
        elif [ -w "/tmp" ]; then
            JSON_LOG_FILE="/tmp/${SCRIPT_NAME}.json"
        else
            JSON_LOG_FILE="./${SCRIPT_NAME}.json"
        fi
        
        # Initialize JSON log with empty array
        echo '{"nagix_log_data":{"metadata":{"monitor_type":"cpu","started_at":"'$(date -u +%Y-%m-%dT%H:%M:%SZ)'","hostname":"'$(hostname)'"},"entries":[]}}' > "$JSON_LOG_FILE"
    fi
    
    # Create log files
    touch "$LOG_FILE" 2>/dev/null || {
        echo "Error: Cannot create log file. Check permissions."
        exit 1
    }
}

# Function: Log rotation for both txt and JSON
rotate_log() {
    # Rotate txt log
    if [ -f "$LOG_FILE" ] && [ $(stat -c%s "$LOG_FILE" 2>/dev/null || echo 0) -gt $MAX_LOG_SIZE ]; then
        tail -1000 "$LOG_FILE" > "${LOG_FILE}.tmp" 2>/dev/null && mv "${LOG_FILE}.tmp" "$LOG_FILE"
        log_message "INFO" "TXT log rotated due to size limit"
    fi
    
    # Rotate JSON log (keep last 500 entries)
    if [ "$JSON_OUTPUT" = "true" ] && [ -f "$JSON_LOG_FILE" ]; then
        local json_entries=$(jq '.nagix_log_data.entries | length' "$JSON_LOG_FILE" 2>/dev/null || echo 0)
        if [ "$json_entries" -gt 1000 ]; then
            jq '.nagix_log_data.entries = (.nagix_log_data.entries | .[-500:])' "$JSON_LOG_FILE" > "${JSON_LOG_FILE}.tmp" && mv "${JSON_LOG_FILE}.tmp" "$JSON_LOG_FILE"
            log_message "INFO" "JSON log rotated - kept last 500 entries"
        fi
    fi
}

# Function: Enhanced logging with JSON support
log_message() {
    local level="$1"
    local message="$2"
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    local iso_timestamp=$(date -u +%Y-%m-%dT%H:%M:%SZ)
    
    # Log to txt file (original functionality)
    echo "[$timestamp] [$level] $message" >> "$LOG_FILE" 2>/dev/null
    
    # Also output to console with colors (original functionality)
    case "$level" in
        "ERROR") echo -e "${RED}[$timestamp] [$level] $message${NC}" ;;
        "WARN")  echo -e "${YELLOW}[$timestamp] [$level] $message${NC}" ;;
        *)       echo -e "${GREEN}[$timestamp] [$level] $message${NC}" ;;
    esac
    
    # Add to JSON log if enabled
    if [ "$JSON_OUTPUT" = "true" ] && [ "$REAL_TIME_JSON" = "true" ]; then
        log_json_entry "$level" "$message" "$iso_timestamp"
    fi
}

# Function: Add entry to JSON log
log_json_entry() {
    local level="$1"
    local message="$2"
    local iso_timestamp="$3"
    local alert_triggered="false"
    local metrics="{}"
    local processes="[]"
    local system_context="{}"
    
    # Parse metrics from message
    if echo "$message" | grep -q "HIGH CPU USAGE:"; then
        alert_triggered="true"
        local cpu_usage=$(echo "$message" | grep -oE '[0-9]+\.?[0-9]*%' | head -1 | tr -d '%')
        local threshold=$(echo "$message" | grep -oE 'Threshold: [0-9]+%' | grep -oE '[0-9]+')
        metrics=$(jq -n --arg cpu "$cpu_usage" --arg thresh "$threshold" '{
            "cpu_usage": ($cpu | tonumber),
            "threshold": ($thresh | tonumber)
        }')
    fi
    
    # Parse system context
    if echo "$message" | grep -q "Hostname:"; then
        local hostname=$(echo "$message" | grep -oE 'Hostname: [a-zA-Z0-9._-]+' | cut -d' ' -f2)
        local uptime=$(echo "$message" | grep -oE 'Uptime: [^|]+' | cut -d' ' -f2- | sed 's/|.*$//')
        local load_avg=$(echo "$message" | grep -oE 'Load Average:[^|]*' | cut -d':' -f2)
        system_context=$(jq -n --arg host "$hostname" --arg up "$uptime" --arg load "$load_avg" '{
            "hostname": $host,
            "uptime": ($up | ltrimstr(" ") | rtrimstr(" ")),
            "load_average": ($load | ltrimstr(" ") | rtrimstr(" "))
        }')
    fi
    
    # Create JSON entry
    local json_entry=$(jq -n \
        --arg ts "$iso_timestamp" \
        --arg lvl "$level" \
        --arg msg "$message" \
        --arg host "$(hostname)" \
        --argjson alert "$alert_triggered" \
        --argjson metrics "$metrics" \
        --argjson processes "$processes" \
        --argjson context "$system_context" \
        '{
            "timestamp": $ts,
            "level": $lvl,
            "message": $msg,
            "monitor_type": "cpu",
            "hostname": $host,
            "alert_triggered": $alert,
            "metrics": $metrics,
            "processes": $processes,
            "system_context": $context
        }')
    
    # Add entry to JSON file
    if [ -f "$JSON_LOG_FILE" ]; then
        local temp_file=$(mktemp)
        jq --argjson entry "$json_entry" '.nagix_log_data.entries += [$entry]' "$JSON_LOG_FILE" > "$temp_file" && mv "$temp_file" "$JSON_LOG_FILE"
    fi
}

# Function: Log process information to JSON
log_process_json() {
    local process_data="$1"
    
    if [ "$JSON_OUTPUT" = "true" ] && [ -n "$process_data" ]; then
        local processes_json="[]"
        
        echo "$process_data" | while IFS= read -r line; do
            [ -z "$line" ] && continue
            
            local pid=$(echo "$line" | awk '{print $1}')
            local ppid=$(echo "$line" | awk '{print $2}')
            local cpu=$(echo "$line" | awk '{print $(NF-1)}')
            local mem=$(echo "$line" | awk '{print $NF}')
            local cmd=$(echo "$line" | awk '{for(i=3;i<=NF-2;i++) printf "%s ", $i; print ""}' | sed 's/[[:space:]]*$//')
            
            local process_entry=$(jq -n \
                --arg pid "$pid" --arg ppid "$ppid" --arg cmd "$cmd" \
                --arg cpu "$cpu" --arg mem "$mem" \
                '{
                    "pid": ($pid | tonumber),
                    "ppid": ($ppid | tonumber),
                    "command": $cmd,
                    "cpu_percent": ($cpu | tonumber),
                    "memory_percent": ($mem | tonumber)
                }')
            
            processes_json=$(echo "$processes_json" | jq --argjson proc "$process_entry" '. += [$proc]')
        done
        
        # Update the last entry in JSON with process information
        if [ -f "$JSON_LOG_FILE" ]; then
            local temp_file=$(mktemp)
            jq --argjson procs "$processes_json" '
                .nagix_log_data.entries[-1].processes = $procs
            ' "$JSON_LOG_FILE" > "$temp_file" && mv "$temp_file" "$JSON_LOG_FILE"
        fi
    fi
}

# Function: Create Zabbix item data
create_zabbix_items() {
    if [ "$JSON_OUTPUT" != "true" ]; then
        return
    fi
    
    local zabbix_items_file="$JSON_LOG_DIR/zabbix_items_cpu.json"
    
    # Get latest metrics from JSON log
    local latest_entry=$(jq '.nagix_log_data.entries[-1] // {}' "$JSON_LOG_FILE" 2>/dev/null)
    
    if [ "$latest_entry" != "{}" ]; then
        local cpu_usage=$(echo "$latest_entry" | jq -r '.metrics.cpu_usage // 0')
        local alert_status=$(echo "$latest_entry" | jq -r '.alert_triggered // false')
        local process_count=$(echo "$latest_entry" | jq '.processes | length')
        local timestamp=$(echo "$latest_entry" | jq -r '.timestamp // ""')
        
        # Create Zabbix-compatible items
        local zabbix_data=$(jq -n \
            --arg host "$(hostname)" \
            --arg ts "$timestamp" \
            --arg cpu "$cpu_usage" \
            --arg alert "$alert_status" \
            --arg proc_count "$process_count" \
            '{
                "host": $host,
                "timestamp": $ts,
                "items": [
                    {
                        "key": "nagix.cpu.usage",
                        "value": ($cpu | tonumber),
                        "units": "%"
                    },
                    {
                        "key": "nagix.cpu.alert",
                        "value": (if $alert == "true" then 1 else 0 end)
                    },
                    {
                        "key": "nagix.cpu.process_count",
                        "value": ($proc_count | tonumber)
                    },
                    {
                        "key": "nagix.cpu.status",
                        "value": (if ($cpu | tonumber) > 80 then 2 elif ($cpu | tonumber) > 70 then 1 else 0 end)
                    }
                ]
            }')
        
        echo "$zabbix_data" > "$zabbix_items_file"
    fi
}

# All original functions remain the same, just adding JSON calls where needed
get_cpu_usage() {
    local cpu_usage=""
    
    if command -v top >/dev/null 2>&1; then
        cpu_usage=$(top -bn1 | grep "Cpu(s)" | awk '{print $2}' | sed 's/%us,//' 2>/dev/null | head -1)
    fi
    
    if [ -z "$cpu_usage" ] || [ "$cpu_usage" = "" ]; then
        cpu_usage=$(awk '/cpu /{u=$2+$4; t=$2+$3+$4+$5+$6+$7+$8; print u*100/t;}' /proc/stat 2>/dev/null)
    fi
    
    echo "$cpu_usage"
}

get_top_processes() {
    local num_processes="$1"
    
    ps -eo pid,ppid,cmd,pcpu,pmem --sort=-pcpu --no-headers | head -n "$num_processes" 2>/dev/null || \
    ps -eo pid,ppid,cmd,pcpu,pmem | grep -v "PID" | sort -k4 -nr | head -n "$num_processes" 2>/dev/null
}

get_system_info() {
    local hostname=$(hostname 2>/dev/null || echo "unknown")
    local uptime=$(uptime 2>/dev/null | awk -F'up ' '{print $2}' | awk -F',' '{print $1}' || echo "unknown")
    local load_avg=$(uptime 2>/dev/null | awk -F'load average:' '{print $2}' || echo "unknown")
    local memory_info=""
    
    if command -v free >/dev/null 2>&1; then
        memory_info=$(free -h 2>/dev/null | grep "Mem:" | awk '{print "Used: "$3"/"$2}' 2>/dev/null)
    fi
    
    echo "Hostname: $hostname | Uptime: $uptime | Load Average:$load_avg | Memory: ${memory_info:-"N/A"}"
}

cleanup() {
    log_message "INFO" "CPU monitor stopped gracefully (PID: $$)"
    
    # Update JSON metadata on shutdown
    if [ "$JSON_OUTPUT" = "true" ] && [ -f "$JSON_LOG_FILE" ]; then
        local temp_file=$(mktemp)
        jq --arg stopped "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '
            .nagix_log_data.metadata.stopped_at = $stopped
        ' "$JSON_LOG_FILE" > "$temp_file" && mv "$temp_file" "$JSON_LOG_FILE"
    fi
    
    exit 0
}

usage() {
    cat << EOF
Usage: $0 [OPTIONS]
Enhanced CPU monitoring script with JSON output for Zabbix

Options:
    -i INTERVAL     Monitoring interval in seconds (default: 30)
    -t THRESHOLD    CPU threshold for detailed logging (default: 80)
    -p PROCESSES    Number of top processes to log (default: 10)
    -l LOG_DIR      Log directory (default: /var/log)
    -j JSON_DIR     JSON log directory (default: /var/log/json)
    -f DURATION     Enable forensic mode for DURATION seconds (default: 300)
    --no-json       Disable JSON output (TXT only)
    --json-only     Enable JSON output but disable real-time updates
    -h              Show this help message

New Features:
    - Dual logging: TXT + JSON simultaneously
    - Real-time JSON entries for Zabbix consumption
    - Zabbix discovery rule compatibility
    - Structured metrics and process data
    - Enhanced system context information

JSON Output Files:
    - Main log: ${JSON_LOG_DIR}/cpu_monitor.json
    - Zabbix items: ${JSON_LOG_DIR}/zabbix_items_cpu.json
    - Discovery: ${JSON_LOG_DIR}/zabbix_discovery.json

Examples:
    $0                          # Run with defaults (TXT + JSON)
    $0 --no-json               # TXT logging only (original behavior)
    $0 -j /custom/json/path    # Custom JSON directory
    $0 -f 600 -i 10 -t 50      # Forensic mode with JSON logging

EOF
}

# Enhanced monitoring loop with JSON support
monitor_cpu() {
    local start_time=$(date +%s)
    local mode_desc="continuous"
    
    if [ "$FORENSIC_MODE" = "true" ]; then
        mode_desc="forensic for ${FORENSIC_DURATION}s"
        log_message "INFO" "FORENSIC MODE ACTIVATED - Enhanced monitoring for incident analysis"
    fi
    
    log_message "INFO" "CPU monitoring started (PID: $$) - Mode: $mode_desc, Interval: ${INTERVAL}s, Threshold: ${CPU_THRESHOLD}%, JSON: $JSON_OUTPUT"
    log_message "INFO" "$(get_system_info)"
    
    while true; do
        if [ "$FORENSIC_MODE" = "true" ]; then
            local current_time=$(date +%s)
            local elapsed=$((current_time - start_time))
            if [ $elapsed -ge $FORENSIC_DURATION ]; then
                log_message "INFO" "Forensic mode duration completed (${elapsed}s), shutting down"
                break
            fi
        fi
        
        rotate_log
        
        local cpu_usage=$(get_cpu_usage)
        
        if ! echo "$cpu_usage" | grep -E '^[0-9]+(\.[0-9]+)?$' >/dev/null 2>&1; then
            log_message "WARN" "Could not determine CPU usage reliably"
            sleep "$INTERVAL"
            continue
        fi
        
        local cpu_int=$(echo "$cpu_usage" | cut -d'.' -f1)
        
        if [ "$cpu_int" -ge "$CPU_THRESHOLD" ] || [ "$FORENSIC_MODE" = "true" ]; then
            local log_level="WARN"
            local reason="HIGH CPU USAGE"
            
            if [ "$FORENSIC_MODE" = "true" ]; then
                log_level="INFO"
                reason="FORENSIC ANALYSIS"
            fi
            
            log_message "$log_level" "$reason: ${cpu_usage}% (Threshold: ${CPU_THRESHOLD}%)"
            log_message "INFO" "$(get_system_info)"
            log_message "INFO" "Top $MAX_PROCESSES CPU consuming processes:"
            
            # Get process data and log both to TXT and JSON
            local process_data=$(get_top_processes $MAX_PROCESSES)
            echo "$process_data" | while IFS= read -r line; do
                [ -n "$line" ] && log_message "INFO" "PROCESS: $line"
            done
            
            # Add process data to JSON
            log_process_json "$process_data"
            
            if [ "$FORENSIC_MODE" = "true" ]; then
                log_message "INFO" "CONTEXT: Load average: $(uptime | awk -F'load average:' '{print $2}')"
                log_message "INFO" "CONTEXT: Memory usage: $(free -h | grep Mem | awk '{print $3"/"$2}')"
                log_message "INFO" "CONTEXT: Active connections: $(ss -tun 2>/dev/null | wc -l || echo 'N/A')"
            fi
            
            log_message "INFO" "--- End of $reason report ---"
            
            # Create Zabbix items
            create_zabbix_items
        fi
        
        sleep "$INTERVAL"
    done
}

# Parse enhanced command line arguments
while [[ $# -gt 0 ]]; do
    case $1 in
        -i) INTERVAL="$2"; shift 2 ;;
        -t) CPU_THRESHOLD="$2"; shift 2 ;;
        -p) MAX_PROCESSES="$2"; shift 2 ;;
        -l) LOG_DIR="$2"; shift 2 ;;
        -j) JSON_LOG_DIR="$2"; shift 2 ;;
        -f) FORENSIC_MODE="true"; FORENSIC_DURATION="$2"; shift 2 ;;
        --no-json) JSON_OUTPUT=false; shift ;;
        --json-only) JSON_OUTPUT=true; REAL_TIME_JSON=false; shift ;;
        -h) usage; exit 0 ;;
        *) echo "Invalid option: $1. Use -h for help."; exit 1 ;;
    esac
done

# Validation (same as original)
if ! echo "$INTERVAL" | grep -E '^[0-9]+$' >/dev/null; then
    echo "Error: Interval must be a positive integer"
    exit 1
fi

if ! echo "$CPU_THRESHOLD" | grep -E '^[0-9]+$' >/dev/null || [ "$CPU_THRESHOLD" -gt 100 ]; then
    echo "Error: CPU threshold must be between 0-100"
    exit 1
fi

if [ "$FORENSIC_MODE" = "true" ]; then
    if ! echo "$FORENSIC_DURATION" | grep -E '^[0-9]+$' >/dev/null || [ "$FORENSIC_DURATION" -lt 30 ]; then
        echo "Error: Forensic duration must be at least 30 seconds"
        exit 1
    fi
fi

# Check for jq if JSON output is enabled
if [ "$JSON_OUTPUT" = "true" ] && ! command -v jq >/dev/null 2>&1; then
    echo "Warning: jq not found. JSON output disabled. Install jq for JSON functionality."
    JSON_OUTPUT=false
fi

# Set up signal handlers
trap cleanup SIGTERM SIGINT
trap rotate_log SIGUSR1

# Initialize logging
setup_logging

# Verify required commands
for cmd in ps awk grep; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        log_message "ERROR" "Required command '$cmd' not found"
        exit 1
    fi
done

# Display startup information
echo "Enhanced CPU Monitor Starting..."
echo "TXT Log file: $LOG_FILE"
if [ "$JSON_OUTPUT" = "true" ]; then
    echo "JSON Log file: $JSON_LOG_FILE"
fi
echo "Monitoring interval: ${INTERVAL} seconds"
echo "CPU threshold: ${CPU_THRESHOLD}%"
echo "Max processes to log: $MAX_PROCESSES"
echo "JSON Output: $JSON_OUTPUT"
echo ""
echo "Press Ctrl+C to stop monitoring"
echo ""

# Start monitoring
monitor_cpu