@echo off
setlocal

:: ==============================================================================
:: Author:      Alexey Kraynov
:: Repository:  https://github.com/AlexeyKraynov/unix_oracle_profile_and_scripts
:: Description: Analyzes last N lines of Oracle Listener log (defaults to
::              listener.log in script directory, 5000 lines) without Python.
::              Includes error summary by code and breakdown by client IP/Host.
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

powershell -NoProfile -ExecutionPolicy Bypass -Command "& ([ScriptBlock]::Create((Get-Content -LiteralPath '%~f0' | Select-Object -Skip 28) -join [Environment]::NewLine)) -TailLines %TAIL_LINES% -LogPath '%LSNR_LOG%'"
exit /b %errorlevel%

### --- POWERSHELL CODE BELOW (DO NOT REMOVE THIS LINE) --- ###
param(
    [int]$TailLines = 5000,
    [string]$LogPath
)

$hostName = $env:COMPUTERNAME
$osInfo = (Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue).Caption
if (-not $osInfo) { $osInfo = [System.Environment]::OSVersion.VersionString }

$lsnrName = [System.IO.Path]::GetFileNameWithoutExtension($LogPath).ToUpper()
$lsnrVer = 'Unknown (from file)'
$firstDate = $null
$lastDate = $null
$currentDate = $null
$actualLines = 0
$connectCount = 0
$refusedCount = 0

$errorStats = @{}
$topHosts = @{}
$topServices = @{}
$ipErrorStats = @{}

$blockHost = $null
$blockDate = $null
$pendingFatalCode = $null

$isoRe   = [regex]'^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})'
$clsRe   = [regex]'^(\d{2}-[A-Za-z]{3}-\d{4}\s+\d{2}:\d{2}:\d{2})'
$errRe   = [regex]'(TNS-\d+|ORA-\d+)'
$fatalRe = [regex]'Fatal NI connect error (\d+)'
$hostRe  = [regex]'\(HOST=([^)]+)\)'
$svcRe   = [regex]'\(SERVICE_NAME=([^)]+)\)'
$verRe   = [regex]'TNSLSNR for .*: Version\s+\S+'
$culture = [System.Globalization.CultureInfo]::InvariantCulture

function Add-IpError($ip, $code, $dt) {
    if ([string]::IsNullOrWhiteSpace($ip)) { $ip = 'Unknown / Local' }
    if (-not $ipErrorStats.ContainsKey($ip)) {
        $ipErrorStats[$ip] = [PSCustomObject]@{
            IP    = $ip
            Total = 0
            Codes = @{}
            First = $dt
            Last  = $dt
        }
    }
    $entry = $ipErrorStats[$ip]
    $entry.Total++
    if (-not $entry.Codes.ContainsKey($code)) { $entry.Codes[$code] = 0 }
    $entry.Codes[$code]++
    if ($null -ne $dt) {
        if ($null -eq $entry.First) { $entry.First = $dt }
        $entry.Last = $dt
    }
}

$lines = Get-Content -LiteralPath $LogPath -Tail $TailLines -ErrorAction Stop
foreach ($line in $lines) {
    $actualLines++

    $mVer = $verRe.Match($line)
    if ($mVer.Success) { $lsnrVer = $mVer.Value.Trim() }

    $newTimestamp = $false
    $mIso = $isoRe.Match($line)
    if ($mIso.Success) {
        try {
            $dt = [datetime]::ParseExact($mIso.Groups[1].Value, 'yyyy-MM-ddTHH:mm:ss', $culture)
            $currentDate = $dt
            if ($null -eq $firstDate) { $firstDate = $dt }
            $lastDate = $dt
            $newTimestamp = $true
        } catch {}
    } else {
        $mCls = $clsRe.Match($line)
        if ($mCls.Success) {
            try {
                $norm = ($mCls.Groups[1].Value -replace '\s+', ' ')
                $dt = [datetime]::ParseExact($norm, 'dd-MMM-yyyy HH:mm:ss', $culture)
                $currentDate = $dt
                if ($null -eq $firstDate) { $firstDate = $dt }
                $lastDate = $dt
                $newTimestamp = $true
            } catch {}
        }
    }

    if ($newTimestamp -and ($null -ne $blockDate) -and (($currentDate - $blockDate).TotalSeconds -gt 2)) {
        $blockHost = $null
        $pendingFatalCode = $null
    }

    $mHost = $hostRe.Match($line)
    if ($mHost.Success) {
        $blockHost = $mHost.Groups[1].Value
        $blockDate = $currentDate
        if ($null -ne $pendingFatalCode) {
            Add-IpError $blockHost $pendingFatalCode $currentDate
            $pendingFatalCode = $null
        }
    }

    if ($line -like '* establish *') {
        $connectCount++
        if ($mHost.Success) {
            $h = $mHost.Groups[1].Value
            if (-not $topHosts.ContainsKey($h)) { $topHosts[$h] = 0 }
            $topHosts[$h]++
        }
        $mSvc = $svcRe.Match($line)
        if ($mSvc.Success) {
            $s = $mSvc.Groups[1].Value
            if (-not $topServices.ContainsKey($s)) { $topServices[$s] = 0 }
            $topServices[$s]++
        }
        $blockHost = $null
        $pendingFatalCode = $null
    }

    if ($line -match 'TNS-12518|TNS-12514|TNS-12505|refused') {
        $refusedCount++
    }

    $mFatal = $fatalRe.Match($line)
    if ($mFatal.Success) {
        $fCode = 'NI-' + $mFatal.Groups[1].Value
        $blockHost = $null
        $blockDate = $currentDate
        $pendingFatalCode = $fCode

        if (-not $errorStats.ContainsKey($fCode)) {
            $errorStats[$fCode] = [PSCustomObject]@{
                Code    = $fCode
                Count   = 0
                First   = $currentDate
                Last    = $currentDate
                Example = $line.Trim()
            }
        }
        $errorStats[$fCode].Count++
        if ($null -ne $currentDate) {
            if ($null -eq $errorStats[$fCode].First) { $errorStats[$fCode].First = $currentDate }
            $errorStats[$fCode].Last = $currentDate
        }
    }

    foreach ($m in $errRe.Matches($line)) {
        $code = $m.Value
        if (-not $errorStats.ContainsKey($code)) {
            $errorStats[$code] = [PSCustomObject]@{
                Code    = $code
                Count   = 0
                First   = $currentDate
                Last    = $currentDate
                Example = $line.Trim()
            }
        }
        $errorStats[$code].Count++
        if ($null -ne $currentDate) {
            if ($null -eq $errorStats[$code].First) { $errorStats[$code].First = $currentDate }
            $errorStats[$code].Last = $currentDate
        }
        Add-IpError $blockHost $code $currentDate
    }
}

function Get-Diff($d1, $d2) {
    if ($null -ne $d1 -and $null -ne $d2) {
        $span = $d2 - $d1
        return ('{0}d {1}h {2}m' -f $span.Days, $span.Hours, $span.Minutes)
    }
    return 'N/A'
}

$runTime = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
$fStr = if ($null -ne $firstDate) { $firstDate.ToString('yyyy-MM-dd HH:mm:ss') } else { 'N/A' }
$lStr = if ($null -ne $lastDate)  { $lastDate.ToString('yyyy-MM-dd HH:mm:ss')  } else { 'N/A' }
$totalErr = ($errorStats.Values | Measure-Object -Property Count -Sum).Sum
if ($null -eq $totalErr) { $totalErr = 0 }
$sep = '=' * 120

Write-Output $sep
Write-Output ('ORACLE LISTENER LOG TAIL ANALYSIS | Run Date: {0}' -f $runTime)
Write-Output $sep
Write-Output ('Host / OS:       {0} | {1}' -f $hostName, $osInfo)
Write-Output ('Listener:        {0}' -f $lsnrName)
Write-Output ('LSNR Version:    {0}' -f $lsnrVer)
Write-Output ('Listener Log:    {0}' -f $LogPath)
Write-Output ('Analyzed Lines:  {0} (requested tail: {1})' -f $actualLines, $TailLines)
Write-Output ('Date Range:      {0}  --->  {1}  (Span: {2})' -f $fStr, $lStr, (Get-Diff $firstDate $lastDate))
Write-Output ('Connections:     {0} establish events | {1} refused/failed attempts' -f $connectCount, $refusedCount)
Write-Output ('Errors Summary:  {0} total occurrences across {1} unique error codes' -f $totalErr, $errorStats.Count)
Write-Output $sep

if ($errorStats.Count -eq 0) {
    Write-Output 'No TNS- or ORA- errors found in the analyzed tail.'
} else {
    Write-Output 'SECTION 1: ERRORS BY CODE'
    Write-Output ('-' * 120)
    Write-Output ('{0,-14} | {1,-8} | {2,-21} | {3,-21} | {4,-14} | {5}' -f 'Error Code', 'Count', 'First Appearance', 'Last Appearance', 'Duration', 'Example Line')
    Write-Output ('-' * 120)
    $sorted = $errorStats.Values | Sort-Object -Property Count -Descending
    foreach ($item in $sorted) {
        $eFirst = if ($null -ne $item.First) { $item.First.ToString('yyyy-MM-dd HH:mm:ss') } else { 'N/A' }
        $eLast  = if ($null -ne $item.Last)  { $item.Last.ToString('yyyy-MM-dd HH:mm:ss')  } else { 'N/A' }
        $dur    = Get-Diff $item.First $item.Last
        Write-Output ('{0,-14} | {1,-8} | {2,-21} | {3,-21} | {4,-14} | {5}' -f $item.Code, $item.Count, $eFirst, $eLast, $dur, $item.Example)
    }
}

if ($ipErrorStats.Count -gt 0) {
    Write-Output $sep
    Write-Output 'SECTION 2: ERRORS BY CLIENT IP / HOST'
    Write-Output ('-' * 120)
    Write-Output ('{0,-22} | {1,-8} | {2,-21} | {3,-21} | {4}' -f 'Client IP / Host', 'Errors', 'First Error', 'Last Error', 'Error Breakdown (Code: Count)')
    Write-Output ('-' * 120)
    $sortedIps = $ipErrorStats.Values | Sort-Object -Property Total -Descending
    foreach ($ipItem in $sortedIps) {
        $ipFirst = if ($null -ne $ipItem.First) { $ipItem.First.ToString('yyyy-MM-dd HH:mm:ss') } else { 'N/A' }
        $ipLast  = if ($null -ne $ipItem.Last)  { $ipItem.Last.ToString('yyyy-MM-dd HH:mm:ss')  } else { 'N/A' }
        $codePairs = @()
        foreach ($entry in ($ipItem.Codes.GetEnumerator() | Sort-Object Value -Descending)) {
            $codePairs += ('{0} ({1})' -f $entry.Key, $entry.Value)
        }
        $codesList = $codePairs -join ', '
        Write-Output ('{0,-22} | {1,-8} | {2,-21} | {3,-21} | {4}' -f $ipItem.IP, $ipItem.Total, $ipFirst, $ipLast, $codesList)
    }
}

if ($topHosts.Count -gt 0 -or $topServices.Count -gt 0) {
    Write-Output $sep
    $hostPairs = @()
foreach ($entry in ($topHosts.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 5)) {
$hostPairs += ('{0} ({1})' -f $entry.Key, $entry.Value)
}
$svcPairs = @()
foreach ($entry in ($topServices.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 5)) {
$svcPairs += ('{0} ({1})' -f $entry.Key, $entry.Value)
}
$topH = $hostPairs -join ', '
$topS = $svcPairs -join ', '
Write-Output ('Top Client IPs:  {0}' -f $(if ($topH) { $topH } else { 'N/A' }))
Write-Output ('Top Services:    {0}' -f $(if ($topS) { $topS } else { 'N/A' }))
}
Write-Output $sep
