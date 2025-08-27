#!/bin/bash
#
# monitor_ram.sh - Log top 10 RAM-using processes when RAM > 85%
#

LOGFILE="/var/log/mem_monitor.log"
THRESHOLD=20
INTERVAL=10  # seconds between checks

logging=0

while true; do
    # Get total memory usage as percentage
    mem_used=$(free | awk '/Mem:/ {printf("%.0f", $3/$2 * 100)}')

    if [ "$mem_used" -gt "$THRESHOLD" ]; then
        if [ "$logging" -eq 0 ]; then
            echo "==============================" >> "$LOGFILE"
            echo "LOG START: $(date)" >> "$LOGFILE"
            echo "Memory usage: ${mem_used}%" >> "$LOGFILE"
            echo "==============================" >> "$LOGFILE"
            logging=1
        fi

        # Log top 10 processes by memory usage
        echo "$(date) - Memory usage: ${mem_used}%" >> "$LOGFILE"
        ps -eo pid,ppid,cmd,%mem,%cpu --sort=-%mem | head -n 11 >> "$LOGFILE"
        echo "--------------------------------" >> "$LOGFILE"

    else
        if [ "$logging" -eq 1 ]; then
            echo "==============================" >> "$LOGFILE"
            echo "LOG END: $(date)" >> "$LOGFILE"
            echo "Memory usage dropped below ${THRESHOLD}%" >> "$LOGFILE"
            echo "==============================" >> "$LOGFILE"
            logging=0
        fi
    fi

    sleep "$INTERVAL"
done

