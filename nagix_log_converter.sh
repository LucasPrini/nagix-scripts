#!/bin/bash

################################################################################
# NAGIX Log Converter - TXT to JSON
# Converts existing .txt monitor logs to structured JSON for Zabbix consumption
# Version: 1.0.0
################################################################################

SCRIPT_NAME="nagix_log_converter"
VERSION="1.0.0"

# Color codes
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
BLUE='\033[0;34m'
NC='\033[0m'

# Configuration
INPUT_DIR="/etc/zabbix/logs"
OUTPUT_DIR="/etc/zabbix/logs/json"
TEMP_DIR="/tmp/nagix_converter"

log_message() {
    local level="$1"
    local message="$2"
    case "$level" in
        "ERROR") echo -e "${RED}[ERROR]${NC} $message" >&2 ;;
        "WARN")  echo -e "${YELLOW}[WARN]${NC} $message" ;;
        "INFO")  echo -e "${GREEN}[INFO]${NC} $message" ;;
        "DEBUG") echo -e "${BLUE}[DEBUG]${NC} $message" ;;
    esac
}

# Create necessary directories
init_directories() {
    mkdir -p "$OUTPUT_DIR" "$TEMP_DIR" 2>/dev/null
    log_message "INFO" "Initialized directories: $OUTPUT_DIR, $TEMP_DIR"
}

# Extract timestamp from log line
extract_timestamp() {
    local line="$1"
    echo "$line" | grep -oE '\[([0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2})\]' | tr -d '[]'
}

# Extract log level from log line
extract_level() {
    local line="$1"
    echo "$line" | grep -oE '\[(INFO|WARN|ERROR|DEBUG)\]' | tr -d '[]'
}

# Extract message from log line
extract_message() {
    local line="$1"
    echo "$line" | sed -E 's/^\[[^]]*\] \[[^]]*\] //'
}

# Determine monitor type from filename or content
detect_monitor_type() {
    local filename="$1"
    case "$filename" in
        *cpu*) echo "cpu" ;;
        *ram*|*memory*) echo "ram" ;;
        *disk*) echo "disk" ;;
        *network*) echo "network" ;;
        *forensic*) echo "forensic" ;;
        *) echo "system" ;;
    esac
}

# Parse CPU-specific metrics
parse_cpu_metrics() {
    local message="$1"
    local json_obj="$2"
    
    if echo "$message" | grep -q "HIGH CPU USAGE:"; then
        local cpu_usage=$(echo "$message" | grep -oE '[0-9]+\.?[0-9]*%' | head -1 | tr -d '%')
        local threshold=$(echo "$message" | grep -oE 'Threshold: [0-9]+%' | grep -oE '[0-9]+')
        
        echo "$json_obj" | jq --arg cpu "$cpu_usage" --arg thresh "$threshold" '
            .metrics.cpu_usage = ($cpu | tonumber) |
            .metrics.threshold = ($thresh | tonumber) |
            .alert_triggered = true
        '
    else
        echo "$json_obj"
    fi
}

# Parse RAM-specific metrics
parse_ram_metrics() {
    local message="$1"
    local json_obj="$2"
    
    if echo "$message" | grep -q "HIGH RAM USAGE:"; then
        local ram_usage=$(echo "$message" | grep -oE '[0-9]+\.?[0-9]*%' | head -1 | tr -d '%')
        local threshold=$(echo "$message" | grep -oE 'Threshold: [0-9]+%' | grep -oE '[0-9]+')
        
        echo "$json_obj" | jq --arg ram "$ram_usage" --arg thresh "$threshold" '
            .metrics.ram_usage = ($ram | tonumber) |
            .metrics.threshold = ($thresh | tonumber) |
            .alert_triggered = true
        '
    else
        echo "$json_obj"
    fi
}

# Parse network-specific metrics
parse_network_metrics() {
    local message="$1"
    local json_obj="$2"
    
    if echo "$message" | grep -q "HIGH NETWORK USAGE:"; then
        local interface=$(echo "$message" | grep -oE '[a-zA-Z0-9]+' | head -1)
        local rx_mbps=$(echo "$message" | grep -oE 'RX: [0-9]+\.?[0-9]*Mbps' | grep -oE '[0-9]+\.?[0-9]*')
        local tx_mbps=$(echo "$message" | grep -oE 'TX: [0-9]+\.?[0-9]*Mbps' | grep -oE '[0-9]+\.?[0-9]*')
        local threshold=$(echo "$message" | grep -oE 'Threshold: [0-9]+Mbps' | grep -oE '[0-9]+')
        
        echo "$json_obj" | jq --arg iface "$interface" --arg rx "$rx_mbps" --arg tx "$tx_mbps" --arg thresh "$threshold" '
            .metrics.interface = $iface |
            .metrics.rx_mbps = ($rx | tonumber) |
            .metrics.tx_mbps = ($tx | tonumber) |
            .metrics.threshold_mbps = ($thresh | tonumber) |
            .alert_triggered = true
        '
    else
        echo "$json_obj"
    fi
}

# Parse disk-specific metrics
parse_disk_metrics() {
    local message="$1"
    local json_obj="$2"
    
    if echo "$message" | grep -q "HIGH DISK USAGE:"; then
        local usage=$(echo "$message" | grep -oE '[0-9]+%' | head -1 | tr -d '%')
        local partition=$(echo "$message" | grep -oE 'on [/a-zA-Z0-9_-]+' | cut -d' ' -f2)
        local threshold=$(echo "$message" | grep -oE 'Threshold: [0-9]+%' | grep -oE '[0-9]+')
        
        echo "$json_obj" | jq --arg usage "$usage" --arg part "$partition" --arg thresh "$threshold" '
            .metrics.disk_usage = ($usage | tonumber) |
            .metrics.partition = $part |
            .metrics.threshold = ($thresh | tonumber) |
            .alert_triggered = true
        '
    else
        echo "$json_obj"
    fi
}

# Parse process information
parse_process_info() {
    local message="$1"
    local json_obj="$2"
    
    if echo "$message" | grep -q "PROCESS:"; then
        local process_line=$(echo "$message" | sed 's/PROCESS: //')
        local pid=$(echo "$process_line" | awk '{print $1}')
        local ppid=$(echo "$process_line" | awk '{print $2}')
        local cpu=$(echo "$process_line" | awk '{print $(NF-1)}')
        local mem=$(echo "$process_line" | awk '{print $NF}')
        local cmd=$(echo "$process_line" | awk '{for(i=3;i<=NF-2;i++) printf "%s ", $i; print ""}' | sed 's/[[:space:]]*$//')
        
        echo "$json_obj" | jq --arg pid "$pid" --arg ppid "$ppid" --arg cmd "$cmd" --arg cpu "$cpu" --arg mem "$mem" '
            .processes += [{
                "pid": ($pid | tonumber),
                "ppid": ($ppid | tonumber),
                "command": $cmd,
                "cpu_percent": ($cpu | tonumber),
                "memory_percent": ($mem | tonumber)
            }]
        '
    else
        echo "$json_obj"
    fi
}

# Parse system context information
parse_system_context() {
    local message="$1"
    local json_obj="$2"
    
    if echo "$message" | grep -q "Hostname:"; then
        local hostname=$(echo "$message" | grep -oE 'Hostname: [a-zA-Z0-9._-]+' | cut -d' ' -f2)
        local uptime=$(echo "$message" | grep -oE 'Uptime: [^|]+' | cut -d' ' -f2-)
        local load_avg=$(echo "$message" | grep -oE 'Load Average:[^|]*' | cut -d':' -f2)
        
        echo "$json_obj" | jq --arg host "$hostname" --arg up "$uptime" --arg load "$load_avg" '
            .system_context.hostname = $host |
            .system_context.uptime = ($up | ltrimstr(" ") | rtrimstr(" ")) |
            .system_context.load_average = ($load | ltrimstr(" ") | rtrimstr(" "))
        '
    else
        echo "$json_obj"
    fi
}

# Convert a single log file to JSON
convert_log_file() {
    local input_file="$1"
    local output_file="$2"
    
    if [[ ! -f "$input_file" ]]; then
        log_message "ERROR" "Input file not found: $input_file"
        return 1
    fi
    
    log_message "INFO" "Converting: $(basename "$input_file") -> $(basename "$output_file")"
    
    local monitor_type=$(detect_monitor_type "$(basename "$input_file")")
    local hostname=$(hostname)
    local json_array="[]"
    local current_entry=""
    local entry_timestamp=""
    local entry_level=""
    
    while IFS= read -r line || [[ -n "$line" ]]; do
        # Skip empty lines
        [[ -z "$line" ]] && continue
        
        local timestamp=$(extract_timestamp "$line")
        local level=$(extract_level "$line")
        local message=$(extract_message "$line")
        
        # If this is a new log entry (has timestamp and level)
        if [[ -n "$timestamp" ]] && [[ -n "$level" ]]; then
            # Save previous entry if exists
            if [[ -n "$current_entry" ]]; then
                json_array=$(echo "$json_array" | jq --argjson entry "$current_entry" '. += [$entry]')
            fi
            
            # Start new entry
            current_entry=$(jq -n \
                --arg ts "$timestamp" \
                --arg lvl "$level" \
                --arg msg "$message" \
                --arg type "$monitor_type" \
                --arg host "$hostname" \
                '{
                    "timestamp": $ts,
                    "level": $lvl,
                    "message": $msg,
                    "monitor_type": $type,
                    "hostname": $host,
                    "alert_triggered": false,
                    "metrics": {},
                    "processes": [],
                    "system_context": {}
                }')
            
            entry_timestamp="$timestamp"
            entry_level="$level"
            
            # Parse metrics based on monitor type
            case "$monitor_type" in
                "cpu") current_entry=$(parse_cpu_metrics "$message" "$current_entry") ;;
                "ram") current_entry=$(parse_ram_metrics "$message" "$current_entry") ;;
                "network") current_entry=$(parse_network_metrics "$message" "$current_entry") ;;
                "disk") current_entry=$(parse_disk_metrics "$message" "$current_entry") ;;
            esac
            
            # Parse common information
            current_entry=$(parse_system_context "$message" "$current_entry")
            current_entry=$(parse_process_info "$message" "$current_entry")
        else
            # This is a continuation line, add to current entry
            if [[ -n "$current_entry" ]]; then
                current_entry=$(parse_process_info "$line" "$current_entry")
                current_entry=$(parse_system_context "$line" "$current_entry")
            fi
        fi
        
    done < "$input_file"
    
    # Save the last entry
    if [[ -n "$current_entry" ]]; then
        json_array=$(echo "$json_array" | jq --argjson entry "$current_entry" '. += [$entry]')
    fi
    
    # Add metadata to the JSON
    local final_json=$(jq -n \
        --argjson data "$json_array" \
        --arg file "$(basename "$input_file")" \
        --arg converted "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
        --arg version "$VERSION" \
        '{
            "nagix_log_data": {
                "metadata": {
                    "source_file": $file,
                    "converted_at": $converted,
                    "converter_version": $version,
                    "total_entries": ($data | length)
                },
                "entries": $data
            }
        }')
    
    echo "$final_json" | jq '.' > "$output_file"
    log_message "INFO" "Converted $(echo "$json_array" | jq length) log entries"
}

# Convert all log files in directory
convert_all_logs() {
    local input_dir="${1:-$INPUT_DIR}"
    local output_dir="${2:-$OUTPUT_DIR}"
    
    log_message "INFO" "Converting all logs from $input_dir to $output_dir"
    
    local converted_count=0
    
    for log_file in "$input_dir"/*.log; do
        if [[ -f "$log_file" ]]; then
            local base_name=$(basename "$log_file" .log)
            local output_file="$output_dir/${base_name}.json"
            
            convert_log_file "$log_file" "$output_file"
            if [[ $? -eq 0 ]]; then
                ((converted_count++))
            fi
        fi
    done
    
    log_message "INFO" "Conversion complete. Processed $converted_count files."
}

# Create Zabbix-compatible discovery rule JSON
create_zabbix_discovery() {
    local output_file="$OUTPUT_DIR/zabbix_discovery.json"
    
    log_message "INFO" "Creating Zabbix discovery rule data"
    
    local discovery_data='{"data":[]}'
    
    for json_file in "$OUTPUT_DIR"/*.json; do
        if [[ -f "$json_file" ]] && [[ "$(basename "$json_file")" != "zabbix_discovery.json" ]]; then
            local monitor_type=$(jq -r '.nagix_log_data.entries[0].monitor_type // "unknown"' "$json_file" 2>/dev/null)
            local hostname=$(jq -r '.nagix_log_data.entries[0].hostname // "unknown"' "$json_file" 2>/dev/null)
            local file_name=$(basename "$json_file" .json)
            
            discovery_data=$(echo "$discovery_data" | jq --arg type "$monitor_type" --arg host "$hostname" --arg file "$file_name" '
                .data += [{
                    "{#MONITOR_TYPE}": $type,
                    "{#HOSTNAME}": $host,
                    "{#LOG_FILE}": $file
                }]
            ')
        fi
    done
    
    echo "$discovery_data" | jq '.' > "$output_file"
    log_message "INFO" "Zabbix discovery data saved to: $output_file"
}

# Show usage information
usage() {
    cat << EOF
NAGIX Log Converter v$VERSION
Converts NAGIX monitor logs from TXT to JSON for Zabbix consumption

Usage: $0 [OPTIONS] [COMMAND]

Commands:
    convert [input_dir] [output_dir]    Convert all logs (default: $INPUT_DIR -> $OUTPUT_DIR)
    single <input_file> <output_file>   Convert single file
    discovery                           Create Zabbix discovery rule data
    clean                              Clean temporary files
    help                               Show this help

Options:
    -v                                 Verbose output
    -q                                 Quiet mode

Examples:
    $0 convert                                          # Convert all logs with defaults
    $0 single /var/log/cpu_monitor.log output.json    # Convert single file
    $0 discovery                                       # Create Zabbix discovery data

Output JSON Structure:
{
    "nagix_log_data": {
        "metadata": {
            "source_file": "cpu_monitor.log",
            "converted_at": "2025-01-10T10:30:00Z",
            "total_entries": 25
        },
        "entries": [
            {
                "timestamp": "2025-01-10 10:21:33",
                "level": "WARN",
                "message": "HIGH CPU USAGE: 85.2%",
                "monitor_type": "cpu",
                "hostname": "server01",
                "alert_triggered": true,
                "metrics": {
                    "cpu_usage": 85.2,
                    "threshold": 80
                },
                "processes": [
                    {
                        "pid": 1234,
                        "command": "/usr/bin/some-process",
                        "cpu_percent": 45.2,
                        "memory_percent": 10.5
                    }
                ],
                "system_context": {
                    "hostname": "server01",
                    "uptime": "5 days, 10:30",
                    "load_average": "2.45, 2.30, 2.10"
                }
            }
        ]
    }
}

EOF
}

# Main function
main() {
    local command="${1:-convert}"
    
    case "$command" in
        "convert")
            init_directories
            convert_all_logs "$2" "$3"
            create_zabbix_discovery
            ;;
        "single")
            if [[ -z "$2" ]] || [[ -z "$3" ]]; then
                log_message "ERROR" "Single conversion requires input and output file paths"
                exit 1
            fi
            init_directories
            convert_log_file "$2" "$3"
            ;;
        "discovery")
            init_directories
            create_zabbix_discovery
            ;;
        "clean")
            rm -rf "$TEMP_DIR"
            log_message "INFO" "Cleaned temporary files"
            ;;
        "help"|"-h"|"--help")
            usage
            ;;
        *)
            log_message "ERROR" "Unknown command: $command"
            usage
            exit 1
            ;;
    esac
}

# Ensure jq is available
if ! command -v jq >/dev/null 2>&1; then
    log_message "ERROR" "jq is required but not installed. Please install jq first."
    echo "Ubuntu/Debian: sudo apt-get install jq"
    echo "RHEL/CentOS: sudo yum install jq"
    exit 1
fi

# Run main function
main "$@"