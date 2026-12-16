
@echo off
setlocal

:: ==============================================================================
:: Author:      Alexey Kraynov
:: Repository:  https://github.com/AlexeyKraynov/unix_oracle_profile_and_scripts
:: Description: Analyzes last N lines of Oracle Listener log (defaults to
::              listener.log in script directory, 5000 lines) without Python.
:: Usage:       check_listener.cmd [num_lines] [path_to_listener_log]
:: Example:     check_listener.cmd 10000 D:\oracle\diag\tnslsnr\host\listener\trace\listener.log
:: ==============================================================================

set "TAIL_LINES=%~1"
if "%TAIL_LINES%"=="" set "TAIL_LINES=5000"

set "LSNR_LOG=%~2"
if "%LSNR_LOG%"=="" set "LSNR_LOG=%~dp0listener.log"

if not exist "%LSNR_LOG%" (
    echo Error: Listener log not found at "%LSNR_LOG%".
    echo Usage: %~nx0 [num_lines] [path_to_listener_log]
    exit /b 1
)

powershell -NoProfile -ExecutionPolicy Bypass -Command ^
  "$tailLines = [int]'%TAIL_LINES%';" ^
  "$logPath = '%LSNR_LOG%';" ^
  "$hostName = $env:COMPUTERNAME;" ^
  "$osInfo = (Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue).Caption;" ^
  "if (-not $osInfo) { $osInfo = [System.Environment]::OSVersion.VersionString };" ^
  "$lsnrName = [System.IO.Path]::GetFileNameWithoutExtension($logPath).ToUpper();" ^
  "$lsnrVer = 'Unknown (from file)';" ^
  "$firstDate = $null; $lastDate = $null; $currentDate = $null;" ^
  "$actualLines = 0; $connectCount = 0; $refusedCount = 0;" ^
  "$errorStats = @{}; $topHosts = @{}; $topServices = @{};" ^
  "$isoRe  = [regex]'^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})';" ^
  "$clsRe  = [regex]'^(\d{2}-[A-Za-z]{3}-\d{4}\s+\d{2}:\d{2}:\d{2})';" ^
  "$errRe  = [regex]'(TNS-\d+|ORA-\d+)';" ^
  "$hostRe = [regex]'\(HOST=([^)]+)\)';" ^
  "$svcRe  = [regex]'\(SERVICE_NAME=([^)]+)\)';" ^
  "$verRe  = [regex]'TNSLSNR for .*: Version\s+\S+';" ^
  "$culture = [System.Globalization.CultureInfo]::InvariantCulture;" ^
  "" ^
  "$lines = Get-Content -Path $logPath -Tail $tailLines -ErrorAction Stop;" ^
  "foreach ($line in $lines) {" ^
  "  $actualLines++;" ^
  "  $mVer = $verRe.Match($line);" ^
  "  if ($mVer.Success) { $lsnrVer = $mVer.Value.Trim() };" ^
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
  "        $dt = [datetime]::ParseExact($norm, 'dd-MMM-yyyy HH:mm:ss', $culture);" ^
  "        $currentDate = $dt;" ^
  "        if ($null -eq $firstDate) { $firstDate = $dt };" ^
  "        $lastDate = $dt;" ^
  "      } catch {}" ^
  "    }" ^
  "  };" ^
  "  if ($line -like '* establish *') {" ^
  "    $connectCount++;" ^
  "    $mHost = $hostRe.Match($line);" ^
  "    if ($mHost.Success) {" ^
  "      $h = $mHost.Groups[1].Value;" ^
  "      if (-not $topHosts.ContainsKey($h)) { $topHosts[$h] = 0 };" ^
  "      $topHosts[$h]++;" ^
  "    };" ^
  "    $mSvc = $svcRe.Match($line);" ^
  "    if ($mSvc.Success) {" ^
  "      $s = $mSvc.Groups[1].Value;" ^
  "      if (-not $topServices.ContainsKey($s)) { $topServices[$s] = 0 };" ^
  "      $topServices[$s]++;" ^
  "    };" ^
  "  };" ^
  "  if ($line -match 'TNS-12518|TNS-12514|TNS-12505|refused') {" ^
  "    $refusedCount++;" ^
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
  "Write-Output ('ORACLE LISTENER LOG TAIL ANALYSIS | Run Date: {0}' -f $runTime);" ^
  "Write-Output $sep;" ^
  "Write-Output ('Host / OS:       {0} | {1}' -f $hostName, $osInfo);" ^
  "Write-Output ('Listener:        {0}' -f $lsnrName);" ^
  "Write-Output ('LSNR Version:    {0}' -f $lsnrVer);" ^
  "Write-Output ('Listener Log:    {0}' -f $logPath);" ^
  "Write-Output ('Analyzed Lines:  {0} (requested tail: {1})' -f $actualLines, $tailLines);" ^
  "Write-Output ('Date Range:      {0}  --->  {1}  (Span: {2})' -f $fStr, $lStr, (Get-Diff $firstDate $lastDate));" ^
  "Write-Output ('Connections:     {0} establish events | {1} refused/failed attempts' -f $connectCount, $refusedCount);" ^
  "Write-Output ('Errors Summary:  {0} total occurrences across {1} unique error codes' -f $totalErr, $errorStats.Count);" ^
  "Write-Output $sep;" ^
  "" ^
  "if ($errorStats.Count -eq 0) {" ^
  "  Write-Output 'No TNS- or ORA- errors found in the analyzed tail.';" ^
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
  "" ^
  "if ($topHosts.Count -gt 0 -or $topServices.Count -gt 0) {" ^
  "  Write-Output ('-' * 120);" ^
  "  $topH = ($topHosts.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 5 | ForEach-Object { '{0} ({1})' -f $_.Key, $_.Value }) -join ', ';" ^
  "  $topS = ($topServices.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 5 | ForEach-Object { '{0} ({1})' -f $_.Key, $_.Value }) -join ', ';" ^
  "  Write-Output ('Top Client IPs:  {0}' -f $(if ($topH) { $topH } else { 'N/A' }));" ^
  "  Write-Output ('Top Services:    {0}' -f $(if ($topS) { $topS } else { 'N/A' }));" ^
  "};" ^
  "Write-Output $sep;"

endlocal

