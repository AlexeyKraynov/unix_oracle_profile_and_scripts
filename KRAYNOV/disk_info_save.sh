#!/bin/bash

# 2026.12.13 AKraynov - Save disk space snapshot to disk_history.csv and display colored summary
# Usage:
#   ./disk_info_save.sh           -> save snapshot & print colored table
#   ./disk_info_save.sh --quiet   -> save snapshot silently (for cron)

# ==============================================================================
# Author:      Alexey Kraynov
# Repository:  https://github.com/AlexeyKraynov/unix_oracle_profile_and_scripts
# Description: Linux script that saves disk usage info in LINUX OS (And next script disk_forecast_view.sh will show when it ends)
# ==============================================================================


SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HIST_FILE="${SCRIPT_DIR}/disk_history.csv"
RETENTION_DAYS=180
MODE="${1:-verbose}"

NOW_EPOCH=$(date +%s)
NOW_STR=$(date '+%Y/%m/%d %H:%M:%S %a')
HOSTNAME_STR=$(hostname)

# Create header if file does not exist or is empty
if [[ ! -s "$HIST_FILE" ]]; then
    echo "epoch;timestamp;mount;filesystem;total_kb;used_kb;avail_kb;use_pct" > "$HIST_FILE"
fi

# Capture df output once to use for both CSV saving and colored screen output
DF_RAW=$(df -kP -x tmpfs -x devtmpfs -x squashfs -x overlay 2>/dev/null | awk 'NR > 1 && $1 ~ /^\//')

# 1. Append snapshot to CSV
echo "$DF_RAW" | awk -v ep="$NOW_EPOCH" -v ts="$NOW_STR" '
{
    printf "%s;%s;%s;%s;%s;%s;%s;%s\n", ep, ts, $6, $1, $2, $3, $4, $5
}' >> "$HIST_FILE"

# 2. Trim records older than RETENTION_DAYS (180 days)
CUTOFF_EPOCH=$((NOW_EPOCH - RETENTION_DAYS * 86400))
TMP_FILE="${HIST_FILE}.tmp.$$"
awk -F';' -v cutoff="$CUTOFF_EPOCH" 'NR == 1 || $1 >= cutoff' "$HIST_FILE" > "$TMP_FILE" && mv "$TMP_FILE" "$HIST_FILE"

# 3. Print festive colored table unless --quiet is passed
if [[ "$MODE" != "--quiet" ]]; then
    # Use colors only if stdout is a terminal (or force if desired)
    if [[ -t 1 ]]; then
        C_RESET="\033[0m"
        C_BOLD="\033[1m"
        C_CYAN="\033[1;36m"
        C_GREEN="\033[1;32m"
        C_YELLOW="\033[1;33m"
        C_RED="\033[1;31m"
        C_GRAY="\033[0;37m"
    else
        C_RESET=""; C_BOLD=""; C_CYAN=""; C_GREEN=""; C_YELLOW=""; C_RED=""; C_GRAY=""
    fi

    echo -e "${C_CYAN}=====================================================================================================================${C_RESET}"
    echo -e "${C_BOLD} DISK SPACE SNAPSHOT SAVED | Host: ${HOSTNAME_STR} | Date: ${NOW_STR}${C_RESET}"
    echo -e "${C_GRAY} History File: ${HIST_FILE}${C_RESET}"
    echo -e "${C_CYAN}=====================================================================================================================${C_RESET}"
    printf "${C_BOLD}%-22s | %-20s | %9s | %9s | %9s | %6s | %-22s | %-10s${C_RESET}\n" \
        "Mount Point" "Filesystem" "Total GB" "Used GB" "Free GB" "Use%" "Capacity Bar" "Status"
    echo -e "${C_CYAN}---------------------------------------------------------------------------------------------------------------------${C_RESET}"

    echo "$DF_RAW" | awk \
        -v reset="$C_RESET" \
        -v green="$C_GREEN" \
        -v yellow="$C_YELLOW" \
        -v red="$C_RED" '
    {
        fs = $1
        tot_gb = $2 / 1048576.0
        used_gb = $3 / 1048576.0
        avail_gb = $4 / 1048576.0
        pct_str = $5
        mnt = $6

        pct = pct_str
        gsub(/%/, "", pct)
        pct = pct + 0

        # Build 20-char progress bar
        filled = int((pct * 20) / 100)
        if (filled > 20) filled = 20
        bar = "["
        for (i = 1; i <= 20; i++) {
            bar = bar (i <= filled ? "#" : ".")
        }
        bar = bar "]"

        # Choose color and status label
        if (pct >= 90) {
            col = red
            status = "CRITICAL!"
        } else if (pct >= 80) {
            col = yellow
            status = "WARNING"
        } else {
            col = green
            status = "OK"
        }

        if (length(mnt) > 22) mnt = substr(mnt, 1, 19) "..."
        if (length(fs) > 20)  fs  = "..." substr(fs, length(fs)-16, 17)

        printf "%-22s | %-20s | %9.2f | %9.2f | %9.2f | %s%6s%s | %s%-22s%s | %s%-10s%s\n",
            mnt, fs, tot_gb, used_gb, avail_gb, col, pct_str, reset, col, bar, reset, col, status, reset
    }'

    echo -e "${C_CYAN}=====================================================================================================================${C_RESET}"
fi
