#!/bin/bash

# CPU Monitor Script - Production Safe
# Compatible with RHEL/CentOS 6-9, Ubuntu, Rocky Linux, Oracle Linux
# Monitors CPU usage and logs top consuming processes

# Configuration Variables
SCRIPT_NAME="cpu_monitor"                    # Script identifier for logging
LOG_DIR="/var/log/nagix-logs"               # Main log directory
ZABBIX_LOG_DIR="/var/log/zabbix"            # Zabbix log directory
LOG_FILE=""                                 # Will be set based on permissions
ZABBIX_LOG_FILE=""                          # Zabbix-specific log file (will be set based on permissions)
INTERVAL=30                                 # Monitoring interval in seconds
CPU_THRESHOLD=85                            # CPU threshold to trigger detailed logging
MAX_PROCESSES=10                            # Number of top processes to log
MAX_LOG_SIZE=10485760                       # Max log size in bytes (10MB)
FORENSIC_MODE=false                         # Forensic mode for detailed incident analysis
FORENSIC_DURATION=300                       # Duration for forensic mode in seconds (5 minutes)

# Zabbix logging variables
PEAK_CPU_USAGE=0                            # Track peak CPU usage
PEAK_CPU_DATA=""                            # Store complete peak CPU interval data
LATEST_CPU_DATA=""                          # Store latest CPU interval data

# Color codes for terminal output (safe fallback if not supported)
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
NC='\033[0m' # No Color

# Function: Setup logging with fallback options
setup_logging() {
    # Create directories if they don't exist
    mkdir -p "$LOG_DIR" "$ZABBIX_LOG_DIR" 2>/dev/null
    
    # Try to write to designated directories first, fallback to /tmp, then current directory
    if [ -w "$LOG_DIR" ] && [ -w "$ZABBIX_LOG_DIR" ]; then
        LOG_FILE="$LOG_DIR/${SCRIPT_NAME}.log"
        ZABBIX_LOG_FILE="$ZABBIX_LOG_DIR/zabbix_cpu.log"
    elif [ -w "/tmp" ]; then
        LOG_FILE="/tmp/${SCRIPT_NAME}.log"
        ZABBIX_LOG_FILE="/tmp/zabbix_cpu.log"
        echo "Warning: Using /tmp for logging - designated directories not writable"
    else
        LOG_FILE="./${SCRIPT_NAME}.log"
        ZABBIX_LOG_FILE="./zabbix_cpu.log"
        echo "Warning: Using current directory for logging"
    fi
    
    # Create log files if they don't exist
    touch "$LOG_FILE" 2>/dev/null || {
        echo "Error: Cannot create main log file. Check permissions."
        exit 1
    }
    touch "$ZABBIX_LOG_FILE" 2>/dev/null || {
        echo "Error: Cannot create Zabbix log file. Check permissions."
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

# Function: Format CPU data for Zabbix log (cleaner format)
format_cpu_data_for_zabbix() {
    local cpu_usage="$1"
    local timestamp="$2"
    local system_info="$3"
    local processes_data="$4"
    local event_type="$5"  # LATEST or PEAK
    
    local formatted_data=""
    formatted_data="=== CPU ALERT: ${cpu_usage}% at ${timestamp} (${event_type}) ===\n"
    formatted_data="${formatted_data}${system_info}\n\n"
    formatted_data="${formatted_data}TOP PROCESSES:\n"
    
    # Format process data for better readability - avoid subshell issue
    local process_lines=""
    while IFS= read -r line; do
        if echo "$line" | grep -q "PROCESS:"; then
            # Extract PID, PCPU, and CMD from the process line
            local process_line=$(echo "$line" | sed 's/.*PROCESS: *//')
            local pid=$(echo "$process_line" | awk '{print $1}')
            local pcpu=$(echo "$process_line" | awk '{print $4}')
            local cmd=$(echo "$process_line" | awk '{for(i=3;i<=NF;i++) printf "%s ", $i; print ""}' | sed 's/ *$//')
            process_lines="${process_lines}PID: ${pid} | CPU: ${pcpu}% | CMD: ${cmd}\n"
        fi
    done <<< "$processes_data"
    
    formatted_data="${formatted_data}${process_lines}"
    echo -e "$formatted_data"
}

# Function: Update Zabbix log with latest and peak data
update_zabbix_log() {
    local output_content=""
    
    # Add latest data if available
    if [ -n "$LATEST_CPU_DATA" ]; then
        output_content="$LATEST_CPU_DATA\n\n"
    fi
    
    # Add peak data if available and different from latest
    if [ -n "$PEAK_CPU_DATA" ] && [ "$PEAK_CPU_DATA" != "$LATEST_CPU_DATA" ]; then
        output_content="${output_content}$PEAK_CPU_DATA"
    fi
    
    # Write to Zabbix log file
    echo -e "$output_content" > "$ZABBIX_LOG_FILE" 2>/dev/null
}

# Function: Graceful shutdown handler
cleanup() {
    log_message "INFO" "CPU monitor stopped gracefully (PID: $$)"
    # Update Zabbix log one final time before exit
    update_zabbix_log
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
            local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
            
            if [ "$FORENSIC_MODE" = "true" ]; then
                log_level="INFO"
                reason="FORENSIC ANALYSIS"
            fi
            
            log_message "$log_level" "$reason: ${cpu_usage}% (Threshold: ${CPU_THRESHOLD}%)"
            local system_info=$(get_system_info)
            log_message "INFO" "$system_info"
            log_message "INFO" "Top $MAX_PROCESSES CPU consuming processes:"
            
            # Collect process data once for both main log and Zabbix formatting
            local processes_output=$(get_top_processes $MAX_PROCESSES)
            local processes_for_zabbix=""
            while IFS= read -r line; do
                if [ -n "$line" ]; then
                    log_message "INFO" "PROCESS: $line"
                    processes_for_zabbix="${processes_for_zabbix}PROCESS: $line"$'\n'
                fi
            done <<< "$processes_output"

            # Enhanced logging for forensic mode
            if [ "$FORENSIC_MODE" = "true" ]; then
                # Log additional system context
                log_message "INFO" "CONTEXT: Load average: $(uptime | awk -F'load average:' '{print $2}')"
                log_message "INFO" "CONTEXT: Memory usage: $(free -h | grep Mem | awk '{print $3"/"$2}')"
                log_message "INFO" "CONTEXT: Active connections: $(ss -tun 2>/dev/null | wc -l || echo 'N/A')"
            fi

            log_message "INFO" "--- End of $reason report ---"

            # Update Zabbix log data using the formatted process data
            LATEST_CPU_DATA=$(format_cpu_data_for_zabbix "$cpu_usage" "$timestamp" "$system_info" "$processes_for_zabbix" "LATEST")
            
            # Check if this is a new peak
            local cpu_int_current=$(echo "$cpu_usage" | cut -d'.' -f1)
            if [ "$cpu_int_current" -gt "$PEAK_CPU_USAGE" ]; then
                PEAK_CPU_USAGE="$cpu_int_current"
                PEAK_CPU_DATA=$(format_cpu_data_for_zabbix "$cpu_usage" "$timestamp" "$system_info" "$processes_for_zabbix" "PEAK")
            fi
            
            # Update Zabbix log file
            update_zabbix_log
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
echo "Main log file: $LOG_FILE"
echo "Zabbix log file: $ZABBIX_LOG_FILE"
echo "Monitoring interval: ${INTERVAL} seconds"
echo "CPU threshold: ${CPU_THRESHOLD}%"
echo "Max processes to log: $MAX_PROCESSES"
echo ""
echo "Press Ctrl+C to stop monitoring"
echo ""

# Start monitoring
monitor_cpu