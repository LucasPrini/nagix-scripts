#!/bin/bash

# Disk Monitor Script - Production Safe
# Compatible with RHEL/CentOS 6-9, Ubuntu, Rocky Linux, Oracle Linux
# Monitors disk usage, I/O activity and logs high consuming processes

# Configuration Variables
SCRIPT_NAME="disk_monitor"                  # Script identifier for logging
LOG_DIR="/var/log/nagix-logs"               # Main log directory
ZABBIX_LOG_DIR="/var/log/zabbix"            # Zabbix log directory
LOG_FILE=""                                 # Will be set based on permissions
ZABBIX_LOG_FILE=""                          # Zabbix-specific log file (will be set based on permissions)
INTERVAL=30                                 # Monitoring interval in seconds
DISK_USAGE_THRESHOLD=85                     # Disk usage threshold to trigger detailed logging
DISK_IO_THRESHOLD=80                        # Disk I/O threshold (% busy) to trigger logging
MAX_PROCESSES=10                            # Number of top processes to log
MAX_LOG_SIZE=10485760                       # Max log size in bytes (10MB)

# Zabbix logging variables
PEAK_DISK_USAGE=0                           # Track peak disk usage
PEAK_DISK_DATA=""                           # Store complete peak disk interval data
LATEST_DISK_DATA=""                         # Store latest disk interval data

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
        ZABBIX_LOG_FILE="$ZABBIX_LOG_DIR/zabbix_disk.log"
    elif [ -w "/tmp" ]; then
        LOG_FILE="/tmp/${SCRIPT_NAME}.log"
        ZABBIX_LOG_FILE="/tmp/zabbix_disk.log"
        echo "Warning: Using /tmp for logging - designated directories not writable"
    else
        LOG_FILE="./${SCRIPT_NAME}.log"
        ZABBIX_LOG_FILE="./zabbix_disk.log"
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

# Function: Get disk usage for all mounted filesystems
get_disk_usage() {
    # Use df command to get disk usage, exclude special filesystems
    df -h 2>/dev/null | grep -vE '^Filesystem|tmpfs|cdrom|udev|devpts|proc|sys|cgroup' | awk '{print $5 " " $1 " " $6}' | while read output; do
        usage=$(echo $output | awk '{print $1}' | sed 's/%//g')
        partition=$(echo $output | awk '{print $2}')
        mount=$(echo $output | awk '{print $3}')
        
        if [ -n "$usage" ] && echo "$usage" | grep -E '^[0-9]+$' >/dev/null; then
            echo "$usage:$partition:$mount"
        fi
    done
}

# Function: Get disk I/O statistics
get_disk_io() {
    local high_io_devices=""
    
    # Method 1: Try iostat if available
    if command -v iostat >/dev/null 2>&1; then
        # Get disk utilization percentage
        iostat -x 1 2 2>/dev/null | tail -n +4 | grep -E '^(sd|hd|vd|xvd|nvme)' | while read line; do
            local device=$(echo "$line" | awk '{print $1}')
            local util=$(echo "$line" | awk '{print $NF}' | cut -d'.' -f1)
            
            if [ -n "$util" ] && echo "$util" | grep -E '^[0-9]+$' >/dev/null; then
                if [ "$util" -ge "$DISK_IO_THRESHOLD" ]; then
                    echo "$util:$device:$line"
                fi
            fi
        done
        return
    fi
    
    # Method 2: Fallback using /proc/diskstats (basic I/O activity detection)
    if [ -f /proc/diskstats ]; then
        # Read disk stats twice with 1 second interval to calculate activity
        local stats1=$(grep -E ' (sd|hd|vd|xvd|nvme)[a-z] ' /proc/diskstats 2>/dev/null)
        sleep 1
        local stats2=$(grep -E ' (sd|hd|vd|xvd|nvme)[a-z] ' /proc/diskstats 2>/dev/null)
        
        # Simple activity detection - if there's significant difference in I/O operations
        echo "$stats1" | while read line1; do
            local device1=$(echo "$line1" | awk '{print $3}')
            local reads1=$(echo "$line1" | awk '{print $4}')
            local writes1=$(echo "$line1" | awk '{print $8}')
            
            local line2=$(echo "$stats2" | grep " $device1 ")
            if [ -n "$line2" ]; then
                local reads2=$(echo "$line2" | awk '{print $4}')
                local writes2=$(echo "$line2" | awk '{print $8}')
                
                local read_diff=$((reads2 - reads1))
                local write_diff=$((writes2 - writes1))
                local total_ops=$((read_diff + write_diff))
                
                # If more than 100 operations per second, consider it high I/O
                if [ "$total_ops" -gt 100 ]; then
                    echo "HIGH:$device1:$read_diff reads/s, $write_diff writes/s"
                fi
            fi
        done
    fi
}

# Function: Get top I/O consuming processes
get_top_io_processes() {
    local num_processes="$1"                # Number of processes to return
    
    # Method 1: Try iotop if available
    if command -v iotop >/dev/null 2>&1; then
        iotop -b -o -n 1 -q 2>/dev/null | head -n "$num_processes" | tail -n +2
        return
    fi
    
    # Method 2: Use ps with sort by I/O (if supported)
    ps -eo pid,ppid,cmd,pcpu,pmem --sort=-pcpu --no-headers 2>/dev/null | head -n "$num_processes" | while read line; do
        echo "PROCESS: $line (I/O details not available without iotop)"
    done
}

# Function: Get filesystem details for high usage partitions
get_filesystem_details() {
    local mount_point="$1"
    
    if [ -d "$mount_point" ]; then
        echo "FILESYSTEM: $(df -h "$mount_point" 2>/dev/null | tail -1)"
        
        # Show largest files/directories in the partition (top 5)
        if command -v du >/dev/null 2>&1; then
            echo "LARGEST_DIRS: $(du -h "$mount_point"/* 2>/dev/null | sort -hr | head -5 | tr '\n' ' ')"
        fi
        
        # Show inode usage if supported
        local inode_usage=$(df -i "$mount_point" 2>/dev/null | tail -1 | awk '{print $5}' | sed 's/%//')
        if [ -n "$inode_usage" ] && echo "$inode_usage" | grep -E '^[0-9]+$' >/dev/null; then
            echo "INODE_USAGE: ${inode_usage}%"
        fi
    fi
}

# Function: Get system information for context
get_system_info() {
    local hostname=$(hostname 2>/dev/null || echo "unknown")
    local uptime=$(uptime 2>/dev/null | awk -F'up ' '{print $2}' | awk -F',' '{print $1}' || echo "unknown")
    local load_avg=$(uptime 2>/dev/null | awk -F'load average:' '{print $2}' || echo "unknown")
    
    echo "Hostname: $hostname | Uptime: $uptime | Load Average:$load_avg"
}

# Function: Format disk data for Zabbix log (cleaner format)
format_disk_data_for_zabbix() {
    local alert_type="$1"     # USAGE or IO
    local alert_value="$2"   # Usage % or device info
    local timestamp="$3"
    local system_info="$4"
    local processes_data="$5"
    local filesystem_data="$6"
    local event_type="$7"    # LATEST or PEAK
    
    local formatted_data=""
    if [ "$alert_type" = "USAGE" ]; then
        formatted_data="=== DISK USAGE ALERT: ${alert_value} at ${timestamp} (${event_type}) ===\n"
    else
        formatted_data="=== DISK I/O ALERT: ${alert_value} at ${timestamp} (${event_type}) ===\n"
    fi
    
    formatted_data="${formatted_data}${system_info}\n\n"
    
    # Add filesystem details if available - avoid subshell issue
    if [ -n "$filesystem_data" ]; then
        formatted_data="${formatted_data}FILESYSTEM DETAILS:\n"
        local filesystem_lines=""
        while IFS= read -r line; do
            if echo "$line" | grep -qE "(FILESYSTEM:|LARGEST_DIRS:|INODE_USAGE:)"; then
                local detail_line=$(echo "$line" | sed 's/.*:\s*//')
                filesystem_lines="${filesystem_lines}${detail_line}\n"
            fi
        done <<< "$filesystem_data"
        formatted_data="${formatted_data}${filesystem_lines}\n"
    fi
    
    formatted_data="${formatted_data}TOP I/O PROCESSES:\n"
    
    # Format process data for better readability - avoid subshell issue
    local process_lines=""
    while IFS= read -r line; do
        if echo "$line" | grep -q "PROCESS:"; then
            local process_line=$(echo "$line" | sed 's/.*PROCESS: *//')
            process_lines="${process_lines}${process_line}\n"
        fi
    done <<< "$processes_data"
    
    formatted_data="${formatted_data}${process_lines}"
    
    echo -e "$formatted_data"
}

# Function: Update Zabbix log with latest and peak data
update_zabbix_log() {
    local output_content=""
    
    # Add latest data if available
    if [ -n "$LATEST_DISK_DATA" ]; then
        output_content="$LATEST_DISK_DATA\n\n"
    fi
    
    # Add peak data if available and different from latest
    if [ -n "$PEAK_DISK_DATA" ] && [ "$PEAK_DISK_DATA" != "$LATEST_DISK_DATA" ]; then
        output_content="${output_content}$PEAK_DISK_DATA"
    fi
    
    # Write to Zabbix log file
    echo -e "$output_content" > "$ZABBIX_LOG_FILE" 2>/dev/null
}

# Function: Graceful shutdown handler
cleanup() {
    log_message "INFO" "Disk monitor stopped gracefully (PID: $$)"
    # Update Zabbix log one final time before exit
    update_zabbix_log
    exit 0
}

# Function: Display usage information
usage() {
    cat << EOF
Usage: $0 [OPTIONS]
Production-safe Disk monitoring script

Options:
    -i INTERVAL     Monitoring interval in seconds (default: 30)
    -d THRESHOLD    Disk usage threshold for logging (default: 85)
    -o IO_THRESHOLD I/O utilization threshold for logging (default: 80)
    -p PROCESSES    Number of top processes to log (default: 10)
    -l LOG_DIR      Log directory (default: /var/log)
    -h              Show this help message

Examples:
    $0                          # Run with defaults
    $0 -i 60 -d 90 -o 90       # Check every 60s, alert at 90% usage/I/O
    $0 -i 15 -d 80 -p 15       # Quick monitoring with more processes

Signals:
    SIGTERM, SIGINT: Graceful shutdown
    SIGUSR1: Force log rotation

EOF
}

# Function: Main monitoring loop
monitor_disk() {
    log_message "INFO" "Disk monitoring started (PID: $$) - Interval: ${INTERVAL}s, Usage Threshold: ${DISK_USAGE_THRESHOLD}%, I/O Threshold: ${DISK_IO_THRESHOLD}%"
    log_message "INFO" "$(get_system_info)"
    
    while true; do
        # Rotate log if needed
        rotate_log
        
        local alert_triggered=false
        local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
        local system_info=$(get_system_info)
        local highest_usage=0
        local alert_details=""
        local filesystem_details=""
        
        # Check disk usage
        get_disk_usage | while IFS=':' read usage partition mount; do
            if [ -n "$usage" ] && [ "$usage" -ge "$DISK_USAGE_THRESHOLD" ]; then
                log_message "WARN" "HIGH DISK USAGE: $usage% on $partition ($mount) - Threshold: ${DISK_USAGE_THRESHOLD}%"
                
                # Get detailed filesystem information
                local fs_details=$(get_filesystem_details "$mount")
                echo "$fs_details" | while IFS= read -r line; do
                    [ -n "$line" ] && log_message "INFO" "$line"
                done
                
                # Track highest usage for Zabbix log
                if [ "$usage" -gt "$highest_usage" ]; then
                    highest_usage="$usage"
                    alert_details="${usage}% on $partition ($mount)"
                    filesystem_details="$fs_details"
                fi
                
                alert_triggered=true
            fi
        done
        
        # Check disk I/O
        local io_results=$(get_disk_io)
        if [ -n "$io_results" ]; then
            echo "$io_results" | while IFS=':' read util device details; do
                if [ "$util" = "HIGH" ] || ([ -n "$util" ] && echo "$util" | grep -E '^[0-9]+$' >/dev/null && [ "$util" -ge "$DISK_IO_THRESHOLD" ]); then
                    log_message "WARN" "HIGH DISK I/O: $device - $details"
                    
                    # If no disk usage alert, use I/O alert for Zabbix log
                    if [ "$highest_usage" -eq 0 ]; then
                        alert_details="$device - $details"
                        highest_usage="$util"
                    fi
                    
                    alert_triggered=true
                fi
            done
        fi
        
        # If any alert was triggered, log top I/O processes and update Zabbix log
        if [ "$alert_triggered" = true ]; then
            log_message "INFO" "$system_info"
            log_message "INFO" "Top $MAX_PROCESSES I/O consuming processes:"
            
            local processes_output=$(get_top_io_processes $MAX_PROCESSES)
            local processes_data=""
            while IFS= read -r line; do
                if [ -n "$line" ]; then
                    log_message "INFO" "$line"
                    processes_data="${processes_data}$line"$'\n'
                fi
            done <<< "$processes_output"
            log_message "INFO" "--- End of high disk usage/I/O report ---"

            # Update Zabbix log data
            local alert_type="USAGE"
            if echo "$alert_details" | grep -q "-"; then
                alert_type="IO"
            fi

            LATEST_DISK_DATA=$(format_disk_data_for_zabbix "$alert_type" "$alert_details" "$timestamp" "$system_info" "$processes_data" "$filesystem_details" "LATEST")
            
            # Check if this is a new peak
            if [ "$highest_usage" -gt "$PEAK_DISK_USAGE" ]; then
                PEAK_DISK_USAGE="$highest_usage"
                PEAK_DISK_DATA=$(format_disk_data_for_zabbix "$alert_type" "$alert_details" "$timestamp" "$system_info" "$processes_data" "$filesystem_details" "PEAK")
            fi
            
            # Update Zabbix log file
            update_zabbix_log
        fi
        # No logging for normal disk usage - only log when threshold exceeded or errors occur
        
        # Wait for next interval
        sleep "$INTERVAL"
    done
}

# Parse command line arguments
while getopts "i:d:o:p:l:h" opt; do
    case $opt in
        i) INTERVAL="$OPTARG" ;;
        d) DISK_USAGE_THRESHOLD="$OPTARG" ;;
        o) DISK_IO_THRESHOLD="$OPTARG" ;;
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

if ! echo "$DISK_USAGE_THRESHOLD" | grep -E '^[0-9]+$' >/dev/null || [ "$DISK_USAGE_THRESHOLD" -gt 100 ]; then
    echo "Error: Disk usage threshold must be between 0-100"
    exit 1
fi

if ! echo "$DISK_IO_THRESHOLD" | grep -E '^[0-9]+$' >/dev/null || [ "$DISK_IO_THRESHOLD" -gt 100 ]; then
    echo "Error: I/O threshold must be between 0-100"
    exit 1
fi

# Set up signal handlers for graceful shutdown
trap cleanup SIGTERM SIGINT
trap rotate_log SIGUSR1

# Initialize logging
setup_logging

# Verify required commands are available
for cmd in df awk grep; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        log_message "ERROR" "Required command '$cmd' not found"
        exit 1
    fi
done

# Display startup information
echo "Disk Monitor Starting..."
echo "Main log file: $LOG_FILE"
echo "Zabbix log file: $ZABBIX_LOG_FILE"
echo "Monitoring interval: ${INTERVAL} seconds"
echo "Disk usage threshold: ${DISK_USAGE_THRESHOLD}%"
echo "I/O threshold: ${DISK_IO_THRESHOLD}%"
echo "Max processes to log: $MAX_PROCESSES"
echo ""
echo "Press Ctrl+C to stop monitoring"
echo ""

# Start monitoring
monitor_disk