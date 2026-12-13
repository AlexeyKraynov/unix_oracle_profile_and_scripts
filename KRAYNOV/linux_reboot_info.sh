#!/bin/bash

# Usage: ./check_oslog.sh [num_lines]
# Example: ./check_oslog.sh 5000 (defaults to 3000)


# ==============================================================================
# Author:      Alexey Kraynov
# Repository:  https://github.com/AlexeyKraynov/unix_oracle_profile_and_scripts
# Description: Zero-dependency Linux syslog (/var/log/messages) and wtmp analyzer
#              reporting boot history, reboot causes command line utility
#              
#              Root may be needed for /var/log/messages and wtmp
# ==============================================================================


TAIL_LINES=${1:-3000}

# 1. Detect system log file
SYS_LOG=""
for f in /var/log/messages /var/log/syslog; do
    if [[ -f "$f" ]]; then
        SYS_LOG="$f"
        break
    fi
done

if [[ -z "$SYS_LOG" ]]; then
    echo "Error: Neither /var/log/messages nor /var/log/syslog found."
    return 1 2>/dev/null || exit 1
fi

if [[ ! -r "$SYS_LOG" ]]; then
    echo "Error: Permission denied reading $SYS_LOG. Try running with sudo or check group permissions."
    return 1 2>/dev/null || exit 1
fi

# 2. Find available Python interpreter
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

# 3. Gather OS, Uptime, Boot Date, and Reboot History (-F gives full timestamps in wtmp)
HOSTNAME_STR=$(hostname)
OS_STR=$(grep -E '^PRETTY_NAME=' /etc/os-release 2>/dev/null | cut -d'"' -f2)
[[ -z "$OS_STR" ]] && OS_STR=$(uname -sr)
KERNEL_STR=$(uname -r)

LAST_BOOT=$(who -b 2>/dev/null | awk '{print $3, $4}')
[[ -z "$LAST_BOOT" ]] && LAST_BOOT=$(uptime -s 2>/dev/null)
UPTIME_STR=$(uptime | sed 's/^.*up /up /' | cut -d',' -f1,2)

# Use -F for full date/time with year and seconds when supported
REBOOT_HISTORY=$(last -F -x -n 10 reboot shutdown 2>/dev/null | grep -E '^(reboot|shutdown)' | head -n 8)
[[ -z "$REBOOT_HISTORY" ]] && REBOOT_HISTORY=$(last -x -n 10 reboot shutdown 2>/dev/null | grep -E '^(reboot|shutdown)' | head -n 8)
[[ -z "$REBOOT_HISTORY" ]] && REBOOT_HISTORY="No reboot/shutdown records found in wtmp."

# 4. Run embedded Python analyzer on the last N lines of system log
tail -n "$TAIL_LINES" "$SYS_LOG" | "$PY_BIN" - "$SYS_LOG" "$TAIL_LINES" "$HOSTNAME_STR" "$OS_STR ($KERNEL_STR)" "$LAST_BOOT" "$UPTIME_STR" "$REBOOT_HISTORY" <<'PYEOF'
import sys
import re
import datetime

log_path = sys.argv[1]
requested_lines = sys.argv[2]
host_info = sys.argv[3]
os_info = sys.argv[4]
last_boot_raw = sys.argv[5]
uptime_info = sys.argv[6]
reboot_hist = sys.argv[7]

TARGET_FMT = '%Y/%m/%d %H:%M:%S %a'
NOW = datetime.datetime.now()

def fmt_dt(dt):
    if dt:
        return dt.strftime(TARGET_FMT)
    return "N/A".ljust(23)

def parse_syslog_ts(raw_ts):
    # Try ISO format: 2026-12-13T10:15:01
    try:
        return datetime.datetime.strptime(raw_ts[:19], '%Y-%m-%dT%H:%M:%S')
    except ValueError:
        pass
    # Try classic syslog format: Dec 13 10:15:01 (infer year)
    try:
        norm = " ".join(raw_ts.split())
        dt = datetime.datetime.strptime("{0} {1}".format(NOW.year, norm), '%Y %b %d %H:%M:%S')
        # Handle year rollover (e.g., Dec logs viewed in Jan)
        if dt > NOW + datetime.timedelta(days=2):
            dt = dt.replace(year=NOW.year - 1)
        return dt
    except ValueError:
        return None

def parse_boot_str(b_str):
    for fmt in ('%Y-%m-%d %H:%M:%S', '%Y-%m-%d %H:%M'):
        try:
            return datetime.datetime.strptime(b_str.strip(), fmt).strftime(TARGET_FMT)
        except ValueError:
            pass
    return b_str or "Unknown"

# Regex for syslog lines
classic_re = re.compile(r'^([A-Z][a-z]{2}\s+\d{1,2}\s+\d{2}:\d{2}:\d{2})\s+\S+\s+([^:]+):\s*(.*)')
iso_re = re.compile(r'^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})\S*\s+\S+\s+([^:]+):\s*(.*)')

# Regex for 'last -F -x' output: "reboot   system boot  4.18.0-... Sun Dec 13 10:15:01 2026 ..."
wtmp_full_re = re.compile(r'^(reboot|shutdown)\s+.*?\b([A-Z][a-z]{2}\s+[A-Z][a-z]{2}\s+\d{1,2}\s+\d{2}:\d{2}:\d{2}\s+\d{4})(.*)')

# Severity rules (Priority 1 = Most Critical)
SEVERITY_RULES = [
    (1, "KERNEL / PANIC / BUG", re.compile(r'(kernel panic|BUG:|Oops:|Call Trace:|mce:|Machine check events|Hardware Error|NMI watchdog|soft lockup|hard LOCKUP)', re.I)),
    (1, "OOM KILLER",           re.compile(r'(Out of memory|Killed process|oom-killer|invoked oom-killer)', re.I)),
    (1, "DISK / STORAGE / FS",  re.compile(r'(I/O error|EXT4-fs error|XFS .* error|Buffer I/O error|blk_update_request|sd[a-z]+: .* error|multipath.*failed|SCSI error|nvme.*error)', re.I)),
    (2, "REBOOT / SHUTDOWN",    re.compile(r'(systemd-shutdownd|Shutting down|System is powering down|Starting Reboot|Reached target Reboot|Reached target Shutdown|Linux version )', re.I)),
    (2, "NETWORK / LINK",       re.compile(r'(Link is Down|NIC Link is Down|link becomes ready|NETDEV WATCHDOG|transmit timed out|bond[0-9]+:.*down)', re.I)),
    (3, "SERVICE / SEGFAULT",   re.compile(r'(segfault at|core dumped|Failed to start|entered failed state|Main process exited, code=exited, status=[^0])', re.I)),
    (4, "GENERIC ERROR / CRIT", re.compile(r'(\b(crit|alert|emerg|fatal|error|failed|failure)\b)', re.I))
]

IGNORE_RE = re.compile(r'(pam_unix|session opened|session closed|CROND|systemd: Started Session|systemd: Removed slice|dhclient|ntpd|chronyd.*Selected source)', re.I)

first_dt = None
last_dt = None
actual_lines = 0
grouped_issues = {}
reboot_clues = []

for line in sys.stdin:
    actual_lines += 1
    raw = line.strip()
    if not raw:
        continue

    dt_obj = None
    proc_name = "unknown"
    msg = raw

    m_iso = iso_re.match(raw)
    if m_iso:
        dt_obj = parse_syslog_ts(m_iso.group(1))
        proc_name = m_iso.group(2).strip()
        msg = m_iso.group(3).strip()
    else:
        m_cls = classic_re.match(raw)
        if m_cls:
            dt_obj = parse_syslog_ts(m_cls.group(1))
            proc_name = m_cls.group(2).strip()
            msg = m_cls.group(3).strip()

    if dt_obj:
        if first_dt is None:
            first_dt = dt_obj
        last_dt = dt_obj

    if IGNORE_RE.search(raw):
        continue

    if re.search(r'(Shutting down|Starting Reboot|Reached target Reboot|Linux version |kernel panic|Out of memory|Killed process|Watchdog|powering down)', msg, re.I):
        reboot_clues.append((dt_obj, proc_name, msg[:115]))

    matched_sev = None
    matched_cat = None
    for sev, cat, pattern in SEVERITY_RULES:
        if pattern.search(msg):
            matched_sev = sev
            matched_cat = cat
            break

    if matched_sev is not None:
        norm_proc = re.sub(r'\[\d+\]', '', proc_name)
        norm_key = re.sub(r'\b\d+\b', 'N', msg[:90])
        group_id = (matched_sev, matched_cat, norm_proc, norm_key)

        if group_id not in grouped_issues:
            grouped_issues[group_id] = {
                "sev": matched_sev,
                "cat": matched_cat,
                "proc": norm_proc,
                "count": 0,
                "first_dt": dt_obj,
                "last_dt": dt_obj,
                "example": msg
            }
        grouped_issues[group_id]["count"] += 1
        if dt_obj:
            if grouped_issues[group_id]["first_dt"] is None:
                grouped_issues[group_id]["first_dt"] = dt_obj
            grouped_issues[group_id]["last_dt"] = dt_obj

run_time = NOW.strftime(TARGET_FMT)
last_boot_fmt = parse_boot_str(last_boot_raw)
total_err_count = sum(v["count"] for v in grouped_issues.values())

print("=" * 145)
print("LINUX SYSTEM LOG & REBOOT DIAGNOSTIC REPORT | Run Date: {0}".format(run_time))
print("=" * 145)
print("Host / OS:       {0} | {1}".format(host_info, os_info))
print("Last Boot Time:  {0}  ({1})".format(last_boot_fmt, uptime_info))
print("Syslog Path:     {0}".format(log_path))
print("Analyzed Lines:  {0} (requested tail: {1})".format(actual_lines, requested_lines))
print("Log Time Span:   {0}  --->  {1}".format(fmt_dt(first_dt), fmt_dt(last_dt)))
print("Issues Summary:  {0} critical/error events grouped into {1} unique patterns".format(total_err_count, len(grouped_issues)))
print("=" * 145)

print("\n[1] RECENT REBOOT & SHUTDOWN HISTORY (from wtmp):")
print("-" * 145)
print("{0:<23} | {1:<10} | {2}".format("Start Time", "Event", "Details"))
print("-" * 145)
for rline in reboot_hist.splitlines():
    m_w = wtmp_full_re.match(rline.strip())
    if m_w:
        ev_type = m_w.group(1).upper()
        raw_w_dt = " ".join(m_w.group(2).split())
        rest_txt = m_w.group(3).strip()
        try:
            w_dt_str = datetime.datetime.strptime(raw_w_dt, '%a %b %d %H:%M:%S %Y').strftime(TARGET_FMT)
        except ValueError:
            w_dt_str = raw_w_dt
        note = ""
        if "crash" in rline:
            note = "  <-- [!] UNCLEAN SHUTDOWN / CRASH"
        elif "still running" in rline:
            note = "  <-- [OK] CURRENT BOOT"
        print("{0:<23} | {1:<10} | {2}{3}".format(w_dt_str, ev_type, rest_txt, note))
    else:
        print("  {0}".format(rline))

if reboot_clues:
    print("\n[2] REBOOT / PANIC / OOM CLUES FOUND IN ANALYZED LOG TAIL:")
    print("-" * 145)
    print("{0:<23} | {1:<20} | {2}".format("Event Time", "Process", "Message"))
    print("-" * 145)
    for c_dt, c_proc, c_msg in reboot_clues[-10:]:
        print("{0:<23} | {1:<20} | {2}".format(fmt_dt(c_dt), c_proc[:20], c_msg))

print("\n[3] TOP CRITICAL & ERROR MESSAGES (sorted by Severity, then Count):")
print("-" * 145)
if not grouped_issues:
    print("No critical errors or failures found in the analyzed lines.")
else:
    print("{0:<23} | {1:<23} | {2:<4} | {3:<20} | {4:<5} | {5:<16} | {6}".format(
        "Last Seen", "First Seen", "Sev", "Category", "Count", "Process", "Example Message"
    ))
    print("-" * 145)
    sorted_issues = sorted(grouped_issues.values(), key=lambda x: (x["sev"], -x["count"]))
    for item in sorted_issues[:35]:
        ex_clean = item["example"].replace("\t", " ")
        if len(ex_clean) > 65:
            ex_clean = ex_clean[:62] + "..."
        print("{0:<23} | {1:<23} | P{2:<3} | {3:<20} | {4:<5} | {5:<16} | {6}".format(
            fmt_dt(item["last_dt"]),
            fmt_dt(item["first_dt"]),
item["sev"],
item["cat"],
item["count"],
item["proc"][:16],
ex_clean
))
print("=" * 145)
PYEOF
