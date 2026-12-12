#!/bin/sh
# AKraynov Cross-Platform Environment & Oracle Aliases (Linux, Solaris, AIX)
# Usage: . ~/kra_add_env.sh [LISTENER_NAME]

# 2018.01.09 AKraynov Linux .bash_profile added aliases and env
# Assuming ORACLE_SID and ORACLE_HOME is already set

# Must be unset if using expdp impdp:
# unset NLS_DATE_FORMAT
export NLS_DATE_FORMAT="YYYY/MM/DD HH24:MI:SS DY"

KRA_DIR="${HOME}/KRAYNOV"
export KRA_DIR

KRA_OS=$(uname -s)
export KRA_OS

# ==============================================================================
# 001. OS-SPECIFIC SETTINGS, SHORT TAGS AND SYSTEM ALIASES
# ==============================================================================
AWK_CMD="awk"
KRA_OS_SHORT="$KRA_OS"
KRA_OS_VER=""

case "$KRA_OS" in
    Linux)
        KRA_OS_SHORT="LIN"
        if [ -f /etc/os-release ]; then
            KRA_OS_VER=$(awk -F= '/^VERSION_ID=/ {gsub(/"/, "", $2); print $2; exit}' /etc/os-release)
        fi
        [ -z "$KRA_OS_VER" ] && KRA_OS_VER=$(uname -r | cut -d- -f1)

        alias dfh='df -hT -x tmpfs -x devtmpfs'
        alias mem='free -gh'
        alias syslog='tail -f /var/log/messages /var/log/syslog 2>/dev/null'
        alias ports='ss -tulnp'
        alias psmem='ps aux --sort=-%mem | head -n 15'
        alias pscpu='ps aux --sort=-%cpu | head -n 15'
        ;;

    SunOS)
        KRA_OS_SHORT="SOL"
        KRA_OS_VER=$(uname -r)

        case ":$PATH:" in
            *":/usr/xpg4/bin:"*) ;;
            *) PATH="/usr/xpg4/bin:/usr/xpg6/bin:$PATH"; export PATH ;;
        esac
        AWK_CMD="nawk"

        alias dfh='df -h'
        alias awk='nawk'
        alias syslog='tail -f /var/adm/messages'
        alias ports='netstat -an -P tcp | grep LISTEN'
        alias mem='prtdiag | grep -i memory'
        ;;

    AIX)
        KRA_OS_SHORT="AIX"
        KRA_OS_VER=$(oslevel 2>/dev/null | cut -d. -f1,2)
        [ -z "$KRA_OS_VER" ] && KRA_OS_VER="$(uname -v).$(uname -r)"

        case ":$PATH:" in
            *":/usr/sbin:"*) ;;
            *) PATH="$PATH:/usr/sbin"; export PATH ;;
        esac

        alias dfg='df -g'
        alias dfm='df -m'
        alias vgs='lsvg -o'
        alias disks='lspv'
        alias mem='svmon -G -O unit=GB'
        alias swap='lsps -a'
        alias top='topas'
        alias syslog='errpt | head -n 30'
        alias errdetail='errpt -a | more'
        alias ports='netstat -Aan | grep LISTEN'
        alias osver='oslevel -s'
        alias psmem='ps aux | head -n 1; ps aux | sort -rnk 6 | head -n 15'
        alias pscpu='ps aux | head -n 1; ps aux | sort -rnk 3 | head -n 15'
        ;;

    *)
        echo "Warning: Unknown OS ($KRA_OS). Loading common aliases only."
        ;;
esac

# Trim OS version strictly to max 5 characters
KRA_OS_VER=$(printf "%.5s" "$KRA_OS_VER")
if [ -n "$KRA_OS_VER" ]; then
    KRA_OS_TAG="${KRA_OS_SHORT} ${KRA_OS_VER}"
else
    KRA_OS_TAG="${KRA_OS_SHORT}"
fi
export KRA_OS_TAG

# ==============================================================================
# 002. COMMON & UTILITY ALIASES
# ==============================================================================
alias ll='ls -la'
alias ltr='ls -latr'
alias psg='ps -ef | grep -i'
alias pmon='ps -ef | grep [p]mon'
alias tns='ps -ef | grep [t]nslsnr'
alias c='clear'
alias cdk='cd "$KRA_DIR"'

alias ddd='while true ; do date ; sleep 50 ; done'
alias nosleep='while true ; do date ; du -sm . ; sleep 180 ; done'

# ==============================================================================
# 003. ORACLE ENVIRONMENT & DYNAMIC LOG DETECTION
# ==============================================================================
# 003.1 Detect Database Alert Log path (only if ORACLE_SID is set)
if [ -n "$ORACLE_SID" ]; then
    if [ -n "$ORACLE_HOME" ] && [ -x "${ORACLE_HOME}/bin/sqlplus" ]; then
        DIAG_TRACE=$("${ORACLE_HOME}/bin/sqlplus" -s / as sysdba <<EOF 2>/dev/null
SET HEADING OFF FEEDBACK OFF PAGESIZE 0 VERIFY OFF ECHO OFF
SELECT value FROM v\$diag_info WHERE name = 'Diag Trace';
EXIT;
EOF
)
        DIAG_TRACE=$(echo "$DIAG_TRACE" | tr -d '[:space:]')
    fi

    if [ -n "$DIAG_TRACE" ] && [ -d "$DIAG_TRACE" ] && [ -f "${DIAG_TRACE}/alert_${ORACLE_SID}.log" ]; then
        export ORA_ALERT_LOG="${DIAG_TRACE}/alert_${ORACLE_SID}.log"
    elif [ -n "$ORACLE_BASE" ] && [ -d "${ORACLE_BASE}/diag/rdbms" ]; then
        export ORA_ALERT_LOG=$(find "${ORACLE_BASE}/diag/rdbms" -type f -name "alert_${ORACLE_SID}.log" 2>/dev/null | head -n 1)
    fi
else
    echo "Notice: ORACLE_SID is not set. Skipping DB alert log detection."
fi

# 003.2 Detect Listener Log path (defaults to LISTENER)
LSNR_NAME=${1:-LISTENER}
if [ -n "$ORACLE_HOME" ] && [ -x "${ORACLE_HOME}/bin/lsnrctl" ]; then
    LSNR_XML_LOG=$("${ORACLE_HOME}/bin/lsnrctl" status "$LSNR_NAME" 2>/dev/null | $AWK_CMD '/Listener Log File/ {print $4}')
fi

if [ -n "$LSNR_XML_LOG" ]; then
    LSNR_BASE_DIR=$(dirname "$(dirname "$LSNR_XML_LOG")")
    LSNR_NAME_LOWER=$(echo "$LSNR_NAME" | tr '[:upper:]' '[:lower:]')
    export ORA_LSNR_LOG="${LSNR_BASE_DIR}/trace/${LSNR_NAME_LOWER}.log"
elif [ -n "$ORACLE_BASE" ]; then
    HOST_SHORT=$(hostname -s 2>/dev/null || hostname | cut -d. -f1)
    LSNR_NAME_LOWER=$(echo "$LSNR_NAME" | tr '[:upper:]' '[:lower:]')
    export ORA_LSNR_LOG="${ORACLE_BASE}/diag/tnslsnr/${HOST_SHORT}/${LSNR_NAME_LOWER}/trace/${LSNR_NAME_LOWER}.log"
fi

# 003.3 Detect Grid Infrastructure / ASM presence and Alert Log
ASM_SID=$(ps -eo args 2>/dev/null | $AWK_CMD '/[a]sm_pmon_/ {sub("asm_pmon_", "", $1); print $1; exit}')
ORATAB_FILE="/etc/oratab"
[ ! -f "$ORATAB_FILE" ] && [ -f "/var/opt/oracle/oratab" ] && ORATAB_FILE="/var/opt/oracle/oratab"

if [ -n "$ASM_SID" ] && [ -f "$ORATAB_FILE" ]; then
    export ORACLE_HOME_GRID=$($AWK_CMD -F: -v sid="$ASM_SID" '$1 == sid {print $2; exit}' "$ORATAB_FILE")
fi

# Fallback: check oratab for +ASM* entry if instance is down
if [ -z "$ORACLE_HOME_GRID" ] && [ -f "$ORATAB_FILE" ]; then
    ASM_ENTRY=$($AWK_CMD -F: '/^\+ASM/ {print $1":"$2; exit}' "$ORATAB_FILE")
    if [ -n "$ASM_ENTRY" ]; then
        ASM_SID="${ASM_ENTRY%%:*}"
        export ORACLE_HOME_GRID="${ASM_ENTRY#*:}"
    fi
fi

if [ -n "$ORACLE_HOME_GRID" ] && [ -d "$ORACLE_HOME_GRID" ]; then
    export ASM_SID
    if [ -x "${ORACLE_HOME_GRID}/bin/adrci" ]; then
        ASM_ADR_HOME=$("${ORACLE_HOME_GRID}/bin/adrci" exec="show homes" 2>/dev/null | grep "diag/asm/.*/${ASM_SID}$" | tr -d '[:space:]')
    fi
    if [ -n "$ASM_ADR_HOME" ] && [ -x "${ORACLE_HOME_GRID}/bin/orabase" ]; then
        GRID_BASE=$("${ORACLE_HOME_GRID}/bin/orabase" 2>/dev/null | tr -d '[:space:]')
        if [ -n "$GRID_BASE" ] && [ -f "${GRID_BASE}/${ASM_ADR_HOME}/trace/alert_${ASM_SID}.log" ]; then
            export ORA_ASM_ALERT_LOG="${GRID_BASE}/${ASM_ADR_HOME}/trace/alert_${ASM_SID}.log"
        fi
    fi

    # Filesystem fallback
    if [ -z "$ORA_ASM_ALERT_LOG" ]; then
        for _asm_dir in "${ORACLE_BASE}/diag/asm" /u01/app/grid/diag/asm /u01/app/oracle/diag/asm "${HOME}/OraBase/diag/asm"; do
            if [ -d "$_asm_dir" ]; then
                ORA_ASM_ALERT_LOG=$(find "$_asm_dir" -type f -name "alert_${ASM_SID}.log" 2>/dev/null | head -n 1)
                [ -n "$ORA_ASM_ALERT_LOG" ] && export ORA_ASM_ALERT_LOG && break
            fi
        done
        unset _asm_dir
    fi
fi

# 003.4 Set dynamic log aliases and print summary
if [ -n "$ORA_ALERT_LOG" ] && [ -f "$ORA_ALERT_LOG" ]; then
    alias al="tail -20f ${ORA_ALERT_LOG}"
    echo "ORA_ALERT_LOG     = $ORA_ALERT_LOG"
elif [ -n "$ORACLE_SID" ]; then
    echo "Warning: alert_${ORACLE_SID}.log not found."
fi

if [ -n "$ORA_LSNR_LOG" ] && [ -f "$ORA_LSNR_LOG" ]; then
    alias li="tail -20f ${ORA_LSNR_LOG}"
    echo "ORA_LSNR_LOG      = $ORA_LSNR_LOG"
else
    echo "Warning: Listener log ($ORA_LSNR_LOG) not found."
fi

if [ -n "$ORACLE_HOME_GRID" ]; then
    echo "ORACLE_HOME_GRID  = $ORACLE_HOME_GRID (SID: $ASM_SID)"
    if [ -n "$ORA_ASM_ALERT_LOG" ] && [ -f "$ORA_ASM_ALERT_LOG" ]; then
        alias ala="tail -20f ${ORA_ASM_ALERT_LOG}"
        echo "ORA_ASM_ALERT_LOG = $ORA_ASM_ALERT_LOG"
    else
        echo "Warning: ASM detected, but alert_${ASM_SID}.log not found."
    fi
fi

# 003.5 Oracle static aliases
alias lis='${ORACLE_HOME}/bin/lsnrctl status'
alias liss='${ORACLE_HOME}/bin/lsnrctl services'
alias en='env | grep ORA; env | grep PATH; ps -ef | grep [s]mon'
alias sq='en; sqlplus / as sysdba'

# Use ora_logon.sql from KRAYNOV directory if present, fallback to HOME
if [ -f "${KRA_DIR}/ora_logon.sql" ]; then
    alias sqa='en; sqlplus "/ as sysdba" @"${KRA_DIR}/ora_logon.sql"'
else
    alias sqa='en; sqlplus "/ as sysdba" @"${HOME}/ora_logon.sql"'
fi



# ==============================================================================
# 004. SET +x ON *.sh SCRIPTS AND ADD ~/KRAYNOV TO THE END OF $PATH
# ==============================================================================
if [ -d "$KRA_DIR" ]; then
    # Grant execute permission (+x) to all .sh files if not already executable
    for _kra_sh in "$KRA_DIR"/*.sh; do
        if [ -f "$_kra_sh" ] && [ ! -x "$_kra_sh" ]; then
            chmod +x "$_kra_sh" 2>/dev/null
        fi
    done
    unset _kra_sh

    # Add KRA_DIR to the end of PATH
    case ":$PATH:" in
        *":$KRA_DIR:"*) ;;
        *) PATH="$PATH:$KRA_DIR"; export PATH ;;
    esac
else
    echo "Warning: Directory $KRA_DIR does not exist."
fi






# ==============================================================================
# 005. UPDATE SHELL PROMPT (OS SHORT + VERSION + FULL PATH)
# ==============================================================================
HOST_PROMPT=$(hostname -s 2>/dev/null || hostname | cut -d. -f1)
USER_PROMPT=$(id -un 2>/dev/null || whoami)

if [ -n "$BASH_VERSION" ]; then
    # \w shows full path (with ~ for HOME); use $PWD instead of \w if you never want ~
    PS1="[$KRA_OS_TAG] ${USER_PROMPT}@${HOST_PROMPT}:\$PWD\$ "
else
    # Single quotes around $PWD ensure ksh/sh dynamically evaluates current directory on each prompt
    PS1="[$KRA_OS_TAG] ${USER_PROMPT}@${HOST_PROMPT}:"'$PWD'"$ "
fi
export PS1

unset AWK_CMD HOST_PROMPT USER_PROMPT
echo "Environment ($KRA_OS_TAG) loaded. Scripts dir: $KRA_DIR"



# ==============================================================================
# Author:      Alexey Kraynov
# Repository:  https://github.com/AlexeyKraynov/unix_oracle_profile_and_scripts
# Description: Cross-platform Oracle DBA environment loader and aliases
# ==============================================================================
