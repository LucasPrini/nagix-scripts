#!/bin/bash

# Zabbix Forensic Trigger Script
# Called by Zabbix alerts to activate detailed monitoring
# Usage: zabbix_forensic_trigger.sh <alert_type> <severity> <duration> [silent_mode]
# silent_mode: true (default) = no console output, false = console output enabled

SCRIPT_DIR="/etc/zabbix/scripts"
LOG_DIR="/etc/zabbix/logs"
FORENSIC_LOG="$LOG_DIR/forensic_$(date +%Y%m%d_%H%M%S).log"

# Alert parameters from Zabbix
ALERT_TYPE="$1"        # cpu, memory, disk, network
SEVERITY="$2"          # warning, average, high, disaster
DURATION="${3:-300}"   # Duration in seconds (default: 5 minutes)
SILENT_MODE="${4:-true}"   # Silent mode for Zabbix (default: true)

# Color codes
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
NC='\033[0m'

log_message() {
    local level="$1"
    local message="$2"
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    
    # Always log to file
    echo "[$timestamp] [$level] $message" >> "$FORENSIC_LOG"
    
    # Only output to console if not in silent mode
    if [ "$SILENT_MODE" != "true" ]; then
        case "$level" in
            "ERROR") echo -e "${RED}[FORENSIC][$level] $message${NC}" ;;
            "WARN")  echo -e "${YELLOW}[FORENSIC][$level] $message${NC}" ;;
            *)       echo -e "${GREEN}[FORENSIC][$level] $message${NC}" ;;
        esac
    fi
}

# Create forensic log directory (silent)
mkdir -p "$LOG_DIR" >/dev/null 2>&1

log_message "INFO" "Forensic analysis triggered by Zabbix"
log_message "INFO" "Alert Type: $ALERT_TYPE, Severity: $SEVERITY, Duration: ${DURATION}s"
log_message "INFO" "Hostname: $(hostname), Time: $(date)"

# Function to run specific monitoring script in forensic mode
run_forensic_monitor() {
    local monitor_type="$1"
    local script_name="${monitor_type}_monitor.sh"
    local script_path="$SCRIPT_DIR/$script_name"
    
    if [ ! -f "$script_path" ]; then
        log_message "ERROR" "Monitor script not found: $script_path"
        return 1
    fi
    
    log_message "INFO" "Starting forensic $monitor_type monitoring for ${DURATION} seconds"
    
    # Set aggressive thresholds based on severity
    case "$SEVERITY" in
        "disaster")
            local threshold=50
            local interval=5
            ;;
        "high")
            local threshold=60
            local interval=10
            ;;
        "average")
            local threshold=70
            local interval=15
            ;;
        *)
            local threshold=80
            local interval=30
            ;;
    esac
    
    # Run monitor in background with timeout
    case "$monitor_type" in
        "cpu")
            timeout "$DURATION" "$script_path" -i "$interval" -t "$threshold" -l "$LOG_DIR" >/dev/null 2>&1 &
            ;;
        "ram")
            timeout "$DURATION" "$script_path" -i "$interval" -t "$threshold" -l "$LOG_DIR" >/dev/null 2>&1 &
            ;;
        "disk")
            timeout "$DURATION" "$script_path" -i "$interval" -d "$threshold" -o "$threshold" -l "$LOG_DIR" >/dev/null 2>&1 &
            ;;
        "network")
            local bandwidth_threshold=$((threshold * 2))  # Higher threshold for network
            timeout "$DURATION" "$script_path" -i "$interval" -b "$bandwidth_threshold" -c 500 -l "$LOG_DIR" >/dev/null 2>&1 &
            ;;
    esac
    
    local monitor_pid=$!
    echo "$monitor_pid" > "/tmp/forensic_${monitor_type}_$$.pid"
    log_message "INFO" "Forensic $monitor_type monitor started (PID: $monitor_pid)"
}

# Function to run all monitors for general system issues
run_full_forensic() {
    log_message "INFO" "Running full system forensic analysis"
    
    for monitor in cpu ram disk network; do
        run_forensic_monitor "$monitor"
        sleep 2  # Stagger starts
    done
}

# Main execution logic
case "$ALERT_TYPE" in
    "cpu"|"memory"|"ram"|"disk"|"network")
        run_forensic_monitor "$ALERT_TYPE"
        ;;
    "system"|"general"|"")
        run_full_forensic
        ;;
    *)
        log_message "WARN" "Unknown alert type: $ALERT_TYPE, running full forensic"
        run_full_forensic
        ;;
esac

# Return immediately to Zabbix - monitoring will continue in background
log_message "INFO" "Forensic analysis started in background, will run for ${DURATION} seconds"
log_message "INFO" "Log files location: $LOG_DIR"
log_message "INFO" "Forensic trigger log: $FORENSIC_LOG"

# Optional: Send trigger confirmation back to Zabbix  
if command -v zabbix_sender >/dev/null 2>&1; then
    # Send trigger confirmation back to Zabbix
    echo "1" | zabbix_sender -z localhost -s "$(hostname)" -k "forensic.analysis.triggered" -i - 2>/dev/null
fi

# Create cleanup script that will run after analysis completes
cat > "/tmp/forensic_cleanup_$$.sh" << 'EOF'
#!/bin/bash
DURATION="$1"
FORENSIC_LOG="$2"
LOG_DIR="$3"
SCRIPT_PID="$4"

# Wait for analysis duration
sleep "$DURATION"

# Function to log cleanup messages
cleanup_log() {
    local level="$1"
    local message="$2" 
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    echo "[$timestamp] [$level] $message" >> "$FORENSIC_LOG"
}

# Cleanup PIDs
for pidfile in /tmp/forensic_*_${SCRIPT_PID}.pid; do
    if [ -f "$pidfile" ]; then
        local pid=$(cat "$pidfile")
        if kill -0 "$pid" 2>/dev/null; then
            kill -TERM "$pid" 2>/dev/null
            cleanup_log "INFO" "Forensic monitor stopped (PID: $pid)"
        fi
        rm -f "$pidfile"
    fi
done

# Generate summary report
cleanup_log "INFO" "Forensic analysis completed"

# Send completion status back to Zabbix
if command -v zabbix_sender >/dev/null 2>&1; then
    echo "1" | zabbix_sender -z localhost -s "$(hostname)" -k "forensic.analysis.completed" -i - 2>/dev/null
fi

# Remove cleanup script
rm -f "$0"
EOF

# Start cleanup script in background
chmod +x "/tmp/forensic_cleanup_$$.sh"
nohup "/tmp/forensic_cleanup_$$.sh" "$DURATION" "$FORENSIC_LOG" "$LOG_DIR" "$$" >/dev/null 2>&1 &

echo "FORENSIC_TRIGGERED: Analysis initiated for ${ALERT_TYPE:-system}, duration: ${DURATION}s, check logs: $LOG_DIR"