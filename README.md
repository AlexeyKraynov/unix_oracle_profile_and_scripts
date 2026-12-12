<div align="center">

<!-- Header Banner / Badges -->
<img src="https://shields.io" alt="Oracle DBA Toolkit"/>
<img src="https://shields.io" alt="Linux"/>
<img src="https://shields.io" alt="Solaris"/>
<img src="https://shields.io" alt="AIX"/>
<img src="https://shields.io" alt="Shell"/>
<img src="https://shields.io" alt="Python"/>

# ??? Unix & Oracle DBA Profile & Diagnostic Scripts

**A lightweight, zero-dependency, cross-platform environment loader and diagnostic toolkit built for Oracle DBAs working across Linux, Solaris, and IBM AIX.**

[Features](#-key-features) • [Repository Structure](#-repository-structure) • [Quick Start](#-quick-start) • [Aliases & Environment](#-environment--aliases-kra_add_envsh) • [Log Analyzers](#-diagnostic-log-analyzers)

</div>

---

## ?? Overview

When managing heterogeneous enterprise Oracle environments—often under shared `oracle` OS accounts—modifying global `.bash_profile` or `.profile` files is frequently discouraged or overwritten. 

**`unix_oracle_profile_and_scripts`** solves this by providing a **single-command, non-intrusive session initializer** (`kra_add_env.sh`) paired with portable diagnostic tools inside `~/KRAYNOV`. It automatically detects the underlying OS, resolves Oracle ADR / Grid Infrastructure paths on the fly, sets up smart aliases, and gives you instant CLI visibility into database and listener health.

---

## ? Key Features

* ?? **True Cross-Platform Compatibility:** Written in strict POSIX `sh` with automatic OS detection (`Linux`, `SunOS` / Solaris, and `AIX`), handling OS-specific utility quirks (`nawk`, `/usr/xpg4/bin`, `/usr/sbin`, `svmon`, `errpt`, etc.).
* ? **Non-Intrusive Session Loading:** Activated via `. ~/kra_add_env.sh` without touching system profiles. Appends `~/KRAYNOV` to the **end** of `$PATH` so native Oracle and OS binaries are never shadowed.
* ?? **Auto-Discovery of Oracle & Grid Paths:** Automatically locates `alert_<SID>.log`, `listener.log`, and `+ASM` alert logs via SQL*Plus (`v$diag_info`), `lsnrctl`, `adrci`, and `/etc/oratab`—even when instances are down.
* ??? **Smart Dynamic Prompt (`PS1`):** Displays a concise OS tag, version (up to 5 chars), user, host, and full working directory:
  ```text
  [LIN 7.9] oracle@oradesk224:/home/oracle/KRAYNOV$
  [SOL 5.11] oracle@db-solaris:/export/home/oracle$
  [AIX 7.2] oracle@db-aix:/home/oracle$
  ```
* ?? **Zero-Dependency Log Analyzers:** Embedded Python (compatible with both **Python 2.7** and **Python 3.x**) parses alert and listener logs in milliseconds, extracting exact Release Updates (e.g., `19.28.0.0.0`), error timelines, connection spikes, and top client IPs.

---

## ?? Repository Structure

```text
~/
+-- kra_add_env.sh               # Main cross-platform environment & alias loader
+-- KRAYNOV/                     # Custom scripts folder (auto-added to end of $PATH)
    +-- check_alert.sh           # Oracle Database Alert Log tail analyzer
    +-- check_listener.sh        # Oracle TNS Listener Log tail analyzer
    +-- ora_logon.sql            # (Optional) Custom SQL*Plus session formatting script
```

---

## ?? Quick Start

### 1. Clone into the `oracle` user's home directory
```bash
cd ~
git clone https://github.com tmp_repo
mv tmp_repo/kra_add_env.sh ~/
mv tmp_repo/KRAYNOV ~/
rm -rf tmp_repo
```

### 2. Activate in your current terminal session
```bash
. ~/kra_add_env.sh
```
*(Note: The script automatically grants `+x` execution permissions to all `*.sh` files inside `~/KRAYNOV` upon loading).*

### 3. (Optional) Specify a custom Listener name
```bash
. ~/kra_add_env.sh LISTENER_SCAN1
```

---

## ?? Environment & Aliases (`kra_add_env.sh`)

### Dynamic Oracle & Grid Aliases

| Alias | Description | Auto-Detected Source |
| :--- | :--- | :--- |
| `al` | `tail -20f` on the active database `alert_<SID>.log` | `v$diag_info` / `$ORACLE_BASE` |
| `li` | `tail -20f` on the active `listener.log` | `lsnrctl status` / ADR |
| `ala` | `tail -20f` on the Grid Infrastructure `+ASM` alert log | `oratab` / `adrci` / `orabase` |
| `lis` | Shortcut for `$ORACLE_HOME/bin/lsnrctl status` | `$ORACLE_HOME` |
| `liss` | Shortcut for `$ORACLE_HOME/bin/lsnrctl services` | `$ORACLE_HOME` |
| `en` | Prints `ORA*` env vars, `PATH`, and running `smon` processes | Live OS environment |
| `sq` | Displays `en` summary and connects via `sqlplus / as sysdba` | `$ORACLE_HOME` |
| `sqa` | Runs `en` and connects to SQL*Plus executing `ora_logon.sql` | `~/KRAYNOV/ora_logon.sql` |

### Cross-Platform System Aliases

| Command | Linux (`LIN`) | Solaris (`SOL`) | IBM AIX (`AIX`) |
| :--- | :--- | :--- | :--- |
| **Disks** | `dfh` (`df -hT -x tmpfs`) | `dfh` (`df -h`) | `dfg` (`df -g`), `vgs`, `disks` |
| **Memory** | `mem` (`free -gh`) | `mem` (`prtdiag`) | `mem` (`svmon -G -O unit=GB`), `swap` |
| **Syslog** | `syslog` (`/var/log/messages`) | `syslog` (`/var/adm/messages`) | `syslog` (`errpt`), `errdetail` |
| **Ports** | `ports` (`ss -tulnp`) | `ports` (`netstat -an -P tcp`) | `ports` (`netstat -Aan \| grep LISTEN`) |
| **Top CPU/Mem**| `pscpu`, `psmem` | `psg` | `pscpu`, `psmem`, `top` (`topas`) |

> **Note on `NLS_DATE_FORMAT`:** `kra_add_env.sh` sets `NLS_DATE_FORMAT="YYYY/MM/DD HH24:MI:SS DY"` for clear timestamp output in SQL*Plus. Remember to run `unset NLS_DATE_FORMAT` before invoking `expdp` / `impdp` if required by your parameter files.

---

## ?? Diagnostic Log Analyzers

### 1. `check_alert.sh` — Database Alert Log Analyzer
Scans the tail of `alert_<SID>.log`, identifies the exact Oracle Database version and **Release Update (RU)** (via `v$instance.version_full`, `dba_registry_sqlpatch`, `alert.log` headers, or `opatch`), and aggregates all `ORA-` and `TNS-` errors with timestamps and duration.

```bash
check_alert.sh          # Analyzes the last 3,000 lines (default)
check_alert.sh 10000    # Analyzes the last 10,000 lines
```

**Sample Output:**
```text
========================================================================================================================
ORACLE ALERT LOG TAIL ANALYSIS | Run Date: 2026-12-12 13:54:28
========================================================================================================================
Host / OS:       oradesk224 | Oracle Linux Server 7.9 (5.4.17-2136.315.5.el7uek.x86_64)
DB Version:      Oracle Database 19c Enterprise Edition Release 19.0.0.0.0 - Production | RU: 19.28.0.0.0
Alert Log Path:  /home/oracle/app/oracle/diag/rdbms/ora224/ora224/trace/alert_ora224.log
Analyzed Lines:  3000 (requested tail: 3000)
Date Range:      2026-11-11 22:04:52  --->  2026-12-12 19:00:00  (Span: 30d 11h 55m)
Errors Summary:  94 total occurrences across 6 unique error codes
========================================================================================================================
Error Code     | Count    | First Appearance      | Last Appearance       | Duration       | Example Line
------------------------------------------------------------------------------------------------------------------------
TNS-12535      | 34       | 2026-11-11 22:04:52   | 2026-12-11 20:21:21   | 29d 22h 16m    | TNS-12535: TNS:operation timed out
ORA-00700      | 1        | 2026-12-11 18:03:20   | 2026-12-11 18:03:20   | 0d 0h 0m       | ORA-00700: soft internal error...
========================================================================================================================
```

---

### 2. `check_listener.sh` — TNS Listener Log Analyzer
Analyzes `listener.log` (supporting both ADR ISO-8601 and classic `DD-MON-YYYY` timestamps) to summarize connection volume, refused sessions, `TNS-`/`ORA-` errors, top connecting client IPs, and top requested service names.

```bash
check_listener.sh                     # Analyzes last 3,000 lines of LISTENER
check_listener.sh 10000               # Analyzes last 10,000 lines of LISTENER
check_listener.sh 5000 LISTENER_SCAN1 # Analyzes a specific listener
```

**Sample Output:**
```text
========================================================================================================================
ORACLE LISTENER LOG TAIL ANALYSIS | Run Date: 2026-12-12 14:05:10
========================================================================================================================
Host / OS:       oradesk224 | Oracle Linux Server 7.9 (5.4.17-2136.315.5.el7uek.x86_64)
Listener:        LISTENER (Uptime: 45 days 12 hr. 33 min. 10 sec)
LSNR Version:    TNSLSNR for Linux: Version 19.0.0.0.0 - Production
Listener Log:    /home/oracle/app/oracle/diag/tnslsnr/oradesk224/listener/trace/listener.log
Analyzed Lines:  3000 (requested tail: 3000)
Date Range:      2026-12-12 08:15:01  --->  2026-12-12 14:05:09  (Span: 0d 5h 50m)
Connections:     1420 establish events | 3 refused/failed attempts
Errors Summary:  3 total occurrences across 1 unique error codes
========================================================================================================================
Error Code     | Count    | First Appearance      | Last Appearance       | Duration       | Example Line
