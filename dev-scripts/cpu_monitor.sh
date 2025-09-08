#!/bin/bash

# CPU Monitor Script - Production Safe
# Compatible with RHEL/CentOS 6-9, Ubuntu, Rocky Linux, Oracle Linux
# Monitors CPU usage and logs top consuming processes

# Configuration Variables
SCRIPT_NAME="cpu_monitor"                    # Script identifier for logging
LOG_DIR="/var/log"                          # Log directory (fallback to /tmp if not writable)
LOG_FILE=""                                 # Will be set based on permissions
INTERVAL=30                                 # Monitoring interval in seconds
CPU_THRESHOLD=80                            # CPU threshold to trigger detailed logging
MAX_PROCESSES=10                            # Number of top processes to log
MAX_LOG_SIZE=10485760                       # Max log size in bytes (10MB)
FORENSIC_MODE=false                         # Forensic mode for detailed incident analysis
FORENSIC_DURATION=300                       # Duration for forensic mode in seconds (5 minutes)

# Color codes for terminal output (safe fallback if not supported)
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
NC='\033[0m' # No Color

# Function: Setup logging with fallback options
setup_logging() {
    # Try to write to /var/log first, fallback to /tmp, then current directory
    if [ -w "$LOG_DIR" ]; then
        LOG_FILE="$LOG_DIR/${SCRIPT_NAME}.log"
    elif [ -w "/tmp" ]; then
        LOG_FILE="/tmp/${SCRIPT_NAME}.log"
        echo "Warning: Using /tmp for logging - /var/log not writable"
    else
        LOG_FILE="./${SCRIPT_NAME}.log"
        echo "Warning: Using current directory for logging"
    fi
    
    # Create log file if it doesn't exist
    touch "$LOG_FILE" 2>/dev/null || {
        echo "Error: Cannot create log file. Check permissions."
        exit 1
    }
}

# Function: Log rotation to prevent disk space issues
rotate_log() {
    if [ -f "$LOG_FILE" ] && [ $(stat -c%s "$LOG_FILE" 2>/dev/null || echo 0) -gt $MAX_LOG_SIZE ]; then
        # Keep last 1000 lines and rotate
        tail -1000 "$LOG_FILE" > "${LOG_FILE}.tmp" 2>/dev/null && mv "${LOG_FILE}.tmp" "$LOG_FILE"
        log_message "INFO" "Log rotated due to size limit"
    fi
}

# Function: Safe logging with timestamp
log_message() {
    local level="$1"                        # Log level (INFO, WARN, ERROR)
    local message="$2"                      # Message to log
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    
    # Log to file
    echo "[$timestamp] [$level] $message" >> "$LOG_FILE" 2>/dev/null
    
    # Also output to console with colors
    case "$level" in
        "ERROR") echo -e "${RED}[$timestamp] [$level] $message${NC}" ;;
        "WARN")  echo -e "${YELLOW}[$timestamp] [$level] $message${NC}" ;;
        *)       echo -e "${GREEN}[$timestamp] [$level] $message${NC}" ;;
    esac
}

# Function: Get CPU usage - compatible with older systems
get_cpu_usage() {
    local cpu_usage=""
    
    # Method 1: Try modern approach first (works on most systems)
    if command -v top >/dev/null 2>&1; then
        # Use top with batch mode - works across all distributions
        cpu_usage=$(top -bn1 | grep "Cpu(s)" | awk '{print $2}' | sed 's/%us,//' 2>/dev/null | head -1)
    fi
    
    # Method 2: Fallback using /proc/stat (universal method)
    if [ -z "$cpu_usage" ] || [ "$cpu_usage" = "" ]; then
        # Calculate CPU usage from /proc/stat
        cpu_usage=$(awk '/cpu /{u=$2+$4; t=$2+$3+$4+$5+$6+$7+$8; print u*100/t;}' /proc/stat 2>/dev/null)
    fi
    
    echo "$cpu_usage"
}

# Function: Get top CPU consuming processes - universal method
get_top_processes() {
    local num_processes="$1"                # Number of processes to return
    
    # Use ps command which is available on all Unix-like systems
    # Sort by CPU usage, exclude header, get top N processes
    ps -eo pid,ppid,cmd,pcpu,pmem --sort=-pcpu --no-headers | head -n "$num_processes" 2>/dev/null || \
    ps -eo pid,ppid,cmd,pcpu,pmem | grep -v "PID" | sort -k4 -nr | head -n "$num_processes" 2>/dev/null
}

# Function: Get system information for context
get_system_info() {
    local hostname=$(hostname 2>/dev/null || echo "unknown")
    local uptime=$(uptime 2>/dev/null | awk -F'up ' '{print $2}' | awk -F',' '{print $1}' || echo "unknown")
    local load_avg=$(uptime 2>/dev/null | awk -F'load average:' '{print $2}' || echo "unknown")
    local memory_info=""
    
    # Get memory info - try free command first
    if command -v free >/dev/null 2>&1; then
        memory_info=$(free -h 2>/dev/null | grep "Mem:" | awk '{print "Used: "$3"/"$2}' 2>/dev/null)
    fi
    
    echo "Hostname: $hostname | Uptime: $uptime | Load Average:$load_avg | Memory: ${memory_info:-"N/A"}"
}

# Function: Graceful shutdown handler
cleanup() {
    log_message "INFO" "CPU monitor stopped gracefully (PID: $$)"
    exit 0
}

# Function: Display usage information
usage() {
    cat << EOF
Usage: $0 [OPTIONS]
Production-safe CPU monitoring script

Options:
    -i INTERVAL     Monitoring interval in seconds (default: 30)
    -t THRESHOLD    CPU threshold for detailed logging (default: 80)
    -p PROCESSES    Number of top processes to log (default: 10)
    -l LOG_DIR      Log directory (default: /var/log)
    -f DURATION     Enable forensic mode for DURATION seconds (default: 300)
    -h              Show this help message

Modes:
    Normal Mode:    Continuous monitoring, logs only when threshold exceeded
    Forensic Mode:  Intensive monitoring for incident analysis, auto-terminates

Examples:
    $0                          # Run with defaults (continuous)
    $0 -i 60 -t 90             # Check every 60s, alert at 90% CPU
    $0 -f 600 -i 10 -t 50      # Forensic mode: 10min intensive monitoring

Signals:
    SIGTERM, SIGINT: Graceful shutdown
    SIGUSR1: Force log rotation

EOF
}

# Function: Main monitoring loop
monitor_cpu() {
    local start_time=$(date +%s)
    local mode_desc="continuous"
    
    if [ "$FORENSIC_MODE" = "true" ]; then
        mode_desc="forensic for ${FORENSIC_DURATION}s"
        log_message "INFO" "FORENSIC MODE ACTIVATED - Enhanced monitoring for incident analysis"
    fi
    
    log_message "INFO" "CPU monitoring started (PID: $$) - Mode: $mode_desc, Interval: ${INTERVAL}s, Threshold: ${CPU_THRESHOLD}%"
    log_message "INFO" "$(get_system_info)"
    
    while true; do
        # Check if forensic mode time limit reached
        if [ "$FORENSIC_MODE" = "true" ]; then
            local current_time=$(date +%s)
            local elapsed=$((current_time - start_time))
            if [ $elapsed -ge $FORENSIC_DURATION ]; then
                log_message "INFO" "Forensic mode duration completed (${elapsed}s), shutting down"
                break
            fi
        fi
        # Rotate log if needed
        rotate_log
        
        # Get current CPU usage
        local cpu_usage=$(get_cpu_usage)
        
        # Ensure we got a valid number
        if ! echo "$cpu_usage" | grep -E '^[0-9]+(\.[0-9]+)?$' >/dev/null 2>&1; then
            log_message "WARN" "Could not determine CPU usage reliably"
            sleep "$INTERVAL"
            continue
        fi
        
        # Convert to integer for comparison (remove decimal part)
        local cpu_int=$(echo "$cpu_usage" | cut -d'.' -f1)
        
        # Check if CPU usage exceeds threshold OR in forensic mode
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
            
            # Log top processes with proper formatting
            echo "$(get_top_processes $MAX_PROCESSES)" | while IFS= read -r line; do
                [ -n "$line" ] && log_message "INFO" "PROCESS: $line"
            done
            
            # Enhanced logging for forensic mode
            if [ "$FORENSIC_MODE" = "true" ]; then
                # Log additional system context
                log_message "INFO" "CONTEXT: Load average: $(uptime | awk -F'load average:' '{print $2}')"
                log_message "INFO" "CONTEXT: Memory usage: $(free -h | grep Mem | awk '{print $3"/"$2}')"
                log_message "INFO" "CONTEXT: Active connections: $(ss -tun 2>/dev/null | wc -l || echo 'N/A')"
            fi
            
            log_message "INFO" "--- End of $reason report ---"
        fi
        # Normal mode: no logging for normal CPU usage - only log when threshold exceeded or errors occur
        
        # Wait for next interval
        sleep "$INTERVAL"
    done
}

# Parse command line arguments
while getopts "i:t:p:l:f:h" opt; do
    case $opt in
        i) INTERVAL="$OPTARG" ;;
        t) CPU_THRESHOLD="$OPTARG" ;;
        p) MAX_PROCESSES="$OPTARG" ;;
        l) LOG_DIR="$OPTARG" ;;
        f) FORENSIC_MODE="true"; FORENSIC_DURATION="$OPTARG" ;;
        h) usage; exit 0 ;;
        *) echo "Invalid option. Use -h for help."; exit 1 ;;
    esac
done

# Validate numeric arguments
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

# Set up signal handlers for graceful shutdown
trap cleanup SIGTERM SIGINT
trap rotate_log SIGUSR1

# Initialize logging
setup_logging

# Verify required commands are available
for cmd in ps awk grep; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        log_message "ERROR" "Required command '$cmd' not found"
        exit 1
    fi
done

# Display startup information
echo "CPU Monitor Starting..."
echo "Log file: $LOG_FILE"
echo "Monitoring interval: ${INTERVAL} seconds"
echo "CPU threshold: ${CPU_THRESHOLD}%"
echo "Max processes to log: $MAX_PROCESSES"
echo ""
echo "Press Ctrl+C to stop monitoring"
echo ""

# Start monitoring
monitor_cpu