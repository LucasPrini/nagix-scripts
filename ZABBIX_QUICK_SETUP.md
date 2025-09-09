# 🚀 NAGIX-Zabbix Quick Setup Reference

## ⚡ **5-Minute Integration Setup**

### **1. Prerequisites Check**
```bash
# On target servers - verify NAGIX deployment
ls -la /root/bin/nagix-scripts/zabbix_forensic_trigger.sh

# Verify Zabbix agent permissions
grep "EnableRemoteCommands" /etc/zabbix/zabbix_agentd.conf
```

### **2. Create Zabbix Actions (Copy-Paste Ready)**

#### **🔥 CPU Crisis Action**
```yaml
Configuration → Actions → Trigger actions → Create action

Name: NAGIX-CPU-Forensics
Conditions:
  ✓ Trigger = "*CPU*usage*>{$CPU.UTIL.CRIT}*"
  ✓ Host group = "Linux servers"
Operations:
  ✓ Send message: Users/User groups → Your admin group
  ✓ Remote command: Target = Current host
    Command: /root/bin/nagix-scripts/zabbix_forensic_trigger.sh cpu high 600
    Execute on: Zabbix agent
```

#### **🧠 Memory Crisis Action**  
```yaml
Name: NAGIX-Memory-Forensics
Conditions:
  ✓ Trigger = "*Memory*usage*>{$MEMORY.UTIL.MAX}*"
  ✓ Host group = "Linux servers"  
Operations:
  ✓ Remote command: Target = Current host
    Command: /root/bin/nagix-scripts/zabbix_forensic_trigger.sh ram high 600
```

#### **💥 System Disaster Action**
```yaml  
Name: NAGIX-Full-System-Forensics
Conditions:
  ✓ Trigger severity ≥ High
Operations:
  ✓ Remote command: Target = Current host
    Command: /root/bin/nagix-scripts/zabbix_forensic_trigger.sh system disaster 900
```

### **3. Test Integration**
```bash
# From Zabbix server/proxy
zabbix_get -s TARGET_SERVER_IP -k "system.run[/root/bin/nagix-scripts/zabbix_forensic_trigger.sh cpu test 60]"

# Expected output:
# "Forensic analysis completed. Check logs in: /var/log/nagix-logs"
```

### **4. Enhanced Alert Template**
```yaml
Administration → Media types → Email → Message templates → Problem

Subject: 🔬 FORENSIC ACTIVATED - {TRIGGER.NAME}

Message:
🚨 ALERT: {TRIGGER.NAME}
🖥️  Host: {HOST.NAME}
⚠️  Severity: {TRIGGER.SEVERITY}  
🕐 Time: {EVENT.DATE} {EVENT.TIME}

🔬 FORENSIC STATUS: ACTIVATED
⏱️  Analysis Duration: 10 minutes
📊 Evidence Location: /var/log/nagix-logs/
🔍 Forensic ID: forensic_{EVENT.ID}

📈 Current Values:
{ITEM.NAME1}: {ITEM.VALUE1}
{ITEM.NAME2}: {ITEM.VALUE2}

🎯 Forensic analysis will provide:
• Top resource-consuming processes
• System context during incident
• Network/disk activity patterns
• Memory usage breakdown

Report ready in 10 minutes at:
ssh root@{HOST.NAME} "ls -la /var/log/nagix-logs/forensic_*"
```

---

## 🎛️ **Command Reference**

### **Forensic Trigger Syntax**
```bash
/root/bin/nagix-scripts/zabbix_forensic_trigger.sh <TYPE> <SEVERITY> <DURATION>

# Examples:
cpu high 300        # CPU forensics for 5 minutes  
ram average 600     # Memory forensics for 10 minutes
disk disaster 900   # Disk forensics for 15 minutes
network high 300    # Network forensics for 5 minutes
system disaster 1200 # Full system forensics for 20 minutes
```

### **Severity Levels & Auto-Thresholds**
| Severity | CPU Threshold | RAM Threshold | Interval | Duration |
|----------|---------------|---------------|----------|----------|  
| `disaster` | 50% | 50% | 5s | Specified |
| `high` | 60% | 60% | 10s | Specified |
| `average` | 70% | 70% | 15s | Specified |
| `warning` | 80% | 80% | 30s | Specified |

---

## 📊 **Zabbix Trigger Examples**

### **Predictive Triggers (Recommended)**
```javascript
// CPU trending upward - catch issues early
avg(/host/system.cpu.util,10m) > 75 and 
trend(/host/system.cpu.util,15m) > 0

// Memory consistently high - forensic investigation
avg(/host/vm.memory.util,5m) > 80 and
min(/host/vm.memory.util,15m) > 70

// Disk I/O spike - capture the cause
avg(/host/vfs.dev.read.rate[],2m) > 10M or
avg(/host/vfs.dev.write.rate[],2m) > 10M
```

### **Crisis-Level Triggers**
```javascript  
// Immediate CPU crisis
last(/host/system.cpu.util) > 95

// Memory exhaustion
last(/host/vm.memory.util) > 95

// Disk space critical
last(/host/vfs.fs.size[/,pfree]) < 5
```

---

## 🎯 **Pro Tips for Maximum Impact**

### **1. Severity-Based Escalation**
```yaml
Warning Alert → Light forensics (5 min)
High Alert → Detailed forensics (10 min)  
Disaster Alert → Full forensics + extended duration (20 min)
```

### **2. Server-Type Customization**
```bash
# Database servers - focus on I/O and memory
/root/bin/nagix-scripts/zabbix_forensic_trigger.sh disk high 900

# Web servers - focus on CPU and network  
/root/bin/nagix-scripts/zabbix_forensic_trigger.sh network high 600

# App servers - comprehensive analysis
/root/bin/nagix-scripts/zabbix_forensic_trigger.sh system high 1200
```

### **3. Time-Based Activation**
```yaml
Business Hours: Immediate forensic activation
Off Hours: Delayed activation (allow for maintenance)
Weekends: Extended forensics (longer analysis)
```

---

## 🔍 **Viewing Forensic Results**

### **Quick Commands**
```bash
# List recent forensic reports
ls -lt /var/log/nagix-logs/forensic_* | head -5

# View latest CPU forensic
tail -50 /var/log/nagix-logs/cpu_monitor.log

# Search for high usage incidents
grep "HIGH.*USAGE" /var/log/nagix-logs/*_monitor.log

# View forensic trigger log
tail -20 /var/log/nagix-logs/forensic_$(date +%Y%m%d)*.log
```

### **Report Interpretation**
```bash
[2025-09-04 09:15:30] [WARN] HIGH CPU USAGE: 94.2% (Threshold: 80%)
[2025-09-04 09:15:30] [INFO] PROCESS: 1234 apache2 95.4% 12.1%
[2025-09-04 09:15:30] [INFO] PROCESS: 5678 mysql 89.2% 45.6%

# Translation:
# Apache process (PID 1234) consuming 95.4% CPU, 12.1% memory
# MySQL process (PID 5678) consuming 89.2% CPU, 45.6% memory
```

---

## 🚨 **Troubleshooting Quick Fixes**

### **Scripts Not Executing**
```bash
# 1. Check Zabbix agent config
grep -E "(EnableRemoteCommands|AllowRoot)" /etc/zabbix/zabbix_agentd.conf

# 2. Test script manually  
sudo /root/bin/nagix-scripts/zabbix_forensic_trigger.sh cpu test 60

# 3. Check permissions
ls -la /root/bin/nagix-scripts/
```

### **No Forensic Reports Generated**
```bash
# 1. Check if services are deployed
./nagix_service_manager.sh status

# 2. Deploy forensic services if missing
./nagix_service_manager.sh deploy all forensic

# 3. Check log directory permissions
ls -ld /var/log/nagix-logs/
```

### **High Resource Usage**
```bash
# Check current resource consumption
systemctl status nagix-forensic-*

# Reduce resource limits
./nagix_service_manager.sh resources nagix-forensic-cpu 3 30
```

---

## 📞 **Support Contacts**

**Linux Team**: For NAGIX script issues, service deployment, log analysis  
**Zabbix Team**: For trigger configuration, action setup, alert customization  
**Security Team**: For remote command permissions, capability restrictions

---

**🎉 Ready to revolutionize your incident response? Copy these configurations and transform your monitoring from reactive to forensic!**