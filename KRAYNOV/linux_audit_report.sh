#!/bin/bash

# ==============================================================================
# Author:      Alexey Kraynov
# Repository:  https://github.com
# Description: Zero-dependency Linux server & reboot diagnostic audit tool with
#              colored terminal output (system info, reboot history, root cause
#              clues, filesystems/inodes, HugePages, and top processes).
# ==============================================================================

HOST=$(hostname)
NOW_STR=$(date '+%Y/%m/%d %H:%M:%S %a' | awk '{print $1, $2, toupper($3)}')

# Enable ANSI colors only when outputting to an interactive terminal
if [ -t 1 ]; then
    C_RESET="\033[0m"
    C_BOLD="\033[1m"
    C_CYAN="\033[1;36m"
    C_BLUE="\033[1;34m"
    C_GREEN="\033[1;32m"
    C_YELLOW="\033[1;33m"
    C_RED="\033[1;31m"
    C_GRAY="\033[0;37m"
else
    C_RESET=""; C_BOLD=""; C_CYAN=""; C_BLUE=""; C_GREEN=""; C_YELLOW=""; C_RED=""; C_GRAY=""
fi

SEP_MAIN="========================================================================================================================"
SEP_SUB="------------------------------------------------------------------------------------------------------------------------"

print_header() {
    echo ""
    echo -e "${C_CYAN}${SEP_MAIN}${C_RESET}"
    echo -e "${C_BOLD} $1${C_RESET}"
    echo -e "${C_CYAN}${SEP_SUB}${C_RESET}"
}

echo -e "${C_CYAN}${SEP_MAIN}${C_RESET}"
echo -e "${C_BOLD} LINUX SERVER AUDIT REPORT | Host: ${HOST} | Run Date: ${NOW_STR}${C_RESET}"
echo -e "${C_CYAN}${SEP_MAIN}${C_RESET}"

# ------------------------------------------------------------------------------
# 1. General Summary & Uptime
# ------------------------------------------------------------------------------
print_header "1. GENERAL SYSTEM INFORMATION & CURRENT UPTIME"

OS_INFO="$(cat /etc/redhat-release 2>/dev/null || uname -o) / $(uname -r)"
UPTIME_INFO=$(uptime)
LAST_BOOT_RAW=$(who -b 2>/dev/null | awk '{print $3, $4}')
LAST_BOOT_FMT=$(date -d "$LAST_BOOT_RAW" '+%Y/%m/%d %H:%M:%S %a' 2>/dev/null | awk '{print $1, $2, toupper($3)}')
[ -z "$LAST_BOOT_FMT" ] && LAST_BOOT_FMT="$LAST_BOOT_RAW"

printf " ${C_BOLD}%-18s${C_RESET} : %s\n" "Hostname" "$HOST"
printf " ${C_BOLD}%-18s${C_RESET} : %s\n" "OS / Kernel" "$OS_INFO"
printf " ${C_BOLD}%-18s${C_RESET} : ${C_GREEN}%s${C_RESET}\n" "Last Boot Time" "$LAST_BOOT_FMT"
printf " ${C_BOLD}%-18s${C_RESET} : %s\n" "Uptime & Load" "$UPTIME_INFO"

# ------------------------------------------------------------------------------
# 2. Reboot & Shutdown History (last -x)
# ------------------------------------------------------------------------------
print_header "2. REBOOT & SHUTDOWN HISTORY (last -x reboot shutdown)"

printf " ${C_BOLD}%-23s | %-10s | %-28s | %-35s${C_RESET}\n" \
    "Start Time" "Event" "Details / Kernel" "End Time & Duration"
echo -e "${C_GRAY} ${SEP_SUB}${C_RESET}"

last -x -F reboot shutdown 2>/dev/null | grep -E '^(reboot|shutdown)' | head -n 20 | while read -r line; do
    EVT=$(echo "$line" | awk '{print $1}')
    DETAILS=$(echo "$line" | awk '{print $2, $3, $4}')
    RAW_START=$(echo "$line" | awk '{print $5, $6, $7, $8, $9}')
    FMT_START=$(date -d "$RAW_START" '+%Y/%m/%d %H:%M:%S %a' 2>/dev/null | awk '{print $1, $2, toupper($3)}')
    [ -z "$FMT_START" ] && FMT_START="$RAW_START"

    END_DUR=$(echo "$line" | awk -F' - ' '{print $2}')

    COL="$C_GREEN"
    if echo "$line" | grep -q "crash"; then
        COL="$C_RED"
    elif [ "$EVT" = "reboot" ]; then
        COL="$C_YELLOW"
    fi

    printf " ${COL}%-23s${C_RESET} | ${COL}%-10s${C_RESET} | %-28s | %-35s\n" \
        "$FMT_START" "$EVT" "$DETAILS" "$END_DUR"
done

# ------------------------------------------------------------------------------
# 3. Root Cause Analysis for Reboots & Crashes
# ------------------------------------------------------------------------------
print_header "3. REBOOT & CRASH ROOT CAUSE DIAGNOSTICS"

echo -e "${C_BLUE} === [A] Systemd Boot History (journalctl --list-boots) ===${C_RESET}"
if command -v journalctl >/dev/null 2>&1; then
    journalctl --list-boots 2>/dev/null | tail -n 10 | sed 's/^/   /'
else
    echo -e "   ${C_GRAY}journalctl not available.${C_RESET}"
fi

echo ""
echo -e "${C_BLUE} === [B] Kernel Panic / Oops / Hardware Error / Watchdog in dmesg ===${C_RESET}"
DMESG_ERR=$(dmesg -T 2>/dev/null | grep -iE "panic|oops|mce|hardware error|watchdog|soft lockup|hard lockup|resetting|crash" | tail -n 30)
if [ -n "$DMESG_ERR" ]; then
    echo "$DMESG_ERR" | while IFS= read -r dline; do
        echo -e "   ${C_RED}${dline}${C_RESET}"
    done
else
    echo -e "   ${C_GREEN}No critical kernel errors found in current dmesg ring buffer (or insufficient permissions).${C_RESET}"
fi

echo ""
echo -e "${C_BLUE} === [C] Out-Of-Memory (OOM Killer) Events ===${C_RESET}"
OOM_ERR=$((journalctl -k 2>/dev/null; dmesg -T 2>/dev/null; grep -i "oom-killer\|killed process" /var/log/messages 2>/dev/null) | grep -iE "oom-killer|out of memory|killed process" | tail -n 20)
if [ -n "$OOM_ERR" ]; then
    echo "$OOM_ERR" | while IFS= read -r oline; do
        echo -e "   ${C_RED}${oline}${C_RESET}"
    done
else
    echo -e "   ${C_GREEN}No OOM Killer events detected.${C_RESET}"
fi

echo ""
echo -e "${C_BLUE} === [D] Last Shutdown/Reboot Entries in /var/log/messages ===${C_RESET}"
if [ -r /var/log/messages ]; then
    MSG_ENTRIES=$(grep -iE "shutting down|reboot|systemd-shutdownd|exiting on signal|kernel: Linux version" /var/log/messages | tail -n 25)
    if [ -n "$MSG_ENTRIES" ]; then
        echo "$MSG_ENTRIES" | while IFS= read -r mline; do
            if echo "$mline" | grep -qiE "panic|kill|error|fail|signal"; then
                echo -e "   ${C_RED}${mline}${C_RESET}"
            else
                echo -e "   ${C_YELLOW}${mline}${C_RESET}"
            fi
        done
    else
        echo -e "   ${C_GRAY}No shutdown/reboot entries found in /var/log/messages.${C_RESET}"
    fi
else
    echo -e "   ${C_YELLOW}File /var/log/messages is not readable by user $(whoami) (requires root/sudo or adm group).${C_RESET}"
fi

# ------------------------------------------------------------------------------
# 4. Filesystems (Disk Space & Inodes)
# ------------------------------------------------------------------------------
print_header "4. FILESYSTEMS (DISK SPACE & INODES)"

echo -e "${C_BLUE} --- DISK SPACE (df -hP) ---${C_RESET}"
df -hP | awk -v reset="$C_RESET" -v bold="$C_BOLD" -v green="$C_GREEN" -v yellow="$C_YELLOW" -v red="$C_RED" '
NR == 1 {
    printf " %s%-32s %8s %8s %8s %6s  %-22s%s\n", bold, $1, $2, $3, $4, $5, $6, reset
    next
}
{
    pct = $5
    gsub(/%/, "", pct)
    pct = pct + 0
    col = green
    if (pct >= 90) col = red
    else if (pct >= 80) col = yellow

    printf " %-32s %8s %8s %8s %s%6s%s  %-22s\n", $1, $2, $3, $4, col, $5, reset, $6
}'

echo ""
echo -e "${C_BLUE} --- INODES (df -iP) ---${C_RESET}"
df -iP | awk -v reset="$C_RESET" -v bold="$C_BOLD" -v green="$C_GREEN" -v yellow="$C_YELLOW" -v red="$C_RED" '
NR == 1 {
    printf " %s%-32s %10s %10s %10s %6s  %-22s%s\n", bold, $1, $2, $3, $4, $5, $6, reset
    next
}
{
    pct = $5
    gsub(/%/, "", pct)
    if ($5 == "-") {
        col = reset
    } else {
        pct = pct + 0
        col = green
        if (pct >= 90) col = red
        else if (pct >= 80) col = yellow
    }
    printf " %-32s %10s %10s %10s %s%6s%s  %-22s\n", $1, $2, $3, $4, col, $5, reset, $6
}'

# ------------------------------------------------------------------------------
# 5. Memory, Swap & HugePages (Oracle Specific)
# ------------------------------------------------------------------------------
print_header "5. MEMORY, SWAP & HUGEPAGES (ORACLE SPECIFIC)"

free -h | awk -v reset="$C_RESET" -v bold="$C_BOLD" -v green="$C_GREEN" -v yellow="$C_YELLOW" -v red="$C_RED" '
NR == 1 {
    printf " %s%s%s\n", bold, $0, reset
    next
}
/^Swap:/ {
    col = green
    if ($3 != "0B" && $3 != "0") col = yellow
    printf " %s%s%s\n", col, $0, reset
    next
}
{
    printf " %s\n", $0
}'

echo ""
echo -e "${C_BLUE} --- HugePages (/proc/meminfo) ---${C_RESET}"
grep -i Huge /proc/meminfo | awk -v reset="$C_RESET" -v cyan="$C_CYAN" -v green="$C_GREEN" '
{
    printf " %-22s %s%s %s%s\n", $1, green, $2, $3, reset
}'

# ------------------------------------------------------------------------------
# 6. Top 10 Processes by CPU & Memory
# ------------------------------------------------------------------------------
print_header "6. TOP 10 PROCESSES BY CPU AND MEMORY"

echo -e "${C_BLUE} --- TOP 10 CPU ---${C_RESET}"
ps -eo pid,user,%cpu,%mem,etime,args --sort=-%cpu | head -n 11 | awk -v reset="$C_RESET" -v bold="$C_BOLD" -v yellow="$C_YELLOW" -v red="$C_RED" '
NR == 1 {
    printf " %s%s%s\n", bold, $0, reset
    next
}
{
    cpu = $3 + 0
    col = ""
    if (cpu >= 80.0) col = red
    else if (cpu >= 30.0) col = yellow
    printf " %s%s%s\n", col, $0, reset
}'

echo ""
echo -e "${C_BLUE} --- TOP 10 MEMORY ---${C_RESET}"
ps -eo pid,user,%mem,%cpu,rss,args --sort=-%mem | head -n 11 | awk -v reset="$C_RESET" -v bold="$C_BOLD" -v yellow="$C_YELLOW" -v red="$C_RED" '
NR == 1 {
    printf " %s%s%s\n", bold, $0, reset
    next
}
{
    mem = $3 + 0
    col = ""
    if (mem >= 50.0) col = red
    else if (mem >= 20.0) col = yellow
    printf " %s%s%s\n", col, $0, reset
}'

echo ""
echo -e "${C_CYAN}${SEP_MAIN}${C_RESET}"
