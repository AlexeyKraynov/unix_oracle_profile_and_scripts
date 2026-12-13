#!/bin/bash

# 2026.12.13 AKraynov - Forecast disk exhaustion based on disk_history.csv (30-day window) with colors
# Usage: ./disk_forcast_view.sh [horizon_days]  (defaults to 30)

# ==============================================================================
# Author:      Alexey Kraynov
# Repository:  https://github.com/AlexeyKraynov/unix_oracle_profile_and_scripts
# Description: Linux script that show forecast when disk will end in LINUX os (need second script disk_info_save.sh in cron)
# ==============================================================================


SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HIST_FILE="${SCRIPT_DIR}/disk_history.csv"
HORIZON_DAYS=${1:-30}

if [[ ! -s "$HIST_FILE" ]]; then
    echo "Error: History file not found or empty: $HIST_FILE"
    echo "Run ./disk_info_save.sh first to collect initial snapshot."
    return 1 2>/dev/null || exit 1
fi

# Find available Python interpreter (Oracle Home Python 3, system python3, or python 2.7)
PY_BIN=""
for candidate in "${ORACLE_HOME}/python/bin/python3" "${ORACLE_HOME}/python/bin/python" "$(command -v python3 2>/dev/null)" "$(command -v python 2>/dev/null)"; do
    if [[ -n "$candidate" && -x "$candidate" ]]; then
        PY_BIN="$candidate"
        break
    fi
done

if [[ -z "$PY_BIN" ]]; then
    echo "Error: No Python interpreter found on this host."
    return 1 2>/dev/null || exit 1
fi

# Detect if stdout is a terminal to enable ANSI colors
IS_TTY=0
[[ -t 1 ]] && IS_TTY=1

# Get current live df state
CURRENT_DF=$(df -kP -x tmpfs -x devtmpfs -x squashfs -x overlay 2>/dev/null | awk 'NR > 1 && $1 ~ /^\// {print $6";"$1";"$2";"$3";"$4";"$5}')
HOSTNAME_STR=$(hostname)

"$PY_BIN" - "$HIST_FILE" "$HOSTNAME_STR" "$HORIZON_DAYS" "$CURRENT_DF" "$IS_TTY" <<'PYEOF'
import sys
import datetime

hist_file = sys.argv[1]
host_name = sys.argv[2]
horizon_days = int(sys.argv[3])
current_df_raw = sys.argv[4]
is_tty = (sys.argv[5] == "1")

# ANSI Colors
if is_tty:
    C_RESET  = "\033[0m"
    C_BOLD   = "\033[1m"
    C_CYAN   = "\033[1;36m"
    C_GREEN  = "\033[1;32m"
    C_YELLOW = "\033[1;33m"
    C_RED    = "\033[1;31m"
    C_GRAY   = "\033[0;37m"
else:
    C_RESET = C_BOLD = C_CYAN = C_GREEN = C_YELLOW = C_RED = C_GRAY = ""

TARGET_FMT = '%Y/%m/%d %H:%M:%S %a'
NOW = datetime.datetime.now()
NOW_EPOCH = int((NOW - datetime.datetime(1970, 1, 1)).total_seconds())
NOW_STR = NOW.strftime(TARGET_FMT)

# Parse live df output
live_mounts = []
for line in current_df_raw.strip().splitlines():
    p = line.split(';')
    if len(p) >= 6:
        live_mounts.append({
            "mount": p[0],
            "fs": p[1],
            "total_kb": int(p[2]),
            "used_kb": int(p[3]),
            "avail_kb": int(p[4]),
            "pct": p[5]
        })

# Read disk_history.csv
records_by_mount = {}
all_epochs = []

with open(hist_file, 'r') as f:
    for line in f:
        line = line.strip()
        if not line or line.startswith('epoch;'):
            continue
        p = line.split(';')
        if len(p) >= 7:
            try:
                ep = int(p[0])
                ts = p[1]
                mnt = p[2]
                tot_kb = int(p[4])
                used_kb = int(p[5])
                avail_kb = int(p[6])
                rec = {
                    "epoch": ep,
                    "ts": ts,
                    "total_kb": tot_kb,
                    "used_kb": used_kb,
                    "avail_kb": avail_kb
                }
                records_by_mount.setdefault(mnt, []).append(rec)
                all_epochs.append(ep)
            except ValueError:
                pass

def kb_to_gb(kb):
    return kb / 1048576.0

def make_bar(pct_num, width=12):
    filled = int((pct_num * width) / 100)
    if filled > width:
        filled = width
    return "[" + ("#" * filled) + ("." * (width - filled)) + "]"

all_epochs_sorted = sorted(list(set(all_epochs)))
total_snaps = len(all_epochs_sorted)
total_span_days = (all_epochs_sorted[-1] - all_epochs_sorted[0]) / 86400.0 if total_snaps > 1 else 0.0

SEP_LINE = "=" * 162
DASH_LINE = "-" * 162

print(C_CYAN + SEP_LINE + C_RESET)
print("{0} DISK SPACE EXHAUSTION FORECAST ({1}-DAY HORIZON) | Host: {2} | Run Date: {3}{4}".format(
    C_BOLD, horizon_days, host_name, NOW_STR, C_RESET
))
print("{0} History File: {1} (Snapshots: {2}, Span: {3:.2f} days){4}".format(
    C_GRAY, hist_file, total_snaps, total_span_days, C_RESET
))
print(C_CYAN + SEP_LINE + C_RESET)
print("{0}{1:<20} | {2:>8} | {3:>8} | {4:>8} | {5:>5} | {6:<14} | {7:>8} | {8:>11} | {9:>13} | {10:<23} | {11:<10}{12}".format(
    C_BOLD, "Mount Point", "Total GB", "Used GB", "Free GB", "Use%", "Capacity", "Basis(d)", "Rate GB/day", "Days Left", "Est. Full Date", "Status", C_RESET
))
print(C_CYAN + DASH_LINE + C_RESET)

cutoff_epoch = NOW_EPOCH - (horizon_days * 86400)

for m in live_mounts:
    mnt = m["mount"]
    tot_gb = kb_to_gb(m["total_kb"])
    used_gb = kb_to_gb(m["used_kb"])
    avail_gb = kb_to_gb(m["avail_kb"])
    pct_num = int(m["pct"].replace('%', '')) if m["pct"].endswith('%') else 0
    bar_str = make_bar(pct_num, 12)

    m_hist = sorted(records_by_mount.get(mnt, []), key=lambda x: x["epoch"])
    win_hist = [r for r in m_hist if r["epoch"] >= cutoff_epoch]
    if len(win_hist) < 2:
        win_hist = m_hist

    basis_days = 0.0
    rate_gb_day = None
    days_left = None
    est_date_str = "-"

    if len(win_hist) >= 2:
        dt_sec = win_hist[-1]["epoch"] - win_hist[0]["epoch"]
        if dt_sec > 0:
            basis_days = dt_sec / 86400.0
            avail_drop_kb = win_hist[0]["avail_kb"] - win_hist[-1]["avail_kb"]
            rate_gb_day = kb_to_gb(avail_drop_kb) / basis_days

            if rate_gb_day > 0.0001:
                days_left = avail_gb / rate_gb_day
                if days_left <= 3650:
                    est_dt = NOW + datetime.timedelta(days=days_left)
                    est_date_str = est_dt.strftime(TARGET_FMT)
            else:
                days_left = -1.0

    basis_str = "{0:.2f}d".format(basis_days) if len(win_hist) >= 2 else "1 snap"
    rate_str = "{0:+.3f}".format(rate_gb_day) if rate_gb_day is not None else "N/A"

    # Determine status & color
    if days_left is None:
        days_str = "Need >1 snap"
        if pct_num >= 90:
            col = C_RED
            status = "CRITICAL!"
        elif pct_num >= 80:
            col = C_YELLOW
            status = "WARNING"
        else:
            col = C_GRAY
            status = "INIT"
    elif days_left < 0:
        days_str = "Stable / Free"
        if pct_num >= 90:
            col = C_RED
            status = "CRITICAL!"
        elif pct_num >= 80:
            col = C_YELLOW
            status = "WARNING"
        else:
            col = C_GREEN
            status = "OK"
    elif days_left > 3650:
        days_str = "> 3650 days"
        col = C_RED if pct_num >= 90 else (C_YELLOW if pct_num >= 80 else C_GREEN)
        status = "CRITICAL!" if pct_num >= 90 else ("WARNING" if pct_num >= 80 else "OK")
    else:
        days_str = "{0:.2f} days".format(days_left)
        if pct_num >= 90 or days_left <= 3.0:
            col = C_RED
            status = "CRITICAL!"
        elif pct_num >= 80 or days_left <= 14.0:
            col = C_YELLOW
            status = "WARNING"
        else:
            col = C_GREEN
            status = "OK"

    mnt_disp = mnt if len(mnt) <= 20 else mnt[:17] + "..."

    print("{0:<20} | {1:>8.2f} | {2:>8.2f} | {3:>8.2f} | {4}{5:>5}{6} | {4}{7:<14}{6} | {8:>8} | {9:>11} | {4}{10:>13}{6} | {11:<23} | {4}{12:<10}{6}".format(
        mnt_disp,
        tot_gb,
        used_gb,
        avail_gb,
        col,
        m["pct"],
        C_RESET,
        bar_str,
        basis_str,
        rate_str,
        days_str,
        est_date_str,
        status
    ))

print(C_CYAN + SEP_LINE + C_RESET)
PYEOF
