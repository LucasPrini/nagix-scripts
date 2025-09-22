#!/bin/bash

# RAM Monitor Script - Production Safe
# Compatible with RHEL/CentOS 6-9, Ubuntu, Rocky Linux, Oracle Linux
# Monitors RAM usage and logs memory-consuming processes

# Configuration Variables
SCRIPT_NAME="ram_monitor"                    # Script identifier for logging
LOG_DIR="/var/log/nagix-logs"               # Main log directory
ZABBIX_LOG_DIR="/var/log/zabbix"            # Zabbix log directory
LOG_FILE=""                                 # Will be set based on permissions
ZABBIX_LOG_FILE=""                          # Zabbix-specific log file (will be set based on permissions)
INTERVAL=30                                 # Monitoring interval in seconds
RAM_THRESHOLD=85                            # RAM threshold to trigger detailed logging
MAX_PROCESSES=10                            # Number of top processes to log
MAX_LOG_SIZE=10485760                       # Max log size in bytes (10MB)

# Zabbix logging variables
PEAK_RAM_USAGE=0                            # Track peak RAM usage
PEAK_RAM_DATA=""                            # Store complete peak RAM interval data
LATEST_RAM_DATA=""                          # Store latest RAM interval data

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
        ZABBIX_LOG_FILE="$ZABBIX_LOG_DIR/zabbix_ram.log"
    elif [ -w "/tmp" ]; then
        LOG_FILE="/tmp/${SCRIPT_NAME}.log"
        ZABBIX_LOG_FILE="/tmp/zabbix_ram.log"
        echo "Warning: Using /tmp for logging - designated directories not writable"
    else
        LOG_FILE="./${SCRIPT_NAME}.log"
        ZABBIX_LOG_FILE="./zabbix_ram.log"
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

# Function: Get RAM usage percentage
get_ram_usage() {
    local ram_usage=""
    
    # Method 1: Use free command (most reliable)
    if command -v free >/dev/null 2>&1; then
        # Get memory usage percentage
        ram_usage=$(free | grep Mem | awk '{printf "%.1f", ($3/$2)*100}')
    fi
    
    # Method 2: Fallback using /proc/meminfo
    if [ -z "$ram_usage" ] || [ "$ram_usage" = "" ]; then
        if [ -f /proc/meminfo ]; then
            local total_mem=$(grep MemTotal /proc/meminfo | awk '{print $2}')
            local avail_mem=$(grep MemAvailable /proc/meminfo | awk '{print $2}' 2>/dev/null)
            
            if [ -z "$avail_mem" ]; then
                # Fallback for older systems without MemAvailable
                local free_mem=$(grep MemFree /proc/meminfo | awk '{print $2}')
                local buffers=$(grep Buffers /proc/meminfo | awk '{print $2}')
                local cached=$(grep "^Cached" /proc/meminfo | awk '{print $2}')
                avail_mem=$((free_mem + buffers + cached))
            fi
            
            local used_mem=$((total_mem - avail_mem))
            ram_usage=$(awk "BEGIN {printf \"%.1f\", ($used_mem * 100) / $total_mem}")
        fi
    fi
    
    echo "$ram_usage"
}

# Function: Get top RAM consuming processes
get_top_processes() {
    local num_processes="$1"                # Number of processes to return
    
    # Use ps command which is available on all Unix-like systems
    # Sort by memory usage, exclude header, get top N processes
    ps -eo pid,ppid,cmd,pcpu,pmem --sort=-pmem --no-headers | head -n "$num_processes" 2>/dev/null || \
    ps -eo pid,ppid,cmd,pcpu,pmem | grep -v "PID" | sort -k5 -nr | head -n "$num_processes" 2>/dev/null
}

# Function: Get detailed memory information
get_memory_details() {
    if command -v free >/dev/null 2>&1; then
        # Get detailed memory breakdown
        free -h | while IFS= read -r line; do
            echo "MEMORY: $line"
        done
    elif [ -f /proc/meminfo ]; then
        # Basic memory info from /proc/meminfo
        echo "MEMORY: $(grep -E '^(MemTotal|MemFree|MemAvailable|Buffers|Cached|SwapTotal|SwapFree):' /proc/meminfo | tr '\n' ' ')"
    fi
}

# Function: Get system information for context
get_system_info() {
    local hostname=$(hostname 2>/dev/null || echo "unknown")
    local uptime=$(uptime 2>/dev/null | awk -F'up ' '{print $2}' | awk -F',' '{print $1}' || echo "unknown")
    local load_avg=$(uptime 2>/dev/null | awk -F'load average:' '{print $2}' || echo "unknown")
    
    echo "Hostname: $hostname | Uptime: $uptime | Load Average:$load_avg"
}

# Function: Format RAM data for Zabbix log (cleaner format)
format_ram_data_for_zabbix() {
    local ram_usage="$1"
    local timestamp="$2"
    local system_info="$3"
    local processes_data="$4"
    local memory_details="$5"
    local event_type="$6"  # LATEST or PEAK
    
    local formatted_data=""
    formatted_data="=== RAM ALERT: ${ram_usage}% at ${timestamp} (${event_type}) ===\n"
    formatted_data="${formatted_data}${system_info}\n\n"
    
    # Add memory details - avoid subshell issue
    formatted_data="${formatted_data}MEMORY DETAILS:\n"
    local memory_lines=""
    while IFS= read -r line; do
        if echo "$line" | grep -q "MEMORY:"; then
            local mem_line=$(echo "$line" | sed 's/.*MEMORY: *//')
            memory_lines="${memory_lines}${mem_line}\n"
        fi
    done <<< "$memory_details"
    
    formatted_data="${formatted_data}${memory_lines}\nTOP PROCESSES:\n"
    
    # Format process data for better readability - avoid subshell issue
    local process_lines=""
    while IFS= read -r line; do
        if echo "$line" | grep -q "PROCESS:"; then
            # Extract PID, PMEM, and CMD from the process line
            local process_line=$(echo "$line" | sed 's/.*PROCESS: *//')
            local pid=$(echo "$process_line" | awk '{print $1}')
            local pmem=$(echo "$process_line" | awk '{print $5}')
            local cmd=$(echo "$process_line" | awk '{for(i=3;i<=NF;i++) printf "%s ", $i; print ""}' | sed 's/ *$//')
            process_lines="${process_lines}PID: ${pid} | RAM: ${pmem}% | CMD: ${cmd}\n"
        fi
    done <<< "$processes_data"
    
    formatted_data="${formatted_data}${process_lines}"
    
    echo -e "$formatted_data"
}

# Function: Update Zabbix log with latest and peak data
update_zabbix_log() {
    local output_content=""
    
    # Add latest data if available
    if [ -n "$LATEST_RAM_DATA" ]; then
        output_content="$LATEST_RAM_DATA\n\n"
    fi
    
    # Add peak data if available and different from latest
    if [ -n "$PEAK_RAM_DATA" ] && [ "$PEAK_RAM_DATA" != "$LATEST_RAM_DATA" ]; then
        output_content="${output_content}$PEAK_RAM_DATA"
    fi
    
    # Write to Zabbix log file
    echo -e "$output_content" > "$ZABBIX_LOG_FILE" 2>/dev/null
}

# Function: Graceful shutdown handler
cleanup() {
    log_message "INFO" "RAM monitor stopped gracefully (PID: $$)"
    # Update Zabbix log one final time before exit
    update_zabbix_log
    exit 0
}

# Function: Display usage information
usage() {
    cat << EOF
Usage: $0 [OPTIONS]
Production-safe RAM monitoring script

Options:
    -i INTERVAL     Monitoring interval in seconds (default: 30)
    -t THRESHOLD    RAM threshold for detailed logging (default: 80)
    -p PROCESSES    Number of top processes to log (default: 10)
    -l LOG_DIR      Log directory (default: /var/log)
    -h              Show this help message

Examples:
    $0                          # Run with defaults
    $0 -i 60 -t 90             # Check every 60s, alert at 90% RAM
    $0 -i 15 -t 70 -p 15       # Quick monitoring with more processes

Signals:
    SIGTERM, SIGINT: Graceful shutdown
    SIGUSR1: Force log rotation

EOF
}

# Function: Main monitoring loop
monitor_ram() {
    log_message "INFO" "RAM monitoring started (PID: $$) - Interval: ${INTERVAL}s, Threshold: ${RAM_THRESHOLD}%"
    log_message "INFO" "$(get_system_info)"
    
    while true; do
        # Rotate log if needed
        rotate_log
        
        # Get current RAM usage
        local ram_usage=$(get_ram_usage)
        
        # Ensure we got a valid number
        if ! echo "$ram_usage" | grep -E '^[0-9]+(\.[0-9]+)?$' >/dev/null 2>&1; then
            log_message "WARN" "Could not determine RAM usage reliably"
            sleep "$INTERVAL"
            continue
        fi
        
        # Convert to integer for comparison (remove decimal part)
        local ram_int=$(echo "$ram_usage" | cut -d'.' -f1)
        
        # Check if RAM usage exceeds threshold
        if [ "$ram_int" -ge "$RAM_THRESHOLD" ]; then
            local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
            
            log_message "WARN" "HIGH RAM USAGE: ${ram_usage}% (Threshold: ${RAM_THRESHOLD}%)"
            local system_info=$(get_system_info)
            log_message "INFO" "$system_info"
            
            # Log detailed memory information
            local memory_details=$(get_memory_details)
            echo "$memory_details" | while IFS= read -r line; do
                [ -n "$line" ] && log_message "INFO" "$line"
            done
            
            log_message "INFO" "Top $MAX_PROCESSES RAM consuming processes:"
            
            # Collect process data once for both main log and Zabbix formatting
            local processes_output=$(get_top_processes $MAX_PROCESSES)
            local processes_for_zabbix=""
            while IFS= read -r line; do
                if [ -n "$line" ]; then
                    log_message "INFO" "PROCESS: $line"
                    processes_for_zabbix="${processes_for_zabbix}PROCESS: $line"$'\n'
                fi
            done <<< "$processes_output"
            log_message "INFO" "--- End of high RAM usage report ---"

            # Update Zabbix log data using the formatted process data
            LATEST_RAM_DATA=$(format_ram_data_for_zabbix "$ram_usage" "$timestamp" "$system_info" "$processes_for_zabbix" "$memory_details" "LATEST")
            
            # Check if this is a new peak
            local ram_int_current=$(echo "$ram_usage" | cut -d'.' -f1)
            if [ "$ram_int_current" -gt "$PEAK_RAM_USAGE" ]; then
                PEAK_RAM_USAGE="$ram_int_current"
                PEAK_RAM_DATA=$(format_ram_data_for_zabbix "$ram_usage" "$timestamp" "$system_info" "$processes_for_zabbix" "$memory_details" "PEAK")
            fi
            
            # Update Zabbix log file
            update_zabbix_log
        fi
        # No logging for normal RAM usage - only log when threshold exceeded or errors occur
        
        # Wait for next interval
        sleep "$INTERVAL"
    done
}

# Parse command line arguments
while getopts "i:t:p:l:h" opt; do
    case $opt in
        i) INTERVAL="$OPTARG" ;;
        t) RAM_THRESHOLD="$OPTARG" ;;
        p) MAX_PROCESSES="$OPTARG" ;;
        l) LOG_DIR="$OPTARG" ;;
        h) usage; exit 0 ;;
        *) echo "Invalid option. Use -h for help."; exit 1 ;;
    esac
done

# Validate numeric arguments
if ! echo "$INTERVAL" | grep -E '^[0-9]+$' >/dev/null; then
    echo "Error: Interval must be a positive integer"
    exit 1
fi

if ! echo "$RAM_THRESHOLD" | grep -E '^[0-9]+$' >/dev/null || [ "$RAM_THRESHOLD" -gt 100 ]; then
    echo "Error: RAM threshold must be between 0-100"
    exit 1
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
echo "RAM Monitor Starting..."
echo "Main log file: $LOG_FILE"
echo "Zabbix log file: $ZABBIX_LOG_FILE"
echo "Monitoring interval: ${INTERVAL} seconds"
echo "RAM threshold: ${RAM_THRESHOLD}%"
echo "Max processes to log: $MAX_PROCESSES"
echo ""
echo "Press Ctrl+C to stop monitoring"
echo ""

# Start monitoring
monitor_ram