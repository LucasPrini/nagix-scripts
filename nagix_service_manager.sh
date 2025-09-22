#!/bin/bash

# NAGIX Service Manager
# Helps deploy and manage monitoring services with proper resource limits

SCRIPT_DIR="/root/bin/nagix-scripts"
SYSTEMD_DIR="/etc/systemd/system"
LOG_DIR="/var/log/nagix-logs"
ZABBIX_LOG_DIR="/var/log/zabbix"

# Available monitor types
MONITOR_TYPES=("cpu" "ram" "disk" "network")

# Color codes
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log_message() {
    local level="$1"
    local message="$2"
    case "$level" in
        "ERROR") echo -e "${RED}[ERROR] $message${NC}" ;;
        "WARN")  echo -e "${YELLOW}[WARN] $message${NC}" ;;
        "SUCCESS") echo -e "${GREEN}[SUCCESS] $message${NC}" ;;
        *) echo -e "${BLUE}[INFO] $message${NC}" ;;
    esac
}

check_requirements() {
    # Check if running as root
    if [[ $EUID -ne 0 ]]; then
        log_message "ERROR" "This script must be run as root"
        exit 1
    fi
    
    # Check if systemd is available
    if ! command -v systemctl >/dev/null 2>&1; then
        log_message "ERROR" "systemd is not available"
        exit 1
    fi
    
    # Create necessary directories
    mkdir -p "$LOG_DIR" "$ZABBIX_LOG_DIR" "$SCRIPT_DIR"
}

deploy_service() {
    local monitor_type="$1"
    local service_mode="$2"  # continuous, forensic, scheduled
    
    if [[ ! " ${MONITOR_TYPES[@]} " =~ " ${monitor_type} " ]]; then
        log_message "ERROR" "Invalid monitor type: $monitor_type"
        return 1
    fi
    
    local service_name="nagix-${service_mode}-${monitor_type}"
    local template_file=""
    
    case "$service_mode" in
        "continuous")
            template_file="nagix-monitor-template.service"
            ;;
        "forensic")
            template_file="nagix-forensic-template.service"
            ;;
        "scheduled")
            template_file="nagix-scheduled-monitor.service"
            ;;
        *)
            log_message "ERROR" "Invalid service mode: $service_mode"
            return 1
            ;;
    esac
    
    # Check if template exists
    if [[ ! -f "$SCRIPT_DIR/$template_file" ]]; then
        log_message "ERROR" "Template file not found: $template_file"
        return 1
    fi
    
    # Create service file from template
    sed "s/%i/$monitor_type/g" "$SCRIPT_DIR/$template_file" > "$SYSTEMD_DIR/${service_name}.service"
    
    # Deploy timer if scheduled mode
    if [[ "$service_mode" == "scheduled" ]]; then
        if [[ -f "$SCRIPT_DIR/nagix-scheduled-monitor.timer" ]]; then
            cp "$SCRIPT_DIR/nagix-scheduled-monitor.timer" "$SYSTEMD_DIR/${service_name}.timer"
        fi
    fi
    
    systemctl daemon-reload
    log_message "SUCCESS" "Deployed service: $service_name"
    
    # Enable continuous services by default
    if [[ "$service_mode" == "continuous" ]]; then
        systemctl enable "$service_name"
        log_message "INFO" "Enabled service: $service_name"
    fi
}

# Function to deploy all monitoring services
deploy_all_services() {
    local service_mode="$1"
    
    log_message "INFO" "Deploying all $service_mode monitoring services..."
    
    for monitor in "${MONITOR_TYPES[@]}"; do
        deploy_service "$monitor" "$service_mode"
    done
    
    log_message "SUCCESS" "All $service_mode services deployed"
}

# Function to manage service resources
configure_resources() {
    local service_name="$1"
    local cpu_quota="$2"
    local memory_max="$3"
    
    local service_file="$SYSTEMD_DIR/${service_name}.service"
    
    if [[ ! -f "$service_file" ]]; then
        log_message "ERROR" "Service file not found: $service_file"
        return 1
    fi
    
    # Update resource limits
    sed -i "s/CPUQuota=.*/CPUQuota=${cpu_quota}%/" "$service_file"
    sed -i "s/MemoryMax=.*/MemoryMax=${memory_max}M/" "$service_file"
    
    systemctl daemon-reload
    log_message "SUCCESS" "Updated resources for $service_name: CPU=${cpu_quota}%, Memory=${memory_max}M"
}

# Function to show service status
show_status() {
    echo -e "${BLUE}NAGIX Monitoring Services Status:${NC}"
    echo "================================="
    
    for service_file in "$SYSTEMD_DIR"/nagix-*.service; do
        if [[ -f "$service_file" ]]; then
            local service_name=$(basename "$service_file" .service)
            local status=$(systemctl is-active "$service_name" 2>/dev/null || echo "inactive")
            local enabled=$(systemctl is-enabled "$service_name" 2>/dev/null || echo "disabled")
            
            case "$status" in
                "active") echo -e "$service_name: ${GREEN}$status${NC} ($enabled)" ;;
                "inactive") echo -e "$service_name: ${YELLOW}$status${NC} ($enabled)" ;;
                *) echo -e "$service_name: ${RED}$status${NC} ($enabled)" ;;
            esac
        fi
    done
}

# Function to trigger forensic analysis
trigger_forensic() {
    local monitor_type="$1"
    local duration="${2:-600}"
    
    if [[ ! " ${MONITOR_TYPES[@]} " =~ " ${monitor_type} " ]]; then
        log_message "ERROR" "Invalid monitor type: $monitor_type"
        return 1
    fi
    
    local service_name="nagix-forensic-${monitor_type}"
    
    log_message "INFO" "Triggering forensic analysis for $monitor_type (${duration}s)..."
    
    # Update service with custom duration
    local service_file="$SYSTEMD_DIR/${service_name}.service"
    if [[ -f "$service_file" ]]; then
        sed -i "s/-f [0-9]*/-f $duration/" "$service_file"
        systemctl daemon-reload
    fi
    
    systemctl start "$service_name"
    log_message "SUCCESS" "Forensic analysis started for $monitor_type"
}

# Usage function
usage() {
    cat << EOF
NAGIX Service Manager - Deploy and manage monitoring services

Usage: $0 <command> [options]

Commands:
    deploy <type> <mode>        Deploy specific service
                                types: cpu, ram, disk, network, all
                                modes: continuous, forensic, scheduled
    
    status                      Show all service status
    
    forensic <type> [duration]  Trigger forensic analysis
                                duration in seconds (default: 600)
    
    resources <service> <cpu%> <memory_mb>
                                Configure resource limits
    
    help                        Show this help

Examples:
    $0 deploy cpu continuous    # Deploy continuous CPU monitoring
    $0 deploy all forensic      # Deploy all forensic services
    $0 status                   # Show service status
    $0 forensic cpu 300         # Run CPU forensics for 5 minutes
    $0 resources nagix-continuous-cpu 3 30

EOF
}

# Main script logic
case "${1:-}" in
    "deploy")
        check_requirements
        if [[ "$2" == "all" ]]; then
            deploy_all_services "$3"
        else
            deploy_service "$2" "$3"
        fi
        ;;
    "status")
        show_status
        ;;
    "forensic")
        check_requirements
        trigger_forensic "$2" "$3"
        ;;
    "resources")
        check_requirements
        configure_resources "$2" "$3" "$4"
        ;;
    "help"|"-h"|"")
        usage
        ;;
    *)
        log_message "ERROR" "Unknown command: $1"
        usage
        exit 1
        ;;
esac