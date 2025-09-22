# NAGIX Monitoring System - Deployment Ready

## Overview
Complete monitoring system for Linux VMs with dual logging:
- **Main logs**: Full history in `/var/log/nagix-logs/`
- **Zabbix logs**: Latest + Peak entries in `/var/log/zabbix/`

## File Structure
```
monitor-deployment-ready/
├── cpu_monitor.sh           # CPU monitoring script
├── ram_monitor.sh           # RAM monitoring script  
├── disk_monitor.sh          # Disk monitoring script
├── network_monitor.sh       # Network monitoring script
├── nagix_service_manager.sh # Service deployment manager
├── nagix-monitor-template.service    # Systemd service template
├── nagix-forensic-template.service   # Forensic mode template
├── nagix-scheduled-monitor.service   # Scheduled monitoring template
├── nagix-scheduled-monitor.timer     # Timer for scheduled monitoring
└── README.md               # This file
```

## Installation Steps

### 1. Copy Files to Target Server
```bash
# Copy all files to script directory
sudo mkdir -p /root/bin/nagix-scripts
sudo cp *.sh /root/bin/nagix-scripts/
sudo cp *.service *.timer /root/bin/nagix-scripts/
sudo chmod +x /root/bin/nagix-scripts/*.sh

# Create log directories
sudo mkdir -p /var/log/nagix-logs /var/log/zabbix
```

### 2. Deploy Services
```bash
# Deploy continuous monitoring services
sudo /root/bin/nagix-scripts/nagix_service_manager.sh deploy all continuous

# Check service status
sudo /root/bin/nagix-scripts/nagix_service_manager.sh status
```

### 3. Start Services
```bash
# Start all continuous monitoring services
sudo systemctl start nagix-continuous-cpu
sudo systemctl start nagix-continuous-ram  
sudo systemctl start nagix-continuous-disk
sudo systemctl start nagix-continuous-network
```

## Configuration

### Default Thresholds
- **CPU**: 85% usage
- **RAM**: 85% usage  
- **Disk Usage**: 85% usage
- **Disk I/O**: 80% utilization

### Log Files
- **Main Logs**: `/var/log/nagix-logs/{monitor}_monitor.log`
- **Zabbix Logs**: `/var/log/zabbix/zabbix_{monitor}.log`

### Zabbix Integration
Configure Zabbix to read from:
- `/var/log/zabbix/zabbix_cpu.log`
- `/var/log/zabbix/zabbix_ram.log`  
- `/var/log/zabbix/zabbix_disk.log`

## Service Management Commands

```bash
# Deploy specific service
sudo nagix_service_manager.sh deploy cpu continuous

# Check all service status  
sudo nagix_service_manager.sh status

# Configure resource limits
sudo nagix_service_manager.sh resources nagix-continuous-cpu 3 30

# Trigger forensic analysis
sudo nagix_service_manager.sh forensic cpu 300
```

## Monitoring Features

### Dual Logging
- **Main Log**: Complete historical data with full process details
- **Zabbix Log**: Clean format with LATEST and PEAK entries

### Resource Safety
- CPU quota: 5% max per service
- Memory limit: 50MB max per service
- I/O priority: Low (weight 10)

### Security
- Restricted capabilities
- Protected system areas
- Private temp directories
- No new privileges

## Troubleshooting

### Check Service Logs
```bash
sudo journalctl -u nagix-continuous-cpu -f
```

### Verify Log Creation
```bash
ls -la /var/log/nagix-logs/
ls -la /var/log/zabbix/
```

### Manual Script Testing
```bash
sudo /root/bin/nagix-scripts/cpu_monitor.sh -i 10 -t 50
```