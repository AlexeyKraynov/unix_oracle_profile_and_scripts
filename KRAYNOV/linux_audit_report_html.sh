#!/bin/bash

# ==============================================================================
# Author:      Alexey Kraynov
# Repository:  https://github.com/AlexeyKraynov/unix_oracle_profile_and_scripts
#  Description: Zero-dependency Linux syslog (/var/log/messages) and wtmp analyzer
#              reporting boot history, reboot causes, and top critical OS errors. Result is saved in HTML file /home/oracle/BUNDLE_Logs/LINUX_AUDIT_oradesk224_2026-12-13_145535.html
# ==============================================================================


HOST=$(hostname)
DATE_STR=$(date '+%Y-%m-%d_%H%M%S')
OUT_DIR="/home/oracle/BUNDLE_Logs"
mkdir -p "$OUT_DIR"
HTML_FILE="${OUT_DIR}/LINUX_AUDIT_${HOST}_${DATE_STR}.html"

# Helper function to escape HTML special characters
escape_html() {
    sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g'
}

cat << 'EOF' > "$HTML_FILE"
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<title>Linux System & Reboot Audit</title>
<style>
  body { font-family: Arial, sans-serif; background: #f4f6f9; color: #222; margin: 20px; }
  h1 { background: #151b54; color: #fff; padding: 12px 16px; border-radius: 4px; font-size: 20px; }
  h2 { color: #151b54; border-bottom: 2px solid #151b54; padding-bottom: 4px; margin-top: 25px; font-size: 16px; }
  table { border-collapse: collapse; width: 100%; background: #fff; margin-top: 8px; box-shadow: 0 1px 3px rgba(0,0,0,0.1); }
  th, td { border: 1px solid #d0d7de; padding: 7px 10px; text-align: left; font-size: 13px; }
  th { background: #2c3e50; color: #fff; }
  pre { background: #1e1e1e; color: #dcdcdc; padding: 12px; border-radius: 4px; overflow-x: auto; font-size: 12px; line-height: 1.4; }
  .ok { color: #1e7e34; font-weight: bold; }
  .warn { background: #fff3cd; color: #856404; font-weight: bold; }
  .crit { background: #f8d7da; color: #721c24; font-weight: bold; }
</style>
</head>
<body>
EOF

echo "<h1>Linux Server Audit: ${HOST} ($(date '+%Y-%m-%d %H:%M:%S'))</h1>" >> "$HTML_FILE"

# 1. General Summary & Uptime
echo "<h2>1. General System Information & Current Uptime</h2>" >> "$HTML_FILE"
echo "<table><tr><th>Parameter</th><th>Value</th></tr>" >> "$HTML_FILE"
echo "<tr><td>Hostname</td><td>${HOST}</td></tr>" >> "$HTML_FILE"
echo "<tr><td>OS / Kernel</td><td>$(cat /etc/redhat-release 2>/dev/null || uname -o) / $(uname -r)</td></tr>" >> "$HTML_FILE"
echo "<tr><td>Uptime & Load</td><td>$(uptime)</td></tr>" >> "$HTML_FILE"
echo "<tr><td>Last Boot Time</td><td>$(who -b | awk '{print $3, $4}')</td></tr>" >> "$HTML_FILE"
echo "</table>" >> "$HTML_FILE"

# 2. Reboot & Shutdown History (last -x)
echo "<h2>2. Reboot & Shutdown History (last -x reboot shutdown)</h2>" >> "$HTML_FILE"
echo "<table><tr><th>Start Time (YYYY/MM/DD HH24:MI:SS DY)</th><th>Event</th><th>Details / Kernel</th><th>End Time &amp; Duration</th></tr>" >> "$HTML_FILE"

last -x -F reboot shutdown 2>/dev/null | grep -E '^(reboot|shutdown)' | head -n 20 | while read -r line; do
    EVT=$(echo "$line" | awk '{print $1}')
    # Extract kernel/action info (fields 2 to 4, e.g. "system boot 5.4.17-2136.315.")
    DETAILS=$(echo "$line" | awk '{print $2, $3, $4}')
    # Extract raw start timestamp (fields 5 to 9, e.g. "Mon Nov  2 14:06:45 2026")
    RAW_START=$(echo "$line" | awk '{print $5, $6, $7, $8, $9}')
    # Convert to YYYY/MM/DD HH24:MI:SS DY (uppercase day abbreviation)
    FMT_START=$(date -d "$RAW_START" '+%Y/%m/%d %H:%M:%S %a' 2>/dev/null | awk '{print $1, $2, toupper($3)}')
    [ -z "$FMT_START" ] && FMT_START="$RAW_START"

    # Extract the remainder after "-" (end time and duration)
    END_DUR=$(echo "$line" | awk -F' - ' '{print $2}')

    ROW_CLASS=""
    if echo "$line" | grep -q "crash"; then
        ROW_CLASS="class='crit'"
    elif [ "$EVT" = "reboot" ]; then
        ROW_CLASS="class='warn'"
    fi

    echo "<tr ${ROW_CLASS}><td><b>$(echo "$FMT_START" | escape_html)</b></td><td><b>$(echo "$EVT" | escape_html)</b></td><td><code>$(echo "$DETAILS" | escape_html)</code></td><td><code>$(echo "$END_DUR" | escape_html)</code></td></tr>" >> "$HTML_FILE"
done
echo "</table>" >> "$HTML_FILE"



# 3. Root Cause Analysis for Reboots & Crashes
echo "<h2>3. Reboot & Crash Root Cause Diagnostics</h2>" >> "$HTML_FILE"
echo "<pre>" >> "$HTML_FILE"

echo "=== [A] Systemd Boot History (journalctl --list-boots) ===" >> "$HTML_FILE"
journalctl --list-boots 2>/dev/null | tail -n 10 | escape_html >> "$HTML_FILE" || echo "No access to journalctl." >> "$HTML_FILE"

echo -e "\n=== [B] Kernel Panic / Oops / Hardware Error / Watchdog in dmesg ===" >> "$HTML_FILE"
DMESG_ERR=$(dmesg -T 2>/dev/null | grep -iE "panic|oops|mce|hardware error|watchdog|soft lockup|hard lockup|resetting|crash" | tail -n 30)
if [ -n "$DMESG_ERR" ]; then
    echo "$DMESG_ERR" | escape_html >> "$HTML_FILE"
else
    echo "No critical kernel errors found in current dmesg ring buffer (or insufficient permissions)." >> "$HTML_FILE"
fi

echo -e "\n=== [C] Out-Of-Memory (OOM Killer) Events ===" >> "$HTML_FILE"
OOM_ERR=$((journalctl -k 2>/dev/null; dmesg -T 2>/dev/null; grep -i "oom-killer\|killed process" /var/log/messages 2>/dev/null) | grep -iE "oom-killer|out of memory|killed process" | tail -n 20)
if [ -n "$OOM_ERR" ]; then
    echo "$OOM_ERR" | escape_html >> "$HTML_FILE"
else
    echo "No OOM Killer events detected." >> "$HTML_FILE"
fi

echo -e "\n=== [D] Last Shutdown/Reboot Entries in /var/log/messages (if readable) ===" >> "$HTML_FILE"
if [ -r /var/log/messages ]; then
    grep -iE "shutting down|reboot|systemd-shutdownd|exiting on signal|kernel: Linux version" /var/log/messages | tail -n 25 | escape_html >> "$HTML_FILE"
else
    echo "File /var/log/messages is not readable by user $(whoami) (requires root/sudo or adm group)." >> "$HTML_FILE"
fi
echo "</pre>" >> "$HTML_FILE"

# 4. Filesystems (Disk Space & Inodes)
echo "<h2>4. Filesystems (Disk Space & Inodes)</h2>" >> "$HTML_FILE"
echo "<pre>--- DISK SPACE (df -hP) ---
$(df -hP | escape_html)

--- INODES (df -iP) ---
$(df -iP | escape_html)</pre>" >> "$HTML_FILE"

# 5. Memory, Swap & HugePages
echo "<h2>5. Memory, Swap & HugePages (Oracle Specific)</h2>" >> "$HTML_FILE"
echo "<pre>$(free -h | escape_html)

--- HugePages (/proc/meminfo) ---
$(grep -i Huge /proc/meminfo | escape_html)</pre>" >> "$HTML_FILE"

# 6. Top 10 Processes by CPU & Memory
echo "<h2>6. Top 10 Processes by CPU and Memory</h2>" >> "$HTML_FILE"
echo "<pre>--- TOP CPU ---
$(ps -eo pid,user,%cpu,%mem,etime,args --sort=-%cpu | head -n 11 | escape_html)

--- TOP MEMORY ---
$(ps -eo pid,user,%mem,%cpu,rss,args --sort=-%mem | head -n 11 | escape_html)</pre>" >> "$HTML_FILE"

echo "</body></html>" >> "$HTML_FILE"

echo "Report successfully saved to: ${HTML_FILE}"
