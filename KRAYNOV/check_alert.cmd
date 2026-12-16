
@echo off
setlocal

:: ==============================================================================
:: Author:      Alexey Kraynov
:: Repository:  https://github.com/AlexeyKraynov/unix_oracle_profile_and_scripts
:: Description: Analyzes last N lines of Oracle Database alert log (defaults to
::              alert_db.log in current directory, 5000 lines), filters out
::              LOGMINER entries, and prints error analytics.
:: Usage:       check_alert.cmd [num_lines] [path_to_alert_log]
:: Example:     check_alert.cmd 10000 D:\oracle\diag\rdbms\orcl\alert_orcl.log
:: ==============================================================================

set "TAIL_LINES=%~1"
if "%TAIL_LINES%"=="" set "TAIL_LINES=5000"

set "ALERT_LOG=%~2"
if "%ALERT_LOG%"=="" set "ALERT_LOG=%~dp0alert_db.log"

if not exist "%ALERT_LOG%" (
    echo Error: Alert log not found at "%ALERT_LOG%".
    echo Usage: %~nx0 [num_lines] [path_to_alert_log]
    exit /b 1
)

powershell -NoProfile -ExecutionPolicy Bypass -Command ^
  "$tailLines = [int]'%TAIL_LINES%';" ^
  "$alertPath = '%ALERT_LOG%';" ^
  "$hostName = $env:COMPUTERNAME;" ^
  "$osInfo = (Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue).Caption;" ^
  "if (-not $osInfo) { $osInfo = [System.Environment]::OSVersion.VersionString };" ^
  "$dbVer = 'Offline / File Analysis Mode';" ^
  "$firstDate = $null; $lastDate = $null; $currentDate = $null;" ^
  "$actualLines = 0; $skippedLogminer = 0;" ^
  "$errorStats = @{};" ^
  "$isoRe = [regex]'^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})';" ^
  "$clsRe = [regex]'^([A-Z][a-z]{2}\s+[A-Z][a-z]{2}\s+\d{1,2}\s+\d{2}:\d{2}:\d{2}\s+\d{4})';" ^
  "$errRe = [regex]'(ORA-\d+|TNS-\d+)';" ^
  "$culture = [System.Globalization.CultureInfo]::InvariantCulture;" ^
  "" ^
  "$lines = Get-Content -Path $alertPath -Tail $tailLines -ErrorAction Stop;" ^
  "foreach ($line in $lines) {" ^
  "  if ($line -match 'LOGMINER') { $skippedLogminer++; continue }" ^
  "  $actualLines++;" ^
  "  $mIso = $isoRe.Match($line);" ^
  "  if ($mIso.Success) {" ^
  "    try {" ^
  "      $dt = [datetime]::ParseExact($mIso.Groups[1].Value, 'yyyy-MM-ddTHH:mm:ss', $culture);" ^
  "      $currentDate = $dt;" ^
  "      if ($null -eq $firstDate) { $firstDate = $dt };" ^
  "      $lastDate = $dt;" ^
  "    } catch {}" ^
  "  } else {" ^
  "    $mCls = $clsRe.Match($line);" ^
  "    if ($mCls.Success) {" ^
  "      try {" ^
  "        $norm = ($mCls.Groups[1].Value -replace '\s+', ' ');" ^
  "        $dt = [datetime]::ParseExact($norm, 'ddd MMM d HH:mm:ss yyyy', $culture);" ^
  "        $currentDate = $dt;" ^
  "        if ($null -eq $firstDate) { $firstDate = $dt };" ^
  "        $lastDate = $dt;" ^
  "      } catch {}" ^
  "    }" ^
  "  };" ^
  "  foreach ($m in $errRe.Matches($line)) {" ^
  "    $code = $m.Value;" ^
  "    if (-not $errorStats.ContainsKey($code)) {" ^
  "      $errorStats[$code] = [PSCustomObject]@{ Code = $code; Count = 0; First = $currentDate; Last = $currentDate; Example = $line.Trim() };" ^
  "    };" ^
  "    $errorStats[$code].Count++;" ^
  "    if ($null -ne $currentDate) {" ^
  "      if ($null -eq $errorStats[$code].First) { $errorStats[$code].First = $currentDate };" ^
  "      $errorStats[$code].Last = $currentDate;" ^
  "    };" ^
  "  };" ^
  "};" ^
  "" ^
  "function Get-Diff($d1, $d2) {" ^
  "  if ($null -ne $d1 -and $null -ne $d2) {" ^
  "    $span = $d2 - $d1;" ^
  "    return ('{0}d {1}h {2}m' -f $span.Days, $span.Hours, $span.Minutes);" ^
  "  };" ^
  "  return 'N/A';" ^
  "};" ^
  "" ^
  "$runTime = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss');" ^
  "$fStr = if ($null -ne $firstDate) { $firstDate.ToString('yyyy-MM-dd HH:mm:ss') } else { 'N/A' };" ^
  "$lStr = if ($null -ne $lastDate)  { $lastDate.ToString('yyyy-MM-dd HH:mm:ss')  } else { 'N/A' };" ^
  "$totalErr = ($errorStats.Values | Measure-Object -Property Count -Sum).Sum;" ^
  "if ($null -eq $totalErr) { $totalErr = 0 };" ^
  "$sep = '=' * 120;" ^
  "" ^
  "Write-Output $sep;" ^
  "Write-Output ('ORACLE ALERT LOG TAIL ANALYSIS | Run Date: {0}' -f $runTime);" ^
  "Write-Output $sep;" ^
  "Write-Output ('Host / OS:       {0} | {1}' -f $hostName, $osInfo);" ^
  "Write-Output ('Alert Log Path:  {0}' -f $alertPath);" ^
  "Write-Output ('Analyzed Lines:  {0} (requested tail: {1}, filtered LOGMINER: {2})' -f $actualLines, $tailLines, $skippedLogminer);" ^
  "Write-Output ('Date Range:      {0}  --->  {1}  (Span: {2})' -f $fStr, $lStr, (Get-Diff $firstDate $lastDate));" ^
  "Write-Output ('Errors Summary:  {0} total occurrences across {1} unique error codes' -f $totalErr, $errorStats.Count);" ^
  "Write-Output $sep;" ^
  "" ^
  "if ($errorStats.Count -eq 0) {" ^
  "  Write-Output 'No ORA- or TNS- errors found in the analyzed tail.';" ^
  "} else {" ^
  "  Write-Output ('{0,-14} | {1,-8} | {2,-21} | {3,-21} | {4,-14} | {5}' -f 'Error Code', 'Count', 'First Appearance', 'Last Appearance', 'Duration', 'Example Line');" ^
  "  Write-Output ('-' * 120);" ^
  "  $sorted = $errorStats.Values | Sort-Object -Property Count -Descending;" ^
  "  foreach ($item in $sorted) {" ^
  "    $eFirst = if ($null -ne $item.First) { $item.First.ToString('yyyy-MM-dd HH:mm:ss') } else { 'N/A' };" ^
  "    $eLast  = if ($null -ne $item.Last)  { $item.Last.ToString('yyyy-MM-dd HH:mm:ss')  } else { 'N/A' };" ^
  "    $dur    = Get-Diff $item.First $item.Last;" ^
  "    Write-Output ('{0,-14} | {1,-8} | {2,-21} | {3,-21} | {4,-14} | {5}' -f $item.Code, $item.Count, $eFirst, $eLast, $dur, $item.Example);" ^
  "  };" ^
  "};" ^
  "Write-Output $sep;"

endlocal
