# NAGIX Production Monitoring Guide

## 🎯 **Recommended Architecture: Hybrid Monitoring Approach**

This guide provides production-safe best practices for deploying NAGIX monitoring scripts alongside existing monitoring systems like Zabbix.

---

## 📋 **Monitoring Strategy Overview**

### ❌ **What NOT to do:**
- **Continuous Parallel Monitoring**: Running all scripts 24/7 alongside Zabbix
- **Uncontrolled Resource Usage**: Scripts without CPU/memory limits
- **Redundant Logging**: Duplicate monitoring creating log bloat
- **Always-On Services**: Permanent services consuming resources

### ✅ **Recommended Approach:**

#### **1. On-Demand Forensic Analysis** (Primary)
```bash
# Triggered by Zabbix alerts for deep-dive analysis
./zabbix_forensic_trigger.sh cpu disaster 600
```
- **When**: Zabbix detects critical issues
- **Duration**: 5-15 minutes of intensive monitoring
- **Purpose**: Forensic evidence collection during incidents
- **Resource Impact**: Temporary, controlled

#### **2. Scheduled Deep Analysis** (Secondary)
```bash
# Weekly system health reports
systemctl enable nagix-scheduled-monitor.timer
```
- **When**: Low-activity periods (e.g., Sunday 2 AM)
- **Duration**: 30-60 minutes monthly
- **Purpose**: Proactive health assessment
- **Resource Impact**: Minimal, scheduled

#### **3. Manual Troubleshooting** (As-needed)
```bash
# Interactive problem diagnosis
./cpu_monitor.sh -f 300 -i 10 -t 50
```
- **When**: Engineer-initiated troubleshooting
- **Duration**: Administrator-controlled
- **Purpose**: Real-time problem diagnosis
- **Resource Impact**: Controlled by admin

---

## 🏗️ **Production Deployment Options**

### **Option A: Forensic-Only (Recommended for Most Clients)**

```bash
# Deploy forensic services (dormant until triggered)
./nagix_service_manager.sh deploy all forensic

# Configure Zabbix to trigger forensics on alerts
# Add to Zabbix action: /root/bin/nagix-scripts/zabbix_forensic_trigger.sh
```

**Benefits:**
- Zero resource overhead when not triggered
- Complements existing Zabbix monitoring
- Provides detailed incident analysis
- Production-safe resource limits

### **Option B: Scheduled Analysis Only**

```bash
# Deploy weekly system analysis
./nagix_service_manager.sh deploy all scheduled
systemctl enable nagix-scheduled-monitor.timer
```

**Benefits:**
- Proactive health monitoring
- Minimal resource impact
- Historical trend analysis
- Non-intrusive operation

### **Option C: Light Continuous Monitoring (High-Risk Environments)**

```bash
# Only for critical systems requiring constant monitoring
./nagix_service_manager.sh deploy cpu continuous
./nagix_service_manager.sh resources nagix-continuous-cpu 2 25
```

**Use Cases:**
- Systems without existing monitoring
- Critical infrastructure requiring redundant monitoring
- Development/testing environments

---

## 🛡️ **Production Safety Features**

### **Resource Limits (Systemd)**
```ini
CPUQuota=5%           # Maximum CPU usage
MemoryMax=50M         # Memory limit
TasksMax=10           # Process limit
IOWeight=10           # Low I/O priority
```

### **Security Restrictions**
```ini
NoNewPrivileges=yes
ProtectSystem=strict
PrivateTmp=yes
CapabilityBoundingSet=CAP_DAC_OVERRIDE CAP_FOWNER CAP_SYS_PTRACE
```

### **Auto-Termination**
```bash
# Forensic mode auto-terminates after duration
./cpu_monitor.sh -f 300  # Stops after 5 minutes
```

---

## 🔧 **Configuration Examples**

### **Zabbix Integration Setup**

1. **Create Zabbix Action:**
   ```
   Trigger: CPU usage > 90% for 5 minutes
   Action: Execute /root/bin/nagix-scripts/zabbix_forensic_trigger.sh cpu disaster 600
   ```

2. **Alert Thresholds Alignment:**
   ```bash
   # Match NAGIX thresholds to Zabbix alerts
   Zabbix CPU Warning: 80%    → NAGIX Threshold: 75%
   Zabbix Memory Critical: 90% → NAGIX Threshold: 85%
   ```

### **Resource Allocation by Environment**

#### **Production Servers (Conservative)**
```bash
CPU Quota: 2-5%
Memory Limit: 25-50M
I/O Weight: 10 (lowest)
Execution Window: Off-hours only
```

#### **Development/Testing (Relaxed)**
```bash
CPU Quota: 10-15%
Memory Limit: 100M
I/O Weight: 100 (normal)
Execution Window: Anytime
```

---

## 📊 **Monitoring Comparison Matrix**

| Aspect | Zabbix (Primary) | NAGIX Continuous | NAGIX Forensic | NAGIX Scheduled |
|--------|------------------|------------------|----------------|-----------------|
| Resource Usage | Low | **Medium** | **Low** (triggered) | **Low** (weekly) |
| Data Granularity | Standard | High | **Very High** | High |
| Alerting | Excellent | Basic | **Incident-focused** | **Trend Analysis** |
| Historical Data | Excellent | Limited | **Incident Records** | **Monthly Reports** |
| Production Impact | Minimal | **Moderate** | **Minimal** | **Minimal** |

---

## 🚀 **Deployment Workflow**

### **Phase 1: Forensic Setup (Week 1)**
```bash
1. Deploy NAGIX scripts to /root/bin/nagix-scripts/
2. Deploy forensic services: ./nagix_service_manager.sh deploy all forensic
3. Configure Zabbix trigger integration
4. Test forensic activation on development system
```

### **Phase 2: Scheduled Analysis (Week 2)**
```bash
1. Deploy scheduled services: ./nagix_service_manager.sh deploy all scheduled  
2. Configure timer for low-activity periods
3. Enable weekly system analysis
4. Review initial reports
```

### **Phase 3: Optimization (Ongoing)**
```bash
1. Adjust thresholds based on baseline data
2. Fine-tune resource limits per system
3. Optimize alert correlation between Zabbix and NAGIX
4. Regular review of forensic findings
```

---

## 🎛️ **Service Management Commands**

```bash
# Deploy forensic services
./nagix_service_manager.sh deploy all forensic

# Check service status
./nagix_service_manager.sh status

# Trigger forensic analysis
./nagix_service_manager.sh forensic cpu 300

# Adjust resources
./nagix_service_manager.sh resources nagix-forensic-cpu 10 75

# Manual monitoring
./cpu_monitor.sh -f 600 -i 15 -t 70
```

---

## 📈 **Expected Benefits**

### **Immediate (Week 1-2)**
- Forensic capabilities for incident analysis
- No additional resource overhead
- Enhanced troubleshooting data

### **Short-term (Month 1-3)**  
- Improved MTTR for critical incidents
- Historical trend analysis
- Proactive issue identification

### **Long-term (3+ Months)**
- Reduced system downtime
- Performance optimization insights
- Comprehensive monitoring coverage

---

## ⚠️ **Important Warnings**

### **Never Do:**
- Run all monitors continuously on production without resource limits
- Deploy without testing resource impact first
- Skip Zabbix integration - use NAGIX as complement, not replacement
- Ignore log rotation and disk space management

### **Always Do:**
- Test on development systems first  
- Monitor resource consumption
- Align thresholds with existing alerting
- Regular review and optimization

---

## 🆘 **Troubleshooting**

### **High Resource Usage:**
```bash
# Check current resource usage
systemctl show nagix-continuous-cpu | grep -E "(CPU|Memory)"

# Reduce resource allocation
./nagix_service_manager.sh resources nagix-continuous-cpu 2 25

# Switch to forensic-only mode
systemctl stop nagix-continuous-cpu
systemctl disable nagix-continuous-cpu
```

### **Log Management:**
```bash
# Check log sizes
du -sh /var/log/nagix-logs/

# Rotate logs manually
journalctl --vacuum-time=7d
find /var/log/nagix-logs/ -name "*.log" -mtime +7 -delete
```

---

## 📞 **Support and Maintenance**

### **Regular Maintenance Tasks:**
- Monthly log cleanup
- Quarterly threshold review  
- Bi-annual resource optimization
- Annual architecture review

### **Monitoring Health:**
- Service status checks
- Resource utilization trends
- Alert correlation accuracy
- Forensic analysis effectiveness

---

**Remember**: NAGIX monitoring scripts are designed to complement, not replace, your existing monitoring infrastructure. Use them strategically for enhanced visibility during critical incidents and periodic deep analysis.