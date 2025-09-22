#!/bin/bash

################################################################################
# NAGIX System Configuration Automation Script (NSCA)
# Version: 1.3.0
# Purpose: Automate Linux server deployment and configuration
# Author: NAGIX Team
################################################################################

SCRIPT_VERSION="1.3.0"
SCRIPT_NAME="NSCA - NAGIX System Configuration Automation"

# Color codes
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
PURPLE='\033[0;35m'
CYAN='\033[0;36m'
WHITE='\033[1;37m'
NC='\033[0m'

# Global configuration
ADMIN_USER="nagix"
SCRIPTS_DIR="/root/bin/nagix-scripts"
LOGS_DIR="/var/log/nagix-logs"
CONFIG_BACKUP_DIR="/root/nagix-backups"
GITHUB_REPO="https://github.com/LucasPrini/nagix-scripts.git"
LOG_FILE="${LOGS_DIR}/nsca_$(date +%Y%m%d_%H%M%S).log"

# Service configuration
SERVICES_DIR="/etc/systemd/system"
NAGIX_SERVICE_PREFIX="nagix-"

# Distribution variables
DISTRO=""
VERSION=""
PACKAGE_MANAGER=""
NETWORK_MANAGER=""
FIREWALL_SERVICE=""
SELINUX_AVAILABLE="false"

################################################################################
# LOGGING FUNCTIONS
################################################################################

init_logging() {
    mkdir -p "$LOGS_DIR" 2>/dev/null
    {
        echo "=================================="
        echo "$SCRIPT_NAME v$SCRIPT_VERSION"
        echo "Execution started: $(date)"
        echo "Executed by: $(whoami)"
        echo "Hostname: $(hostname)"
        echo "=================================="
    } > "$LOG_FILE"
    log_info "Logging initialized"
}

log_message() {
    local level="$1"
    local message="$2"
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    echo "[$timestamp] [$level] $message" >> "$LOG_FILE"
    
    case "$level" in
        "ERROR") echo -e "${RED}[ERROR]${NC} $message" >&2 ;;
        "WARN") echo -e "${YELLOW}[WARN]${NC} $message" ;;
        "INFO") echo -e "${GREEN}[INFO]${NC} $message" ;;
        "DEBUG") echo -e "${BLUE}[DEBUG]${NC} $message" ;;
        *) echo "$message" ;;
    esac
}

log_error() { log_message "ERROR" "$1"; }
log_warn() { log_message "WARN" "$1"; }
log_info() { log_message "INFO" "$1"; }
log_debug() { log_message "DEBUG" "$1"; }

################################################################################
# UTILITY FUNCTIONS
################################################################################

check_root() {
    if [[ $EUID -ne 0 ]]; then
        log_error "This script must be run as root"
        echo -e "${RED}Please run with sudo or as root user${NC}"
        exit 1
    fi
    log_info "Root privileges confirmed"
}

create_directories() {
    for dir in "$SCRIPTS_DIR" "$LOGS_DIR" "$CONFIG_BACKUP_DIR"; do
        if [[ ! -d "$dir" ]]; then
            mkdir -p "$dir"
            log_info "Created directory: $dir"
        else
            log_debug "Directory exists: $dir"
        fi
    done
}

backup_config() {
    local config_file="$1"
    local backup_name="$2"
    
    if [[ -f "$config_file" ]]; then
        cp "$config_file" "${CONFIG_BACKUP_DIR}/${backup_name}_$(date +%Y%m%d_%H%M%S).bak"
        log_info "Backed up $config_file"
    fi
}

command_exists() {
    command -v "$1" >/dev/null 2>&1
}

install_package() {
    local package="$1"
    
    case "$PACKAGE_MANAGER" in
        "apt")
            apt-get update -qq && apt-get install -y "$package"
            ;;
        "yum")
            yum install -y "$package"
            ;;
        "dnf")
            dnf install -y "$package"
            ;;
        *)
            log_error "Unknown package manager: $PACKAGE_MANAGER"
            return 1
            ;;
    esac
}

confirm_action() {
    local message="$1"
    echo -ne "${YELLOW}$message [y/N]: ${NC}"
    read -r response
    case "$response" in
        [yY]|[yY][eE][sS]) return 0 ;;
        *) return 1 ;;
    esac
}

################################################################################
# DISTRIBUTION DETECTION
################################################################################

detect_distribution() {
    log_info "Detecting Linux distribution..."
    
    if [[ -f /etc/os-release ]]; then
        source /etc/os-release
        DISTRO="$ID"
        VERSION="$VERSION_ID"
        log_info "Detected: $NAME $VERSION"
    elif [[ -f /etc/redhat-release ]]; then
        if grep -q "CentOS" /etc/redhat-release; then
            DISTRO="centos"
            VERSION=$(grep -oE '[0-9]+\.[0-9]+' /etc/redhat-release | head -1)
        elif grep -q "Red Hat" /etc/redhat-release; then
            DISTRO="rhel"
            VERSION=$(grep -oE '[0-9]+\.[0-9]+' /etc/redhat-release | head -1)
        fi
    elif [[ -f /etc/debian_version ]]; then
        DISTRO="debian"
        VERSION=$(cat /etc/debian_version)
    else
        log_error "Unable to detect Linux distribution"
        exit 1
    fi
    
    case "$DISTRO" in
        "ubuntu"|"debian")
            PACKAGE_MANAGER="apt"
            ;;
        "centos"|"rhel"|"ol"|"rocky")
            if command_exists dnf; then
                PACKAGE_MANAGER="dnf"
            else
                PACKAGE_MANAGER="yum"
            fi
            ;;
        *)
            log_error "Unsupported distribution: $DISTRO"
            exit 1
            ;;
    esac
    
    detect_network_manager
    detect_firewall_service
    
    log_info "Package manager: $PACKAGE_MANAGER"
    log_info "Network manager: $NETWORK_MANAGER"
    log_info "Firewall service: $FIREWALL_SERVICE"
}

detect_network_manager() {
    if command_exists netplan; then
        NETWORK_MANAGER="netplan"
    elif command_exists nmcli; then
        NETWORK_MANAGER="networkmanager"
    elif [[ -d /etc/sysconfig/network-scripts ]]; then
        NETWORK_MANAGER="network-scripts"
    elif [[ -f /etc/network/interfaces ]]; then
        NETWORK_MANAGER="interfaces"
    else
        NETWORK_MANAGER="unknown"
        log_warn "Could not detect network manager"
    fi
}

detect_firewall_service() {
    if command_exists firewalld || systemctl list-unit-files | grep -q firewalld; then
        FIREWALL_SERVICE="firewalld"
    elif command_exists ufw; then
        FIREWALL_SERVICE="ufw"
    elif command_exists iptables; then
        FIREWALL_SERVICE="iptables"
    else
        FIREWALL_SERVICE="none"
    fi
    
    if command_exists getenforce; then
        SELINUX_AVAILABLE="true"
    fi
}

################################################################################
# MENU SYSTEM
################################################################################

show_main_menu() {
    clear
    echo -e "${CYAN}=================================="
    echo -e "$SCRIPT_NAME"
    echo -e "Version: $SCRIPT_VERSION"
    echo -e "Detected: $DISTRO $VERSION"
    echo -e "==================================${NC}"
    echo ""
    echo -e "${WHITE}1.${NC} Full System Configuration"
    echo -e "${WHITE}2.${NC} Network Configuration"
    echo -e "${WHITE}3.${NC} User Management"
    echo -e "${WHITE}4.${NC} SSH Configuration"
    echo -e "${WHITE}5.${NC} Firewall Configuration"
    echo -e "${WHITE}6.${NC} Install Monitoring Tools"
    echo -e "${WHITE}7.${NC} Install Additional Tools"
    echo -e "${WHITE}8.${NC} Download NAGIX Scripts"
    echo -e "${WHITE}9.${NC} Manage NAGIX Scripts & Services"
    echo -e "${WHITE}10.${NC} System Information"
    echo -e "${WHITE}11.${NC} View Logs"
    echo -e "${WHITE}0.${NC} Exit"
    echo ""
}

################################################################################
# NAGIX SCRIPTS & SERVICES MANAGEMENT
################################################################################

manage_nagix_services() {
    log_info "Starting NAGIX scripts and services management"
    
    while true; do
        echo -e "${CYAN}===================================="
        echo -e "NAGIX Scripts & Services Management"
        echo -e "====================================${NC}"
        echo ""
        echo -e "${WHITE}1.${NC} List available scripts"
        echo -e "${WHITE}2.${NC} Run script manually"
        echo -e "${WHITE}3.${NC} Create service for script"
        echo -e "${WHITE}4.${NC} Manage services"
        echo -e "${WHITE}5.${NC} View service logs"
        echo -e "${WHITE}6.${NC} Remove service"
        echo -e "${WHITE}7.${NC} Update scripts from repository"
        echo -e "${WHITE}0.${NC} Return to main menu"
        echo ""
        
        echo -ne "${YELLOW}Enter your choice [0-7]: ${NC}"
        read -r service_choice
        
        case "$service_choice" in
            1) list_nagix_scripts ;;
            2) run_script_manually ;;
            3) create_script_service ;;
            4) manage_services_status ;;
            5) view_service_logs ;;
            6) remove_script_service ;;
            7) update_nagix_scripts ;;
            0) return ;;
            *) echo -e "${RED}Invalid option${NC}" ;;
        esac
    done
}

list_nagix_scripts() {
    echo -e "${BLUE}Available NAGIX Scripts:${NC}"
    echo "========================"
    
    if [[ ! -d "$SCRIPTS_DIR" ]]; then
        echo -e "${YELLOW}No scripts directory found. Download scripts first.${NC}"
        echo -ne "${YELLOW}Press Enter to continue...${NC}"
        read -r
        return
    fi
    
    for script in "$SCRIPTS_DIR"/*.sh; do
        if [[ -f "$script" ]]; then
            local script_name=$(basename "$script")
            local service_name="${NAGIX_SERVICE_PREFIX}${script_name%.*}"
            
            echo -ne "${WHITE}$script_name${NC}"
            
            if [[ -f "${SERVICES_DIR}/${service_name}.service" ]]; then
                if systemctl is-active --quiet "$service_name"; then
                    echo -e " ${GREEN}[Running]${NC}"
                else
                    echo -e " ${YELLOW}[Stopped]${NC}"
                fi
            else
                echo -e " ${CYAN}[No Service]${NC}"
            fi
        fi
    done
    
    echo -ne "${YELLOW}Press Enter to continue...${NC}"
    read -r
}

run_script_manually() {
    if [[ ! -d "$SCRIPTS_DIR" ]]; then
        echo -e "${YELLOW}Scripts directory not found.${NC}"
        return
    fi
    
    echo -e "${BLUE}Select script to run:${NC}"
    local i=1
    for script in "$SCRIPTS_DIR"/*.sh; do
        if [[ -f "$script" ]]; then
            echo "$i. $(basename "$script")"
            i=$((i + 1))
        fi
    done
    
    echo -ne "${YELLOW}Enter number: ${NC}"
    read -r script_num
    
    local j=1
    for script in "$SCRIPTS_DIR"/*.sh; do
        if [[ -f "$script" ]]; then
            if [[ $j -eq $script_num ]]; then
                chmod +x "$script"
                echo -e "${BLUE}Running $(basename "$script")...${NC}"
                bash "$script"
                break
            fi
            j=$((j + 1))
        fi
    done
    
    echo -ne "${YELLOW}Press Enter to continue...${NC}"
    read -r
}

create_script_service() {
    if [[ ! -d "$SCRIPTS_DIR" ]]; then
        echo -e "${YELLOW}Scripts directory not found.${NC}"
        return
    fi
    
    echo -e "${BLUE}Select script for service:${NC}"
    local i=1
    for script in "$SCRIPTS_DIR"/*.sh; do
        if [[ -f "$script" ]]; then
            echo "$i. $(basename "$script")"
            i=$((i + 1))
        fi
    done
    
    echo -ne "${YELLOW}Enter number: ${NC}"
    read -r script_num
    
    local j=1
    for script in "$SCRIPTS_DIR"/*.sh; do
        if [[ -f "$script" ]]; then
            if [[ $j -eq $script_num ]]; then
                local script_name=$(basename "$script" .sh)
                local service_name="${NAGIX_SERVICE_PREFIX}${script_name}"
                local log_file="${LOGS_DIR}/service-${script_name}.log"
                
                chmod +x "$script"
                
                cat > "${SERVICES_DIR}/${service_name}.service" << EOF
[Unit]
Description=NAGIX Script: $script_name
After=network.target

[Service]
Type=simple
ExecStart=/bin/bash $script
Restart=always
RestartSec=30
StandardOutput=append:$log_file
StandardError=append:$log_file
User=root

[Install]
WantedBy=multi-user.target
EOF
                
                systemctl daemon-reload
                systemctl enable "$service_name"
                
                if confirm_action "Start service now?"; then
                    systemctl start "$service_name"
                fi
                
                echo -e "${GREEN}Service created: $service_name${NC}"
                log_info "Created service: $service_name"
                break
            fi
            j=$((j + 1))
        fi
    done
    
    echo -ne "${YELLOW}Press Enter to continue...${NC}"
    read -r
}

manage_services_status() {
    echo -e "${BLUE}NAGIX Services:${NC}"
    
    for service in $(systemctl list-units --all --type=service | grep "$NAGIX_SERVICE_PREFIX" | awk '{print $1}'); do
        local status=$(systemctl is-active "$service")
        case "$status" in
            "active") echo -e "$service ${GREEN}[Active]${NC}" ;;
            *) echo -e "$service ${YELLOW}[Inactive]${NC}" ;;
        esac
    done
    
    echo ""
    echo "Commands: start <service>, stop <service>, restart <service>"
    echo -ne "${YELLOW}Enter command (or press Enter to return): ${NC}"
    read -r cmd service_name
    
    if [[ -n "$cmd" ]] && [[ -n "$service_name" ]]; then
        systemctl "$cmd" "$service_name"
    fi
}

view_service_logs() {
    echo -e "${BLUE}Service logs:${NC}"
    for log in "$LOGS_DIR"/service-*.log; do
        if [[ -f "$log" ]]; then
            echo "$(basename "$log")"
        fi
    done
    
    echo -ne "${YELLOW}Enter log name to view (or press Enter to return): ${NC}"
    read -r log_name
    
    if [[ -n "$log_name" ]] && [[ -f "$LOGS_DIR/$log_name" ]]; then
        tail -50 "$LOGS_DIR/$log_name"
    fi
    
    echo -ne "${YELLOW}Press Enter to continue...${NC}"
    read -r
}

remove_script_service() {
    echo -e "${BLUE}NAGIX Services:${NC}"
    
    for service in $(systemctl list-units --all --type=service | grep "$NAGIX_SERVICE_PREFIX" | awk '{print $1}' | sed 's/\.service$//'); do
        echo "$service"
    done
    
    echo -ne "${YELLOW}Enter service name to remove: ${NC}"
    read -r service_name
    
    if [[ -n "$service_name" ]]; then
        systemctl stop "$service_name" 2>/dev/null
        systemctl disable "$service_name" 2>/dev/null
        rm -f "${SERVICES_DIR}/${service_name}.service"
        systemctl daemon-reload
        echo -e "${GREEN}Service removed: $service_name${NC}"
        log_info "Removed service: $service_name"
    fi
    
    echo -ne "${YELLOW}Press Enter to continue...${NC}"
    read -r
}

update_nagix_scripts() {
    if [[ ! -d "$SCRIPTS_DIR" ]]; then
        echo -e "${YELLOW}Scripts directory not found.${NC}"
        return
    fi
    
    cd "$SCRIPTS_DIR" || return
    if [[ -d ".git" ]]; then
        echo -e "${BLUE}Updating scripts...${NC}"
        git pull origin main || git pull origin master
        chmod +x *.sh 2>/dev/null
        echo -e "${GREEN}Scripts updated!${NC}"
    else
        echo -e "${YELLOW}Not a git repository${NC}"
    fi
    cd - >/dev/null 2>&1
    
    echo -ne "${YELLOW}Press Enter to continue...${NC}"
    read -r
}

################################################################################
# OTHER FUNCTIONS (SIMPLIFIED)
################################################################################

configure_network() {
    echo -e "${BLUE}Network configuration not fully implemented in this version${NC}"
    echo -ne "${YELLOW}Press Enter to continue...${NC}"
    read -r
}

configure_users() {
    if ! id "$ADMIN_USER" >/dev/null 2>&1; then
        echo -ne "${YELLOW}Create user $ADMIN_USER? [y/N]: ${NC}"
        read -r response
        if [[ "$response" =~ ^[yY] ]]; then
            useradd -m -s /bin/bash "$ADMIN_USER"
            echo -ne "${YELLOW}Enter password for $ADMIN_USER: ${NC}"
            read -rs password
            echo
            echo "$ADMIN_USER:$password" | chpasswd
            usermod -aG sudo "$ADMIN_USER" 2>/dev/null || usermod -aG wheel "$ADMIN_USER"
            echo -e "${GREEN}User $ADMIN_USER created${NC}"
        fi
    else
        echo -e "${YELLOW}User $ADMIN_USER already exists${NC}"
    fi
    echo -ne "${YELLOW}Press Enter to continue...${NC}"
    read -r
}

configure_ssh() {
    backup_config "/etc/ssh/sshd_config" "sshd_config"
    sed -i 's/#*PermitRootLogin.*/PermitRootLogin no/' /etc/ssh/sshd_config
    systemctl restart sshd || systemctl restart ssh
    echo -e "${GREEN}SSH configured${NC}"
    echo -ne "${YELLOW}Press Enter to continue...${NC}"
    read -r
}

configure_firewall() {
    case "$FIREWALL_SERVICE" in
        "firewalld")
            systemctl enable --now firewalld
            firewall-cmd --permanent --add-service=ssh
            firewall-cmd --reload
            ;;
        "ufw")
            ufw --force enable
            ufw allow ssh
            ;;
    esac
    echo -e "${GREEN}Firewall configured${NC}"
    echo -ne "${YELLOW}Press Enter to continue...${NC}"
    read -r
}

install_monitoring_tools() {
    for tool in htop iotop nethogs ncdu tree bc sysstat; do
        if ! command_exists "$tool"; then
            install_package "$tool"
        fi
    done
    echo -e "${GREEN}Monitoring tools installed${NC}"
    echo -ne "${YELLOW}Press Enter to continue...${NC}"
    read -r
}

install_additional_tools() {
    for tool in git vim curl wget nano; do
        install_package "$tool"
    done
    echo -e "${GREEN}Additional tools installed${NC}"
    echo -ne "${YELLOW}Press Enter to continue...${NC}"
    read -r
}

download_nagix_scripts() {
    if ! command_exists git; then
        install_package git
    fi
    
    if [[ -d "$SCRIPTS_DIR" ]]; then
        if confirm_action "Scripts directory exists. Remove and re-download?"; then
            rm -rf "$SCRIPTS_DIR"
        else
            return
        fi
    fi
    
    git clone "$GITHUB_REPO" "$SCRIPTS_DIR"
    chmod +x "$SCRIPTS_DIR"/*.sh 2>/dev/null
    echo -e "${GREEN}Scripts downloaded${NC}"
    echo -ne "${YELLOW}Press Enter to continue...${NC}"
    read -r
}

show_system_info() {
    clear
    echo -e "${BLUE}System Information${NC}"
    echo "=================="
    echo "Distribution: $DISTRO $VERSION"
    echo "Kernel: $(uname -r)"
    echo "Hostname: $(hostname)"
    echo "Uptime: $(uptime -p 2>/dev/null || uptime)"
    echo ""
    free -h
    echo ""
    df -h
    echo ""
    echo -ne "${YELLOW}Press Enter to continue...${NC}"
    read -r
}

view_logs() {
    if [[ -f "$LOG_FILE" ]]; then
        less "$LOG_FILE"
    else
        echo "No log file found"
    fi
}

full_system_configuration() {
    echo -e "${BLUE}Starting full configuration...${NC}"
    configure_users
    configure_ssh
    configure_firewall
    install_monitoring_tools
    download_nagix_scripts
    echo -e "${GREEN}Configuration complete!${NC}"
    echo -ne "${YELLOW}Press Enter to continue...${NC}"
    read -r
}

################################################################################
# MAIN PROGRAM
################################################################################

main() {
    check_root
    init_logging
    detect_distribution
    create_directories
    
    while true; do
        show_main_menu
        echo -ne "${YELLOW}Enter your choice [0-11]: ${NC}"
        read -r choice
        
        case "$choice" in
            1) full_system_configuration ;;
            2) configure_network ;;
            3) configure_users ;;
            4) configure_ssh ;;
            5) configure_firewall ;;
            6) install_monitoring_tools ;;
            7) install_additional_tools ;;
            8) download_nagix_scripts ;;
            9) manage_nagix_services ;;
            10) show_system_info ;;
            11) view_logs ;;
            0) 
                echo -e "${GREEN}Thank you for using NSCA!${NC}"
                exit 0
                ;;
            *)
                echo -e "${RED}Invalid option${NC}"
                sleep 1
                ;;
        esac
    done
}

# Start the script
main "$@"
