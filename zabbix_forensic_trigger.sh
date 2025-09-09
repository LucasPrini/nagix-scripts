#!/bin/bash

# Zabbix Forensic Trigger Script
# Called by Zabbix alerts to activate detailed monitoring
# Usage: zabbix_forensic_trigger.sh <alert_type> <severity> <duration>

SCRIPT_DIR="/root/bin/nagix-scripts"
LOG_DIR="/var/log/nagix-logs"
FORENSIC_LOG="$LOG_DIR/forensic_$(date +%Y%m%d_%H%M%S).log"

# Alert parameters from Zabbix
ALERT_TYPE="$1"        # cpu, memory, disk, network
SEVERITY="$2"          # warning, average, high, disaster
DURATION="${3:-300}"   # Duration in seconds (default: 5 minutes)

# Color codes
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
NC='\033[0m'

log_message() {
    local level="$1"
    local message="$2"
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    
    echo "[$timestamp] [$level] $message" >> "$FORENSIC_LOG"
    
    case "$level" in
        "ERROR") echo -e "${RED}[FORENSIC][$level] $message${NC}" ;;
        "WARN")  echo -e "${YELLOW}[FORENSIC][$level] $message${NC}" ;;
        *)       echo -e "${GREEN}[FORENSIC][$level] $message${NC}" ;;
    esac
}

# Create forensic log directory
mkdir -p "$LOG_DIR" 2>/dev/null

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
            timeout "$DURATION" "$script_path" -i "$interval" -t "$threshold" -l "$LOG_DIR" &
            ;;
        "ram")
            timeout "$DURATION" "$script_path" -i "$interval" -t "$threshold" -l "$LOG_DIR" &
            ;;
        "disk")
            timeout "$DURATION" "$script_path" -i "$interval" -d "$threshold" -o "$threshold" -l "$LOG_DIR" &
            ;;
        "network")
            local bandwidth_threshold=$((threshold * 2))  # Higher threshold for network
            timeout "$DURATION" "$script_path" -i "$interval" -b "$bandwidth_threshold" -c 500 -l "$LOG_DIR" &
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

# Wait for forensic analysis to complete
log_message "INFO" "Waiting for forensic analysis to complete..."
sleep "$DURATION"

# Cleanup PIDs and summarize results
for pidfile in /tmp/forensic_*_$$.pid; do
    if [ -f "$pidfile" ]; then
        local pid=$(cat "$pidfile")
        if kill -0 "$pid" 2>/dev/null; then
            kill -TERM "$pid" 2>/dev/null
            log_message "INFO" "Forensic monitor stopped (PID: $pid)"
        fi
        rm -f "$pidfile"
    fi
done

# Generate summary report
log_message "INFO" "Forensic analysis completed"
log_message "INFO" "Log files location: $LOG_DIR"
log_message "INFO" "Forensic trigger log: $FORENSIC_LOG"

# Optional: Send results back to Zabbix or alert system
if command -v zabbix_sender >/dev/null 2>&1; then
    # Send completion status back to Zabbix
    echo "1" | zabbix_sender -z localhost -s "$(hostname)" -k "forensic.analysis.completed" -i - 2>/dev/null
fi

echo "Forensic analysis completed. Check logs in: $LOG_DIR"