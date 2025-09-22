#!/bin/bash

# Network Monitor Script - Production Safe
# Compatible with RHEL/CentOS 6-9, Ubuntu, Rocky Linux, Oracle Linux
# Monitors network bandwidth usage, connections, and logs high consuming processes

# Configuration Variables
SCRIPT_NAME="network_monitor"               # Script identifier for logging
LOG_DIR="/var/log/nagix-logs"               # Main log directory
ZABBIX_LOG_DIR="/var/log/zabbix"            # Zabbix log directory
LOG_FILE=""                                 # Will be set based on permissions
ZABBIX_LOG_FILE=""                          # Zabbix-specific log file (will be set based on permissions)
INTERVAL=30                                 # Monitoring interval in seconds
NETWORK_THRESHOLD_MBPS=100                  # Network threshold in Mbps to trigger detailed logging
CONNECTION_THRESHOLD=1000                   # High connection count threshold
MAX_PROCESSES=10                            # Number of top processes to log
MAX_LOG_SIZE=10485760                       # Max log size in bytes (10MB)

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
        ZABBIX_LOG_FILE="$ZABBIX_LOG_DIR/zabbix_network.log"
    elif [ -w "/tmp" ]; then
        LOG_FILE="/tmp/${SCRIPT_NAME}.log"
        ZABBIX_LOG_FILE="/tmp/zabbix_network.log"
        echo "Warning: Using /tmp for logging - designated directories not writable"
    else
        LOG_FILE="./${SCRIPT_NAME}.log"
        ZABBIX_LOG_FILE="./zabbix_network.log"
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

# Function: Get network interface statistics
get_network_stats() {
    # Read network statistics twice with interval to calculate bandwidth
    local stats1=$(cat /proc/net/dev 2>/dev/null | grep -E '(eth|ens|enp|wlan|wlo)' | head -10)
    sleep 2  # 2 second sampling for more accurate bandwidth calculation
    local stats2=$(cat /proc/net/dev 2>/dev/null | grep -E '(eth|ens|enp|wlan|wlo)' | head -10)
    
    echo "$stats1" | while IFS= read -r line1; do
        local interface=$(echo "$line1" | awk '{print $1}' | sed 's/://')
        local rx_bytes1=$(echo "$line1" | awk '{print $2}')
        local tx_bytes1=$(echo "$line1" | awk '{print $10}')
        
        local line2=$(echo "$stats2" | grep "$interface:")
        if [ -n "$line2" ]; then
            local rx_bytes2=$(echo "$line2" | awk '{print $2}')
            local tx_bytes2=$(echo "$line2" | awk '{print $10}')
            
            # Calculate bandwidth in bytes per second
            local rx_bps=$(( (rx_bytes2 - rx_bytes1) / 2 ))
            local tx_bps=$(( (tx_bytes2 - tx_bytes1) / 2 ))
            
            # Convert to Mbps
            local rx_mbps=$(awk "BEGIN {printf \"%.2f\", $rx_bps * 8 / 1000000}")
            local tx_mbps=$(awk "BEGIN {printf \"%.2f\", $tx_bps * 8 / 1000000}")
            
            echo "$interface:$rx_mbps:$tx_mbps:$rx_bytes2:$tx_bytes2"
        fi
    done
}

# Function: Get network connections count
get_connection_stats() {
    local tcp_connections=""
    local udp_connections=""
    local listening_ports=""
    
    if [ -f /proc/net/tcp ]; then
        tcp_connections=$(wc -l < /proc/net/tcp 2>/dev/null)
        tcp_connections=$((tcp_connections - 1))  # Remove header line
    fi
    
    if [ -f /proc/net/udp ]; then
        udp_connections=$(wc -l < /proc/net/udp 2>/dev/null)
        udp_connections=$((udp_connections - 1))  # Remove header line
    fi
    
    # Count listening ports
    if command -v ss >/dev/null 2>&1; then
        listening_ports=$(ss -tlun 2>/dev/null | wc -l)
        listening_ports=$((listening_ports - 1))  # Remove header line
    elif command -v netstat >/dev/null 2>&1; then
        listening_ports=$(netstat -tlun 2>/dev/null | grep LISTEN | wc -l)
    fi
    
    echo "TCP:${tcp_connections:-0}:UDP:${udp_connections:-0}:LISTENING:${listening_ports:-0}"
}

# Function: Get top network consuming processes
get_top_network_processes() {
    local num_processes="$1"                # Number of processes to return
    
    # Method 1: Try nethogs if available
    if command -v nethogs >/dev/null 2>&1; then
        timeout 5 nethogs -t 2>/dev/null | head -n "$num_processes" 2>/dev/null
        return
    fi
    
    # Method 2: Try lsof for network connections
    if command -v lsof >/dev/null 2>&1; then
        echo "NETWORK_PROCESSES: Top processes with network connections:"
        lsof -i -n 2>/dev/null | awk 'NR>1 {print $1, $2, $8, $9}' | sort | uniq -c | sort -nr | head -n "$num_processes"
        return
    fi
    
    # Method 3: Use netstat/ss with process info
    if command -v ss >/dev/null 2>&1; then
        echo "NETWORK_PROCESSES: Active network connections by process:"
        ss -tuplan 2>/dev/null | grep -E 'tcp|udp' | grep -o 'pid=[0-9]*' | sort | uniq -c | sort -nr | head -n "$num_processes"
    elif command -v netstat >/dev/null 2>&1; then
        echo "NETWORK_PROCESSES: Active network connections:"
        netstat -tulpn 2>/dev/null | grep -E 'tcp|udp' | head -n "$num_processes"
    fi
}

# Function: Get detailed network interface information
get_interface_details() {
    local interface="$1"
    
    # Get interface status and details
    if [ -d "/sys/class/net/$interface" ]; then
        local status=$(cat "/sys/class/net/$interface/operstate" 2>/dev/null || echo "unknown")
        local speed=$(cat "/sys/class/net/$interface/speed" 2>/dev/null || echo "unknown")
        local mtu=$(cat "/sys/class/net/$interface/mtu" 2>/dev/null || echo "unknown")
        
        echo "INTERFACE: $interface - Status: $status, Speed: ${speed}Mbps, MTU: $mtu"
        
        # Get IP configuration if available
        if command -v ip >/dev/null 2>&1; then
            local ip_info=$(ip addr show "$interface" 2>/dev/null | grep inet | head -2)
            echo "$ip_info" | while IFS= read -r line; do
                [ -n "$line" ] && echo "IP_CONFIG: $line"
            done
        fi
    fi
}

# Function: Check for network errors and drops
get_network_errors() {
    grep -E '(eth|ens|enp|wlan|wlo)' /proc/net/dev 2>/dev/null | while IFS= read -r line; do
        local interface=$(echo "$line" | awk '{print $1}' | sed 's/://')
        local rx_errors=$(echo "$line" | awk '{print $4}')
        local tx_errors=$(echo "$line" | awk '{print $12}')
        local rx_dropped=$(echo "$line" | awk '{print $5}')
        local tx_dropped=$(echo "$line" | awk '{print $13}')
        
        if [ "$rx_errors" -gt 0 ] || [ "$tx_errors" -gt 0 ] || [ "$rx_dropped" -gt 0 ] || [ "$tx_dropped" -gt 0 ]; then
            echo "ERRORS: $interface - RX errors: $rx_errors, TX errors: $tx_errors, RX dropped: $rx_dropped, TX dropped: $tx_dropped"
        fi
    done
}

# Function: Get system information for context
get_system_info() {
    local hostname=$(hostname 2>/dev/null || echo "unknown")
    local uptime=$(uptime 2>/dev/null | awk -F'up ' '{print $2}' | awk -F',' '{print $1}' || echo "unknown")
    local load_avg=$(uptime 2>/dev/null | awk -F'load average:' '{print $2}' || echo "unknown")
    
    echo "Hostname: $hostname | Uptime: $uptime | Load Average:$load_avg"
}

# Function: Graceful shutdown handler
cleanup() {
    log_message "INFO" "Network monitor stopped gracefully (PID: $$)"
    exit 0
}

# Function: Display usage information
usage() {
    cat << EOF
Usage: $0 [OPTIONS]
Production-safe Network monitoring script

Options:
    -i INTERVAL     Monitoring interval in seconds (default: 30)
    -b BANDWIDTH    Bandwidth threshold in Mbps for logging (default: 100)
    -c CONNECTIONS  Connection count threshold for logging (default: 1000)
    -p PROCESSES    Number of top processes to log (default: 10)
    -l LOG_DIR      Log directory (default: /var/log)
    -h              Show this help message

Examples:
    $0                          # Run with defaults
    $0 -i 60 -b 200 -c 2000    # Check every 60s, alert at 200Mbps or 2000 connections
    $0 -i 15 -b 50 -p 15       # Quick monitoring with lower bandwidth threshold

Signals:
    SIGTERM, SIGINT: Graceful shutdown
    SIGUSR1: Force log rotation

EOF
}

# Function: Main monitoring loop
monitor_network() {
    log_message "INFO" "Network monitoring started (PID: $$) - Interval: ${INTERVAL}s, Bandwidth Threshold: ${NETWORK_THRESHOLD_MBPS}Mbps, Connection Threshold: ${CONNECTION_THRESHOLD}"
    log_message "INFO" "$(get_system_info)"
    
    while true; do
        # Rotate log if needed
        rotate_log
        
        local alert_triggered=false
        
        # Check network bandwidth
        get_network_stats | while IFS=':' read interface rx_mbps tx_mbps rx_bytes tx_bytes; do
            if [ -n "$rx_mbps" ] && [ -n "$tx_mbps" ]; then
                # Check if RX or TX exceeds threshold (remove decimals for comparison)
                local rx_int=$(echo "$rx_mbps" | cut -d'.' -f1)
                local tx_int=$(echo "$tx_mbps" | cut -d'.' -f1)
                
                # Ensure we have valid integers before comparison
                if [ -n "$rx_int" ] && [ -n "$tx_int" ] && echo "$rx_int" | grep -E '^[0-9]+$' >/dev/null && echo "$tx_int" | grep -E '^[0-9]+$' >/dev/null; then
                        if [ "$rx_int" -ge "$NETWORK_THRESHOLD_MBPS" ] || [ "$tx_int" -ge "$NETWORK_THRESHOLD_MBPS" ]; then
                            log_message "WARN" "HIGH NETWORK USAGE: $interface - RX: ${rx_mbps}Mbps, TX: ${tx_mbps}Mbps (Threshold: ${NETWORK_THRESHOLD_MBPS}Mbps)"
                            
                            # Get detailed interface information
                            get_interface_details "$interface" | while IFS= read -r line; do
                                [ -n "$line" ] && log_message "INFO" "$line"
                            done
                            
                            alert_triggered=true
                        fi
                    fi
            fi
        done
        
        # Check connection counts
        local connection_stats=$(get_connection_stats)
        if [ -n "$connection_stats" ]; then
            echo "$connection_stats" | while IFS=':' read tcp_label tcp_count udp_label udp_count listen_label listen_count; do
                local total_connections=$((tcp_count + udp_count))
                
                if [ "$total_connections" -ge "$CONNECTION_THRESHOLD" ]; then
                    log_message "WARN" "HIGH CONNECTION COUNT: TCP: $tcp_count, UDP: $udp_count, Listening: $listen_count, Total: $total_connections (Threshold: $CONNECTION_THRESHOLD)"
                    alert_triggered=true
                fi
            done
        fi
        
        # Check for network errors
        local error_output=$(get_network_errors)
        if [ -n "$error_output" ]; then
            echo "$error_output" | while IFS= read -r line; do
                [ -n "$line" ] && log_message "WARN" "$line"
            done
            alert_triggered=true
        fi
        
        # If any alert was triggered, log top network processes and system info
        if [ "$alert_triggered" = true ]; then
            log_message "INFO" "$(get_system_info)"
            log_message "INFO" "Top $MAX_PROCESSES network consuming processes:"
            
            get_top_network_processes $MAX_PROCESSES | while IFS= read -r line; do
                [ -n "$line" ] && log_message "INFO" "$line"
            done
            log_message "INFO" "--- End of high network usage report ---"
        fi
        # No logging for normal network usage - only log when threshold exceeded or errors occur
        
        # Wait for next interval (minus the 2 seconds used in network stats sampling)
        sleep $((INTERVAL - 2))
    done
}

# Parse command line arguments
while getopts "i:b:c:p:l:h" opt; do
    case $opt in
        i) INTERVAL="$OPTARG" ;;
        b) NETWORK_THRESHOLD_MBPS="$OPTARG" ;;
        c) CONNECTION_THRESHOLD="$OPTARG" ;;
        p) MAX_PROCESSES="$OPTARG" ;;
        l) LOG_DIR="$OPTARG" ;;
        h) usage; exit 0 ;;
        *) echo "Invalid option. Use -h for help."; exit 1 ;;
    esac
done

# Validate numeric arguments
if ! echo "$INTERVAL" | grep -E '^[0-9]+$' >/dev/null || [ "$INTERVAL" -lt 10 ]; then
    echo "Error: Interval must be at least 10 seconds"
    exit 1
fi

if ! echo "$NETWORK_THRESHOLD_MBPS" | grep -E '^[0-9]+$' >/dev/null; then
    echo "Error: Bandwidth threshold must be a positive integer"
    exit 1
fi

if ! echo "$CONNECTION_THRESHOLD" | grep -E '^[0-9]+$' >/dev/null; then
    echo "Error: Connection threshold must be a positive integer"
    exit 1
fi

# Set up signal handlers for graceful shutdown
trap cleanup SIGTERM SIGINT
trap rotate_log SIGUSR1

# Initialize logging
setup_logging

# Verify required commands are available
for cmd in awk grep; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        log_message "ERROR" "Required command '$cmd' not found"
        exit 1
    fi
done

# Check if /proc/net/dev exists
if [ ! -f /proc/net/dev ]; then
    log_message "ERROR" "/proc/net/dev not available - cannot monitor network"
    exit 1
fi

# Display startup information
echo "Network Monitor Starting..."
echo "Log file: $LOG_FILE"
echo "Monitoring interval: ${INTERVAL} seconds"
echo "Bandwidth threshold: ${NETWORK_THRESHOLD_MBPS} Mbps"
echo "Connection threshold: ${CONNECTION_THRESHOLD}"
echo "Max processes to log: $MAX_PROCESSES"
echo ""
echo "Press Ctrl+C to stop monitoring"
echo ""

# Start monitoring
monitor_network