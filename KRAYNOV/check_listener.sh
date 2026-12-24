#!/bin/bash

# ==============================================================================
# Author:      Alexey Kraynov
# Repository:  https://github.com
# Description: check_listener.sh is analyzing Oracle listener log last 3000 or more line if $LSNR_NAME and $LSNR_LOG is assigned (use kra_add_env.sh for assigning it)
# ==============================================================================

# Usage: ./check_listener.sh [num_lines] [listener_name]
# Example: ./check_listener.sh 5000 LISTENER (defaults to 3000 lines, LISTENER)

TAIL_LINES=${1:-3000}
LSNR_NAME=${2:-LISTENER}

# 1. Resolve Listener Log path (use existing ORA_LSNR_LOG if default listener, or auto-detect)
LSNR_LOG="$ORA_LSNR_LOG"
if [[ "$LSNR_NAME" != "LISTENER" || -z "$LSNR_LOG" || ! -f "$LSNR_LOG" ]]; then
    LSNR_XML_LOG=""
    if [[ -n "$ORACLE_HOME" && -x "${ORACLE_HOME}/bin/lsnrctl" ]]; then
        LSNR_XML_LOG=$("${ORACLE_HOME}/bin/lsnrctl" status "$LSNR_NAME" 2>/dev/null | awk '/Listener Log File/ {print $4}')
    fi

    if [[ -n "$LSNR_XML_LOG" ]]; then
        LSNR_BASE_DIR=$(dirname "$(dirname "$LSNR_XML_LOG")")
        LSNR_NAME_LOWER=$(echo "$LSNR_NAME" | tr '[:upper:]' '[:lower:]')
        LSNR_LOG="${LSNR_BASE_DIR}/trace/${LSNR_NAME_LOWER}.log"
    elif [[ -n "$ORACLE_BASE" ]]; then
        HOST_SHORT=$(hostname -s 2>/dev/null || hostname | cut -d. -f1)
        LSNR_NAME_LOWER=$(echo "$LSNR_NAME" | tr '[:upper:]' '[:lower:]')
        LSNR_LOG="${ORACLE_BASE}/diag/tnslsnr/${HOST_SHORT}/${LSNR_NAME_LOWER}/trace/${LSNR_NAME_LOWER}.log"
    fi
fi

if [[ -z "$LSNR_LOG" || ! -f "$LSNR_LOG" ]]; then
    echo "Error: Listener log not found for '$LSNR_NAME'. Check ORACLE_HOME / ORACLE_BASE or set ORA_LSNR_LOG."
    return 1 2>/dev/null || exit 1
fi

# 2. Find available Python interpreter (prefer Oracle Home Python 3, then system python3/python)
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

# 3. Gather OS Info
HOSTNAME_STR=$(hostname)
OS_STR=$(grep -E '^PRETTY_NAME=' /etc/os-release 2>/dev/null | cut -d'"' -f2)
[[ -z "$OS_STR" ]] && OS_STR=$(uname -sr)
KERNEL_STR=$(uname -r)

# 4. Gather Listener Version & Status
LSNR_VER="Unknown"
LSNR_UPTIME="N/A"
if [[ -n "$ORACLE_HOME" && -x "${ORACLE_HOME}/bin/lsnrctl" ]]; then
    LSNR_STATUS_OUT=$("${ORACLE_HOME}/bin/lsnrctl" status "$LSNR_NAME" 2>/dev/null)
    VER_LINE=$(echo "$LSNR_STATUS_OUT" | grep -E "TNSLSNR for .*: Version " | head -n 1)
    if [[ -n "$VER_LINE" ]]; then
        LSNR_VER=$(echo "$VER_LINE" | sed 's/^[[:space:]]*//')
    fi
    UP_LINE=$(echo "$LSNR_STATUS_OUT" | awk '/Uptime/ {$1=""; sub(/^[ \t]+/, ""); print; exit}')
    [[ -n "$UP_LINE" ]] && LSNR_UPTIME="$UP_LINE"
fi

if [[ "$LSNR_VER" == "Unknown" ]]; then
    VER_LOG=$(grep -E "TNSLSNR for .*: Version " "$LSNR_LOG" | tail -n 1 | sed 's/^[[:space:]]*//')
    [[ -n "$VER_LOG" ]] && LSNR_VER="$VER_LOG (from log)"
fi

# 5. Embedded Python analyzer
PY_CODE='
import sys
import re
import datetime

log_path = sys.argv[1]
requested_lines = sys.argv[2]
host_info = sys.argv[3]
os_info = sys.argv[4]
lsnr_name = sys.argv[5]
lsnr_ver = sys.argv[6]
lsnr_uptime = sys.argv[7]

# Listener log date formats:
# 12c/19c/21c ISO: 2026-12-12T13:52:28.123456+03:00
# Classic 11g/12c: 12-DEC-2026 13:52:28
iso_re = re.compile(r"^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})")
classic_re = re.compile(r"^(\d{2}-[A-Z]{3}-\d{4}\s+\d{2}:\d{2}:\d{2})")
error_pattern = re.compile(r"(TNS-\d+|ORA-\d+)")
host_pattern = re.compile(r"\(HOST=([^)]+)\)")
service_pattern = re.compile(r"\(SERVICE_NAME=([^)]+)\)")

first_date = None
last_date = None
current_date = None
actual_lines = 0
connect_count = 0
refused_count = 0
error_stats = {}
top_hosts = {}
top_services = {}

for line in sys.stdin:
    actual_lines += 1

    m_iso = iso_re.match(line)
    if m_iso:
        try:
            dt = datetime.datetime.strptime(m_iso.group(1), "%Y-%m-%dT%H:%M:%S")
            current_date = dt
            if first_date is None:
                first_date = dt
            last_date = dt
        except ValueError:
            pass
    else:
        m_cls = classic_re.match(line)
        if m_cls:
            try:
                norm_str = " ".join(m_cls.group(1).split())
                dt = datetime.datetime.strptime(norm_str, "%d-%b-%Y %H:%M:%S")
                current_date = dt
                if first_date is None:
                    first_date = dt
                last_date = dt
            except ValueError:
                pass

    if "* establish *" in line:
        connect_count += 1
        m_host = host_pattern.search(line)
        if m_host:
            h = m_host.group(1)
            top_hosts[h] = top_hosts.get(h, 0) + 1
        m_svc = service_pattern.search(line)
        if m_svc:
            s = m_svc.group(1)
            top_services[s] = top_services.get(s, 0) + 1

    if "TNS-12518" in line or "TNS-12514" in line or "TNS-12505" in line or "refused" in line.lower():
        refused_count += 1

    found_errors = error_pattern.findall(line)
    for err in found_errors:
        if err not in error_stats:
            error_stats[err] = {
                "count": 0,
                "first": current_date,
                "last": current_date,
                "example": line.strip()
            }
        error_stats[err]["count"] += 1
        if current_date:
            if error_stats[err]["first"] is None:
                error_stats[err]["first"] = current_date
            error_stats[err]["last"] = current_date

def get_diff(d1, d2):
    if d1 and d2:
        diff = d2 - d1
        return "{0}d {1}h {2}m".format(diff.days, diff.seconds // 3600, (diff.seconds // 60) % 60)
    return "N/A"

run_time = datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S")
f_str = first_date.strftime("%Y-%m-%d %H:%M:%S") if first_date else "N/A"
l_str = last_date.strftime("%Y-%m-%d %H:%M:%S") if last_date else "N/A"
total_err_count = sum(v["count"] for v in error_stats.values())

rate_str = "N/A"
if first_date and last_date:
    total_sec = (last_date - first_date).total_seconds()
    if total_sec > 0:
        cps = connect_count / total_sec
        cpm = cps * 60.0
        rate_str = "{0:.2f} conn/sec ({1:.1f} conn/min)".format(cps, cpm)
    else:
        rate_str = "{0} conn (span < 1 sec)".format(connect_count)

print("=" * 120)
print("ORACLE LISTENER LOG TAIL ANALYSIS | Run Date: {0}".format(run_time))
print("=" * 120)
print("Host / OS:       {0} | {1}".format(host_info, os_info))
print("Listener:        {0} (Uptime: {1})".format(lsnr_name, lsnr_uptime))
print("LSNR Version:    {0}".format(lsnr_ver))
print("Listener Log:    {0}".format(log_path))
print("Analyzed Lines:  {0} (requested tail: {1})".format(actual_lines, requested_lines))
print("Date Range:      {0}  --->  {1}  (Span: {2})".format(f_str, l_str, get_diff(first_date, last_date)))
print("Connections:     {0} establish events | {1} refused/failed attempts | Rate: {2}".format(connect_count, refused_count, rate_str))
print("Errors Summary:  {0} total occurrences across {1} unique error codes".format(total_err_count, len(error_stats)))
print("=" * 120)

if not error_stats:
    print("No TNS- or ORA- errors found in the analyzed tail.")
else:
    print("{0:<14} | {1:<8} | {2:<21} | {3:<21} | {4:<14} | {5}".format(
        "Error Code", "Count", "First Appearance", "Last Appearance", "Duration", "Example Line"
    ))
    print("-" * 120)
    sorted_errors = sorted(error_stats.items(), key=lambda x: x[1]["count"], reverse=True)
    for code, data in sorted_errors:
        e_first = data["first"].strftime("%Y-%m-%d %H:%M:%S") if data["first"] else "N/A"
        e_last = data["last"].strftime("%Y-%m-%d %H:%M:%S") if data["last"] else "N/A"
        dur = get_diff(data["first"], data["last"])
        ex = data["example"]
        print("{0:<14} | {1:<8} | {2:<21} | {3:<21} | {4:<14} | {5}".format(
            code, data["count"], e_first, e_last, dur, ex
        ))

if top_hosts or top_services:
    print("-" * 120)
    h_str = ", ".join(["{0} ({1})".format(k, v) for k, v in sorted(top_hosts.items(), key=lambda x: x[1], reverse=True)[:5]])
    s_str = ", ".join(["{0} ({1})".format(k, v) for k, v in sorted(top_services.items(), key=lambda x: x[1], reverse=True)[:5]])
    print("Top Client IPs:  {0}".format(h_str if h_str else "N/A"))
    print("Top Services:    {0}".format(s_str if s_str else "N/A"))

print("=" * 120)
'

tail -n "$TAIL_LINES" "$LSNR_LOG" | PYTHONIOENCODING=utf-8:replace "$PY_BIN" -c "$PY_CODE" "$LSNR_LOG" "$TAIL_LINES" "$HOSTNAME_STR" "$OS_STR ($KERNEL_STR)" "$LSNR_NAME" "$LSNR_VER" "$LSNR_UPTIME"
