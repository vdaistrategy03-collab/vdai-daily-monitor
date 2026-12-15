Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Get-KstNow {
    $timeZone = $null
    foreach ($timeZoneId in @("Korea Standard Time", "Asia/Seoul")) {
        try {
            $timeZone = [System.TimeZoneInfo]::FindSystemTimeZoneById($timeZoneId)
            break
        } catch {
        }
    }

    if (-not $timeZone) {
        throw "Unable to resolve the Korea Standard Time time zone."
    }

    return [System.TimeZoneInfo]::ConvertTime([DateTimeOffset]::UtcNow, $timeZone)
}

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRoot = Resolve-Path (Join-Path $scriptDir "..")
$repoRoot = $repoRoot.Path
. (Join-Path $scriptDir 'report_audit_common.ps1')
$logDir = if ($env:CODEX_LOG_DIR) { $env:CODEX_LOG_DIR } else { Join-Path $repoRoot "logs\cron" }
$retryStartedAtKst = Get-KstNow
$timestamp = $retryStartedAtKst.ToString("yyyy-MM-dd_HH-mm-ss", [System.Globalization.CultureInfo]::InvariantCulture)
$retryLog = Join-Path $logDir "retry_$timestamp.log"
$mainScript = Join-Path $scriptDir "run_daily_report.ps1"
$lockFile = Join-Path ([System.IO.Path]::GetTempPath()) "vdai-daily-monitor-cron.lock"

New-Item -ItemType Directory -Force -Path $logDir | Out-Null

function Write-RetryLog {
    param([string]$Message)
    $Message | Tee-Object -FilePath $retryLog -Append | Out-Null
}

function Test-TodaysRunSucceeded {
    $todayPrefix = "run_{0}_" -f ((Get-KstNow).ToString("yyyy-MM-dd", [System.Globalization.CultureInfo]::InvariantCulture))
    $todayLogs = Get-ChildItem -Path $logDir -Filter "$todayPrefix*.log" -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending

    foreach ($log in $todayLogs) {
        $text = Get-RunControlText -Path $log.FullName
        if (Test-PublishedRunLog $text) {
            Write-RetryLog ("[{0}] Found successful run: {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss K"), $log.Name)
            return $true
        }
    }

    return $false
}

function Test-ReportRunProcessActive {
    $processes = Get-CimInstance Win32_Process -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -and $_.CommandLine -match [regex]::Escape($mainScript) }
    return [bool]$processes
}

try {
    Write-RetryLog ("[{0}] Starting retry probe." -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss K"))

    if (Test-TodaysRunSucceeded) {
        Write-RetryLog ("[{0}] Daily report already succeeded today. Exiting." -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss K"))
        exit 0
    }

    $statePath = Join-Path $logDir 'monitor_status.json'
    if (Test-Path -LiteralPath $statePath) {
        $state = Get-Content -LiteralPath $statePath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($state.status -eq 'quota_blocked' -and $state.retry_after_utc -and [DateTimeOffset]::Parse($state.retry_after_utc) -gt [DateTimeOffset]::UtcNow) {
            Write-RetryLog "Usage quota cooldown active until $($state.retry_after_utc); report remains unpublished."
            exit 75
        }
    }

    if (Test-ReportRunProcessActive) {
        Write-RetryLog 'A report run is still active; retry deferred (not a publication success).'
        exit 0
    }

    # Main runner holds an exclusive OS handle; never delete its lock file.

    Write-RetryLog ("[{0}] No successful run found today. Starting retry." -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss K"))
    $resumeStamp=''
    $today=(Get-KstNow).ToString('yyyy-MM-dd')
    foreach($checkpointFile in @(Get-ChildItem -LiteralPath $logDir -Filter "checkpoint_${today}_*.json" -File | Sort-Object Name -Descending)) {
        try {
            $checkpoint=Get-Content -LiteralPath $checkpointFile.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
            if(-not $checkpoint.no_publish) { $resumeStamp=$checkpointFile.BaseName.Substring('checkpoint_'.Length);break }
        } catch { Write-RetryLog "Unreadable checkpoint skipped: $($checkpointFile.Name)" }
    }
    if($resumeStamp) {
        Write-RetryLog "Resuming same-day checkpoint $resumeStamp with original window and accumulated evidence."
        & powershell -NoProfile -ExecutionPolicy Bypass -File $mainScript -ResumeRun $resumeStamp
    } else {
        & powershell -NoProfile -ExecutionPolicy Bypass -File $mainScript
    }
    $exitCode = if ($LASTEXITCODE -ne $null) { $LASTEXITCODE } else { 0 }
    Write-RetryLog ("[{0}] Retry finished with exit code {1}." -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss K"), $exitCode)
    if ($exitCode -eq 0 -and -not (Test-TodaysRunSucceeded)) {
        Write-MonitorState -LogDir $logDir -ReportDate $retryStartedAtKst.ToString('yyyy-MM-dd') -Status 'unpublished' -Detail '재시도 종료 후에도 검증·게시 성공 기록 없음' -RunLog $retryLog
        exit 1
    }
    exit $exitCode
} catch {
    Write-RetryLog ("[{0}] Retry failed: {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss K"), $_.Exception.Message)
    exit 1
}
