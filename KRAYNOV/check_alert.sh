#!/bin/bash

# ==============================================================================
# Author:      Alexey Kraynov
# Repository:  https://github.com/AlexeyKraynov/unix_oracle_profile_and_scripts
# Description: check_alert.sh is analyzing Oracle Database alert log last 3000 or more line if $ORA_ALERT_LOG is assigned (use kra_add_env.sh for assigning it)
# ==============================================================================

# Usage: ./check_alert.sh [num_lines]
# Example: ./check_alert.sh 5000 (defaults to 3000)

TAIL_LINES=${1:-3000}

# 1. Resolve Alert Log path (use existing ORA_ALERT_LOG or auto-detect)
if [[ -z "$ORA_ALERT_LOG" || ! -f "$ORA_ALERT_LOG" ]]; then
    DIAG_TRACE=$(sqlplus -s / as sysdba <<EOF 2>/dev/null
SET HEADING OFF FEEDBACK OFF PAGESIZE 0 VERIFY OFF ECHO OFF
SELECT value FROM v\$diag_info WHERE name = 'Diag Trace';
EXIT;
EOF
)
    DIAG_TRACE=$(echo "$DIAG_TRACE" | tr -d '[:space:]')
    if [[ -n "$DIAG_TRACE" && -f "${DIAG_TRACE}/alert_${ORACLE_SID}.log" ]]; then
        ORA_ALERT_LOG="${DIAG_TRACE}/alert_${ORACLE_SID}.log"
    else
        ORA_ALERT_LOG=$(find "${ORACLE_BASE}/diag/rdbms" -type f -name "alert_${ORACLE_SID}.log" 2>/dev/null | head -n 1)
    fi
fi

if [[ -z "$ORA_ALERT_LOG" || ! -f "$ORA_ALERT_LOG" ]]; then
    echo "Error: Alert log not found. Check ORACLE_SID / ORACLE_BASE or set ORA_ALERT_LOG."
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

# 4. Gather Exact DB Version & Release Update (e.g., 19.28.0.0.0)
DB_VER=""
if [[ -n "$ORACLE_HOME" && -x "${ORACLE_HOME}/bin/sqlplus" ]]; then
    DB_VER=$("${ORACLE_HOME}/bin/sqlplus" -s / as sysdba <<EOF 2>/dev/null
SET HEADING OFF FEEDBACK OFF PAGESIZE 0 VERIFY OFF ECHO OFF LINESIZE 200
SELECT banner || ' | RU: ' || version_full FROM v\$version, v\$instance WHERE ROWNUM = 1;
EXIT;
EOF
)
    DB_VER=$(echo "$DB_VER" | sed '/^$/d' | head -n 1)

    # Fallback for Oracle 11g/12c where version_full column does not exist in v$instance
    if [[ -z "$DB_VER" || "$DB_VER" == *"ORA-"* || "$DB_VER" == *"ERROR"* ]]; then
        DB_VER=$("${ORACLE_HOME}/bin/sqlplus" -s / as sysdba <<EOF 2>/dev/null
SET HEADING OFF FEEDBACK OFF PAGESIZE 0 VERIFY OFF ECHO OFF LINESIZE 200
SELECT banner FROM v\$version WHERE ROWNUM = 1;
EXIT;
EOF
)
        DB_VER=$(echo "$DB_VER" | sed '/^$/d' | head -n 1)
    fi

    # Try fetching latest applied Release Update from sqlpatch registry if DB is OPEN
    RU_PATCH=$("${ORACLE_HOME}/bin/sqlplus" -s / as sysdba <<EOF 2>/dev/null
SET HEADING OFF FEEDBACK OFF PAGESIZE 0 VERIFY OFF ECHO OFF LINESIZE 200
SELECT description FROM (
    SELECT description FROM dba_registry_sqlpatch
    WHERE status = 'SUCCESS' AND (description LIKE '%Release Update%' OR description LIKE '%PSU%')
    ORDER BY action_time DESC
) WHERE ROWNUM = 1;
EXIT;
EOF
)
    RU_PATCH=$(echo "$RU_PATCH" | sed '/^$/d' | head -n 1)
    if [[ -n "$RU_PATCH" && "$RU_PATCH" != *"ORA-"* && "$RU_PATCH" != *"ERROR"* ]]; then
        DB_VER="${DB_VER} (${RU_PATCH})"
    fi
fi

# Offline fallback: parse alert.log startup banner & exact Version line, plus opatch
if [[ -z "$DB_VER" || "$DB_VER" == *"ORA-"* || "$DB_VER" == *"ERROR"* ]]; then
    BASE_BANNER=$(grep -m 1 "Oracle Database .* Release " "$ORA_ALERT_LOG" | sed 's/^[[:space:]]*//')
    EXACT_VER=$(grep "Version [1-9][0-9]\." "$ORA_ALERT_LOG" | tail -n 1 | awk '{for(i=1;i<=NF;i++) if($i=="Version") print $(i+1)}')
    
    if [[ -n "$BASE_BANNER" && -n "$EXACT_VER" ]]; then
        DB_VER="${BASE_BANNER} | Version: ${EXACT_VER}"
    elif [[ -n "$BASE_BANNER" ]]; then
        DB_VER="$BASE_BANNER"
    elif [[ -n "$EXACT_VER" ]]; then
        DB_VER="Oracle Database Version ${EXACT_VER}"
    fi

    # Check OPatch inventory if alert.log didn't show RU
    if [[ -n "$ORACLE_HOME" && -x "${ORACLE_HOME}/OPatch/opatch" ]]; then
        OPATCH_RU=$("${ORACLE_HOME}/OPatch/opatch" lspatches 2>/dev/null | grep -i "Database Release Update" | head -n 1 | cut -d';' -f2)
        if [[ -n "$OPATCH_RU" ]]; then
            DB_VER="${DB_VER:-Oracle Database} (${OPATCH_RU})"
        fi
    fi

    [[ -z "$DB_VER" ]] && DB_VER="Unknown (DB down or unreachable)"
fi

# 5. Store Python code in variable and run via -c so stdin stays connected to tail
PY_CODE='
import sys
import re
import datetime

alert_path = sys.argv[1]
requested_lines = sys.argv[2]
host_info = sys.argv[3]
os_info = sys.argv[4]
db_info = sys.argv[5]

classic_re = re.compile(r"^([A-Z][a-z]{2}\s+[A-Z][a-z]{2}\s+\d{1,2}\s+\d{2}:\d{2}:\d{2}\s+\d{4})")
iso_re = re.compile(r"^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})")
error_pattern = re.compile(r"(ORA-\d+|TNS-\d+)")

first_date = None
last_date = None
current_date = None
actual_lines = 0
error_stats = {}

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
                dt = datetime.datetime.strptime(norm_str, "%a %b %d %H:%M:%S %Y")
                current_date = dt
                if first_date is None:
                    first_date = dt
                last_date = dt
            except ValueError:
                pass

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

print("=" * 120)
print("ORACLE ALERT LOG TAIL ANALYSIS | Run Date: {0}".format(run_time))
print("=" * 120)
print("Host / OS:       {0} | {1}".format(host_info, os_info))
print("DB Version:      {0}".format(db_info))
print("Alert Log Path:  {0}".format(alert_path))
print("Analyzed Lines:  {0} (requested tail: {1})".format(actual_lines, requested_lines))
print("Date Range:      {0}  --->  {1}  (Span: {2})".format(f_str, l_str, get_diff(first_date, last_date)))
print("Errors Summary:  {0} total occurrences across {1} unique error codes".format(total_err_count, len(error_stats)))
print("=" * 120)

if not error_stats:
    print("No ORA- or TNS- errors found in the analyzed tail.")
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

print("=" * 120)
'

#tail -n "$TAIL_LINES" "$ORA_ALERT_LOG" | "$PY_BIN" -c "$PY_CODE" "$ORA_ALERT_LOG" "$TAIL_LINES" "$HOSTNAME_STR" "$OS_STR ($KERNEL_STR)" "$DB_VER"
tail -n "$TAIL_LINES" "$ORA_ALERT_LOG" | PYTHONIOENCODING=utf-8:replace "$PY_BIN" -c "$PY_CODE" "$ORA_ALERT_LOG" "$TAIL_LINES" "$HOSTNAME_STR" "$OS_STR ($KERNEL_STR)" "$DB_VER"

