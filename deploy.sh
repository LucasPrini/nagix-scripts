#!/bin/bash

# NAGIX Monitor Deployment Script
# Quickly deploy or update monitoring system

set -e

SCRIPT_DIR="/root/bin/nagix-scripts"
LOG_DIR="/var/log/nagix-logs"
ZABBIX_LOG_DIR="/var/log/zabbix"

echo "🚀 NAGIX Monitor Deployment Script"
echo "=================================="

# Check if running as root
if [[ $EUID -ne 0 ]]; then
    echo "❌ This script must be run as root"
    exit 1
fi

# Create directories
echo "📁 Creating directories..."
mkdir -p "$SCRIPT_DIR" "$LOG_DIR" "$ZABBIX_LOG_DIR"

# Stop existing services
echo "🛑 Stopping existing services..."
systemctl stop nagix-continuous-cpu nagix-continuous-ram nagix-continuous-disk 2>/dev/null || true

# Copy scripts
echo "📋 Copying scripts..."
cp *.sh "$SCRIPT_DIR/"
chmod +x "$SCRIPT_DIR"/*.sh

# Copy service templates
echo "🔧 Copying service templates..."
cp *.service *.timer "$SCRIPT_DIR/" 2>/dev/null || true

# Deploy services
echo "⚙️  Deploying services..."
"$SCRIPT_DIR/nagix_service_manager.sh" deploy cpu continuous
"$SCRIPT_DIR/nagix_service_manager.sh" deploy ram continuous
"$SCRIPT_DIR/nagix_service_manager.sh" deploy disk continuous 2>/dev/null || true

# Start services
echo "▶️  Starting services..."
systemctl start nagix-continuous-cpu
systemctl start nagix-continuous-ram
systemctl start nagix-continuous-disk 2>/dev/null || true

# Show status
echo ""
echo "📊 Service Status:"
"$SCRIPT_DIR/nagix_service_manager.sh" status

echo ""
echo "✅ Deployment complete!"
echo "📝 Log locations:"
echo "   Main logs: $LOG_DIR/"
echo "   Zabbix logs: $ZABBIX_LOG_DIR/"
echo ""
echo "🔍 Monitor logs with:"
echo "   tail -f $LOG_DIR/cpu_monitor.log"
echo "   tail -f $ZABBIX_LOG_DIR/zabbix_cpu.log"