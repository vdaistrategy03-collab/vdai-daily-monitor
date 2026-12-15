param([switch]$PrepareOnly,[switch]$NoPublish,[string]$PublishValidatedRun='',[string]$ResumeRun='',[switch]$LibraryOnly)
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

$env:TZ = if ($env:TZ) { $env:TZ } else { "Asia/Seoul" }

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRoot = Resolve-Path (Join-Path $scriptDir "..")
$repoRoot = $repoRoot.Path
. (Join-Path $scriptDir 'report_audit_common.ps1')
. (Join-Path $scriptDir 'report_storage.ps1')
. (Join-Path $scriptDir 'discovery_common.ps1')
. (Join-Path $scriptDir 'monitor_progress.ps1')
. (Join-Path $scriptDir 'monitor_execution.ps1')
. (Join-Path $scriptDir 'monitor_efficiency.ps1')
$runStartedAtKst = Get-KstNow
$actualStartedAtKst = $runStartedAtKst
if($ResumeRun) {
    if($PublishValidatedRun -or $PrepareOnly -or $ResumeRun -notmatch '^\d{4}-\d{2}-\d{2}_\d{2}-\d{2}-\d{2}$') { throw 'Invalid resume invocation.' }
    if($ResumeRun.Substring(0,10) -ne $actualStartedAtKst.ToString('yyyy-MM-dd')) { throw 'Only same-KST-day checkpoints can be resumed.' }
    $resumeTime=[datetime]::ParseExact($ResumeRun,'yyyy-MM-dd_HH-mm-ss',[cultureinfo]::InvariantCulture)
    $runStartedAtKst=[DateTimeOffset]::new($resumeTime,[TimeSpan]::FromHours(9))
}
if($PublishValidatedRun) {
    if($PublishValidatedRun -notmatch '^\d{4}-\d{2}-\d{2}_\d{2}-\d{2}-\d{2}$') { throw 'Invalid validated run stamp.' }
    $originalTime=[datetime]::ParseExact($PublishValidatedRun,'yyyy-MM-dd_HH-mm-ss',[cultureinfo]::InvariantCulture)
    $runStartedAtKst=[DateTimeOffset]::new($originalTime,[TimeSpan]::FromHours(9))
}
$reportDate = $runStartedAtKst.ToString("yyyy-MM-dd", [System.Globalization.CultureInfo]::InvariantCulture)
$runStartedAtKstText = $runStartedAtKst.ToString("yyyy-MM-dd HH:mm:ss 'KST'", [System.Globalization.CultureInfo]::InvariantCulture)

$logDir = if ($env:CODEX_LOG_DIR) { $env:CODEX_LOG_DIR } else { Join-Path $repoRoot "logs\cron" }
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$timestamp = $runStartedAtKst.ToString("yyyy-MM-dd_HH-mm-ss", [System.Globalization.CultureInfo]::InvariantCulture)
$runLog = Join-Path $logDir "run_$timestamp.log"
$draftDir = Join-Path $logDir "drafts\$timestamp"
$reportOutputDir = Join-Path $draftDir 'new_features'
$initialReportOutputDir = $reportOutputDir
$script:lockStream = $null

function Write-RunLog {
    param([string]$Message)
    $Message | Tee-Object -FilePath $runLog -Append | Out-Null
}

function Resolve-CodexBinary {
    if ($env:CODEX_BIN) {
        return $env:CODEX_BIN
    }

    $userProfile = if ($env:USERPROFILE) { $env:USERPROFILE } else { [Environment]::GetFolderPath("UserProfile") }
    if (-not $userProfile) {
        Write-RunLog "Unable to resolve user profile path; falling back to PATH lookup for codex."
        return "codex"
    }

    $extensionRoot = Join-Path $userProfile ".vscode\extensions"
    $extensionCodexBins = @()
    if (Test-Path $extensionRoot) {
        $extensionCodexBins = @(Get-ChildItem -Path $extensionRoot -Directory -Filter "openai.chatgpt-*-win32-x64" -ErrorAction SilentlyContinue |
            ForEach-Object { Join-Path $_.FullName "bin\windows-x86_64\codex.exe" } |
            Where-Object { Test-Path $_ } |
            Sort-Object { [version]([regex]::Match($_, 'openai\.chatgpt-([\d.]+)-win32-x64').Groups[1].Value) } -Descending)
    }

    if ($extensionCodexBins.Count -gt 0) {
        return $extensionCodexBins[0]
    }

    return "codex"
}

$codexBin = Resolve-CodexBinary
$promptFile = if ($env:CODEX_PROMPT_FILE) { $env:CODEX_PROMPT_FILE } else { Join-Path $repoRoot "docs\codex_cron_daily_tv_monitor.md" }
$validateReportScript = Join-Path $repoRoot "scripts\validate_report_format.ps1"
$validateReportImagesScript = Join-Path $repoRoot "scripts\validate_report_images.ps1"
$validateReportContextScript = Join-Path $repoRoot "scripts\validate_report_context.ps1"
$validateCoverageHandoffScript = Join-Path $repoRoot "scripts\validate_coverage_handoff.ps1"
$validateEvidenceScript = Join-Path $repoRoot 'scripts\validate_report_evidence.ps1'
$historyScript = Join-Path $repoRoot 'scripts\build_report_history.ps1'
$historyPath = Join-Path $logDir "history_$timestamp.json"
$evidencePath = Join-Path $logDir "evidence_$timestamp.json"
$checkpointPath = Join-Path $logDir "checkpoint_$timestamp.json"
$discoveryPath = Join-Path $logDir "discovery_$timestamp.json"
$discoveryBuilder = Join-Path $scriptDir 'build_discovery_inputs.ps1'
$discoveryValidator = Join-Path $scriptDir 'validate_discovery_evidence.ps1'
$script:quotaBlocked = $false
$script:publishSucceeded = $false
$script:stepSequence = 0
$reasoningEffort = if ($env:CODEX_REASONING_EFFORT) { $env:CODEX_REASONING_EFFORT } else { 'high' }
if($reasoningEffort -notin @('low','medium','high','xhigh')) { throw 'Unsupported CODEX_REASONING_EFFORT.' }
. (Join-Path $scriptDir 'resolve_terra_model.ps1')
$codexSandbox = if ($env:CODEX_SANDBOX_MODE) { $env:CODEX_SANDBOX_MODE } else { "danger-full-access" }
$remoteUrl = if ($env:REMOTE_URL) { $env:REMOTE_URL } else { "https://github.com/vdaistrategy03-collab/vdai-daily-monitor.git" }
$branch = if ($env:BRANCH) { $env:BRANCH } else { "main" }
$authFile = if ($env:GITHUB_AUTH_FILE) { $env:GITHUB_AUTH_FILE } else { Join-Path $repoRoot ".github-auth.local" }
$gitBin = if ($env:GIT_BIN) { $env:GIT_BIN } elseif (Test-Path "C:\Program Files\Git\cmd\git.exe") { "C:\Program Files\Git\cmd\git.exe" } else { "git" }
$tempRoot = [System.IO.Path]::GetTempPath()
$codexMaxAttempts = if ($env:CODEX_MAX_ATTEMPTS) { [int]$env:CODEX_MAX_ATTEMPTS } else { 3 }
$codexTimeoutMinutes = if ($env:CODEX_TIMEOUT_MINUTES) { [int]$env:CODEX_TIMEOUT_MINUTES } else { 20 }
$workflowMinutes = if ($env:CODEX_WORKFLOW_MINUTES) { [int]$env:CODEX_WORKFLOW_MINUTES } else { 240 }
$workBatchSize = if ($env:CODEX_WORK_BATCH_SIZE) { [int]$env:CODEX_WORK_BATCH_SIZE } else { 30 }
if($workflowMinutes -lt 1 -or $workBatchSize -lt 1 -or $workBatchSize -gt 30 -or $codexMaxAttempts -lt 1) { throw 'Invalid workflow limits.' }

$lastMessage = Join-Path $logDir "last_message_$timestamp.txt"
$lockFile = Join-Path $tempRoot "vdai-daily-monitor-cron.lock"
$instance = "{0}-{1}" -f ([DateTimeOffset]::Now.ToUnixTimeSeconds()), $PID
$gitDir = if ($env:TV_AI_DAILY_GIT_DIR) { $env:TV_AI_DAILY_GIT_DIR } else { Join-Path $tempRoot "tv-ai-daily-git-$instance" }
$workDir = if ($env:TV_AI_DAILY_WORK_DIR) { $env:TV_AI_DAILY_WORK_DIR } else { Join-Path $tempRoot "tv-ai-daily-worktree-$instance" }
$askpassScript = $null
$script:ownedTemporaryDirectories = @()

function Test-TransientNetworkError {
    param([string]$Output)
    $text = $Output.ToLowerInvariant()
    return $text.Contains("could not resolve host") -or
        $text.Contains("failed to connect") -or
        $text.Contains("operation timed out") -or
        $text.Contains("connection timed out") -or
        $text.Contains("connection reset") -or
        $text.Contains("empty reply from server") -or
        $text.Contains("the remote end hung up unexpectedly") -or
        $text.Contains("remote helper 'https' aborted session") -or
        $text.Contains("stream disconnected") -or
        $text.Contains("reconnecting") -or
        $text.Contains("thread") -and $text.Contains("not found") -or
        $text.Contains("http 5")
}

function Invoke-WithRetry {
    param(
        [string]$Label,
        [scriptblock]$Command
    )

    $delays = if($LibraryOnly){@(0,3,8)}else{@(0, 10, 30, 60, 120, 240, 300)}
    $attempt = 1
    $lastExit = 0

    foreach ($delay in $delays) {
        if ($delay -gt 0) {
            Start-Sleep -Seconds $delay
        }

        $previousErrorActionPreference = $ErrorActionPreference
        $ErrorActionPreference = "Continue"
        try {
            $output = & $Command 2>&1 | Out-String
            $lastExit = if ($LASTEXITCODE -ne $null) { $LASTEXITCODE } else { 0 }
        } finally {
            $ErrorActionPreference = $previousErrorActionPreference
        }

        if ($lastExit -eq 0) {
            if ($output.Trim().Length -gt 0) {
                Write-RunLog $output.TrimEnd()
            }
            return
        }

        Write-RunLog ("{0} attempt {1} failed: {2}" -f $Label, $attempt, $output.TrimEnd())
        if (-not (Test-TransientNetworkError $output)) {
            throw "$Label failed with exit code $lastExit"
        }

        $attempt++
    }

    throw "$Label failed with exit code $lastExit"
}

function Import-GitHubAuth {
    if (-not (Test-Path $authFile)) {
        return
    }

    foreach ($line in Get-Content $authFile) {
        if ($line -match "^\s*$" -or $line -match "^\s*#") {
            continue
        }
        $parts = $line -split "=", 2
        if ($parts.Count -ne 2) {
            continue
        }
        $name = $parts[0].Trim()
        $value = $parts[1].Trim()
        if ($name) {
            Set-Item -Path "Env:$name" -Value $value
        }
    }

    if (-not $env:GITHUB_ID) {
        if ($env:GITHUB_USER) {
            $env:GITHUB_ID = $env:GITHUB_USER
        } elseif ($env:GITHUB_USERNAME) {
            $env:GITHUB_ID = $env:GITHUB_USERNAME
        } else {
            $env:GITHUB_ID = "x-access-token"
        }
    }

    if (-not $env:GITHUB_PAT -and $env:GITHUB_TOKEN) {
        $env:GITHUB_PAT = $env:GITHUB_TOKEN
    }

    if (-not $env:GITHUB_PAT) {
        Write-RunLog "GitHub auth file exists but no token was found in $authFile"
        return
    }

    $askpassScript = Join-Path $tempRoot "tv-ai-daily-askpass-$($PID).cmd"
    Set-Content -Path $askpassScript -Encoding ASCII -Value @(
        "@echo off",
        "echo %1 | findstr /I Username >nul",
        "if %ERRORLEVEL%==0 (echo %GITHUB_ID%& exit /b 0)",
        "echo %1 | findstr /I Password >nul",
        "if %ERRORLEVEL%==0 (echo %GITHUB_PAT%& exit /b 0)",
        "echo."
    )
    $script:askpassScript = $askpassScript
    $env:GIT_ASKPASS = $askpassScript
    $env:GIT_TERMINAL_PROMPT = "0"
    $env:GCM_INTERACTIVE = "Never"
}

function Invoke-Git {
    & $gitBin @args
}

function ConvertTo-CommandLineArg {
    param([string]$Value)
    if ($Value -notmatch '[\s"]') {
        return $Value
    }
    return '"' + ($Value -replace '\\(?=\\*")', '$0\' -replace '"', '\"') + '"'
}

function Invoke-ReportStep {
    param([string]$Name,[string[]]$Arguments,[int]$Attempts=1)
    $script:stepSequence++
    for($tryNumber=1;$tryNumber -le $Attempts;$tryNumber++) {
        $prefix=Join-Path $logDir ("step_${timestamp}_${Name}_${PID}_$($script:stepSequence)_$tryNumber")
        $result=Invoke-MonitorProcess -FileName 'powershell.exe' -Arguments (@('-NoProfile','-ExecutionPolicy','Bypass')+$Arguments) -WorkingDirectory $repoRoot -LogPrefix $prefix
        Write-RunLog "step=$Name attempt=$tryNumber exit_code=$($result.exit_code) stdout=$($result.stdout_path) stderr=$($result.stderr_path)"
        if($result.detail){Write-RunLog $result.detail}
        if($result.exit_code -eq 0){return}
    }
    throw "Step $Name failed (exit $($result.exit_code)). $($result.detail) [stderr: $($result.stderr_path)]"
}

function Invoke-CodexExec {
    param(
        [string]$Prompt,
        [int]$Attempt = 1
    )

    $currentBin=Resolve-CodexBinary
    if($currentBin -ne $codexBin) {
        $script:codexBin=$currentBin
        if($autoTerra){$script:model=Select-LatestTerra -Models @(Get-TerraCatalog $currentBin) -Effort $reasoningEffort}
        Write-RunLog "Codex extension changed between work passes: binary=$codexBin model=$model"
    }
    $attemptTracePath = Join-Path $logDir "events_${timestamp}_attempt_${Attempt}.jsonl"
    $script:executionTracePath = Join-Path $logDir "events_${timestamp}_all.jsonl"
    New-Item -ItemType Directory -Path $script:reportOutputDir -Force | Out-Null
    $Prompt=$Prompt.Replace($initialReportOutputDir,$script:reportOutputDir)
    $Prompt += "`nRead-only cumulative LIVE trace: $script:executionTracePath. Never read it in full or modify it. Progress helper parses it for you. Record exact tool input queries in evidence.`n"
    $arguments = @(
        "--enable", "respect_system_proxy",
        "--search",
        "--ask-for-approval", "never",
        "--sandbox", $codexSandbox,
        "exec",
        "--json",
        "-C", $repoRoot,
        "-m", $model,
        "-c", "model_reasoning_effort=$reasoningEffort",
        "-c", "approval_policy=never",
        "-c", "project_doc_max_bytes=16384",
        "--color", "never",
        "-o", (Join-Path $logDir "last_message_${timestamp}_attempt_${Attempt}.txt"),
        "-"
    )

    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $codexBin
    $psi.Arguments = ($arguments | ForEach-Object { ConvertTo-CommandLineArg $_ }) -join " "
    $psi.WorkingDirectory = $repoRoot
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8

    $process = [System.Diagnostics.Process]::new()
    $process.StartInfo = $psi
    try { [void]$process.Start() }
    catch { Write-RunLog "Codex process start failed: $($_.Exception.Message)"; $process.Dispose(); return 1 }

    $stderrTask = $process.StandardError.ReadToEndAsync()
    $traceWriter=[IO.StreamWriter]::new($attemptTracePath,$false,[Text.UTF8Encoding]::new($false))
    $allTraceWriter=[IO.StreamWriter]::new($script:executionTracePath,$true,[Text.UTF8Encoding]::new($false))
    $traceWriter.AutoFlush=$true
    $allTraceWriter.AutoFlush=$true
    $lineTask=$process.StandardOutput.ReadLineAsync()
    $promptBytes = [System.Text.Encoding]::UTF8.GetBytes($Prompt)
    $deadline=[DateTime]::UtcNow.AddSeconds([Math]::Min($codexTimeoutMinutes*60,$script:passRemainingSeconds))
    try {
        try {
            $process.StandardInput.BaseStream.Write($promptBytes, 0, $promptBytes.Length)
            $process.StandardInput.Close()
        } catch {
            if(-not $process.WaitForExit(3000)){ $process.Kill();$process.WaitForExit() }
            $startupError=$stderrTask.Result
            [IO.File]::WriteAllText((Join-Path $logDir "codex_${timestamp}_attempt_${Attempt}.stderr.txt"),$startupError)
            throw "Codex input pipe closed (exit $($process.ExitCode)): $($startupError.Substring(0,[Math]::Min(600,$startupError.Length)))"
        }
        while($true) {
            if($lineTask.Wait(250)) {
                $line=$lineTask.Result
                if($null -eq $line) { break }
                $traceWriter.WriteLine($line)
                # Keep exact external-search events in a small cumulative audit stream.
                # Complete unfiltered tool events remain in attemptTracePath.
                if($line -match '"type"\s*:\s*"(?:web_search|mcp_tool_call)"') {
                    $event=$line | ConvertFrom-Json
                    if($event.type -eq 'item.completed' -and $event.item.type -in @('web_search','mcp_tool_call')) { $allTraceWriter.WriteLine($line) }
                }
                $lineTask=$process.StandardOutput.ReadLineAsync()
            }
            if([DateTime]::UtcNow -ge $deadline) {
                if(-not $process.HasExited) {
                    try { & taskkill.exe /PID $process.Id /T /F *> $null }
                    catch { if(-not $process.HasExited){ throw } }
                }
                Write-RunLog "Codex attempt $Attempt timed out; partial trace preserved."
                return 124
            }
        }
        $process.WaitForExit()
    } finally { $traceWriter.Dispose(); $allTraceWriter.Dispose() }
    $stdout = [string](Get-Content -LiteralPath $attemptTracePath -Raw -Encoding UTF8)
    $stderr = $stderrTask.Result
    if ($process.ExitCode -ne 0 -and $autoTerra -and $lastSuccessfulTerra -and $model -ne $lastSuccessfulTerra -and
        ($stdout + "`n" + $stderr) -match '(?i)model_not_found|model[^\r\n]*(not supported|not found|does not exist|not available|do not have access)') {
        Write-RunLog "Model unavailable: $model; next attempt will use last successful Terra: $lastSuccessfulTerra"
        $script:model = $lastSuccessfulTerra
    }
    # Successful runs may quote older quota failures while reviewing execution history.
    $script:quotaBlocked = ($process.ExitCode -ne 0) -and (Test-QuotaFailure ($stdout + "`n" + $stderr))
    # Tool bodies stay in JSONL; the control log must not embed previous logs recursively.
    Write-RunLog "attempt_trace=$attemptTracePath"
    [IO.File]::WriteAllText((Join-Path $logDir "codex_${timestamp}_attempt_${Attempt}.stderr.txt"),$stderr,[Text.UTF8Encoding]::new($true))
    if ($stderr.Trim().Length -gt 0) {
        $tail=$stderr.TrimEnd(); if($tail.Length -gt 1500){$tail=$tail.Substring($tail.Length-1500)}
        Write-RunLog $tail
    }

    if ($script:quotaBlocked) { return 75 }
    return $process.ExitCode
}

function Invoke-CodexExecWithRetry {
    param([string]$Prompt)
    $script:executionTracePath=Join-Path $logDir "events_${timestamp}_all.jsonl"
    if(-not (Test-Path -LiteralPath $script:executionTracePath)) { [IO.File]::WriteAllText($script:executionTracePath,'',[Text.UTF8Encoding]::new($false)) }
    $workDir=Join-Path $draftDir 'work'
    New-Item -ItemType Directory -Path $workDir -Force | Out-Null
    $newEvidence=-not (Test-Path -LiteralPath $evidencePath)
    if($newEvidence) {
        $history=Get-Content -LiteralPath $historyPath -Raw -Encoding UTF8 | ConvertFrom-Json
        [ordered]@{schema_version=1;run_end_kst=$runStartedAtKst.ToString("yyyy-MM-dd HH:mm 'KST'");published_commit=$history.published_commit;discovery_input_sha256=$script:discoveryHash;items=@();entity_review=@();coverage=@();fallbacks=@();feed_triage=@();discovery_candidates=@();followups=@()} | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $evidencePath -Encoding UTF8
    }
    if($newEvidence){ Write-RunLog (Import-MonitorPriorTriage -LogDir $logDir -InputPath $discoveryPath -EvidencePath $evidencePath) }
    $selectionCounts=@{}
    $getProgress={ $repaired=Repair-MonitorSearchRows -EvidencePath $evidencePath -TracePath $script:executionTracePath; if($repaired){Write-RunLog "normalized_search_rows=$repaired"}; Get-MonitorProgress -InputPath $discoveryPath -EvidencePath $evidencePath -TracePath $script:executionTracePath }
    $runPass={
        param($pass,$phase,$progress,$validationError,$remainingSeconds)
        $script:passRemainingSeconds=$remainingSeconds
        $packetPath=Join-Path $workDir ("packet_{0:D3}.json" -f $pass)
        $tasks=@($progress.pending | Sort-Object { $key=$_.kind+'|'+$_.id+'|'+$(if($_.PSObject.Properties['mode']){$_.mode}else{''}); if($selectionCounts.ContainsKey($key)){$selectionCounts[$key]}else{0} } | Select-Object -First $workBatchSize)
        $packet=[ordered]@{phase=$phase;pass=$pass;pending_total=$progress.pending_count;validation_error=$validationError;tasks=$tasks;evidence_path=$evidencePath;input_path=$discoveryPath;history_path=$historyPath;trace_path=$script:executionTracePath;draft_path=$script:reportOutputDir;prior_research_reference=$(if((Get-Content $evidencePath -Raw -Encoding UTF8|ConvertFrom-Json).PSObject.Properties['prior_research_reference']){(Get-Content $evidencePath -Raw -Encoding UTF8|ConvertFrom-Json).prior_research_reference}else{''});instruction='Complete this packet, save evidence incrementally, then return CHECKPOINT. Compose/repair must return the final handoff. Other packets are handled by later calls.'}
        while(($packet | ConvertTo-Json -Depth 15 -Compress).Length -gt 18000 -and $tasks.Count -gt 1) { $tasks=@($tasks | Select-Object -First ($tasks.Count-1));$packet.tasks=$tasks }
        foreach($t in $tasks){$key=$t.kind+'|'+$t.id+'|'+$(if($t.PSObject.Properties['mode']){$t.mode}else{''}); if(-not $selectionCounts.ContainsKey($key)){$selectionCounts[$key]=0};$selectionCounts[$key]++}
        $packet | ConvertTo-Json -Depth 15 -Compress | Set-Content -LiteralPath $packetPath -Encoding UTF8
        $backup=Join-Path $workDir ("evidence_before_{0:D3}.json" -f $pass)
        Copy-Item -LiteralPath $evidencePath -Destination $backup
        Write-RunLog "attempt_model=$model reasoning_effort=$reasoningEffort packet=$packetPath"
        $status=Invoke-CodexExec -Prompt ($Prompt+"`nCurrent work packet (read this first): $packetPath`nPhase: $phase. Only the packet's tasks are assigned to this call. Read docs/research_runtime.md once. Do not dump full input/history/evidence/log files. Save factual evidence as each task completes.") -Attempt $pass
        try { $null=Get-MonitorProgress -InputPath $discoveryPath -EvidencePath $evidencePath -TracePath $script:executionTracePath }
        catch { Copy-Item -LiteralPath $backup -Destination $evidencePath -Force; Write-RunLog 'Malformed evidence restored from last checkpoint; retry required.'; return 1 }
        return $status
    }
    $validate={
        Test-CoverageHandoff
        $script:validatedDailyReport=Test-ReportFormat
        Test-ReportEvidence -DailyReport $script:validatedDailyReport
    }
    $previousPasses=@(Get-ChildItem -LiteralPath $workDir -Filter 'packet_*.json' -File | ForEach-Object { [int]([regex]::Match($_.BaseName,'\d+$').Value) })
    $firstPass=if($previousPasses.Count){($previousPasses | Measure-Object -Maximum).Maximum+1}else{1}
    return Invoke-MonitorWorkLoop -GetProgress $getProgress -RunPass $runPass -Validate $validate -Log {param($message) Write-RunLog $message} -MaxNoProgress $codexMaxAttempts -MaxMinutes $workflowMinutes -StartPass $firstPass
}
function Get-PublishedReportBasis {
    try {
        Import-GitHubAuth
        Invoke-WithRetry "published report basis fetch" {
            Invoke-Git -C $repoRoot fetch origin "+refs/heads/${branch}:refs/remotes/origin/${branch}" -q
        }
    } catch {
        Write-RunLog ("Unable to refresh origin/{0} for the published report basis: {1}" -f $branch, $_.Exception.Message)
        throw "Cannot refresh the published report basis; refusing to use stale/local history."
    }

    $publishedLatest = & $gitBin -C $repoRoot show "origin/${branch}:new_features/latest.md" 2>$null | Out-String
    if ($LASTEXITCODE -ne 0 -or -not $publishedLatest.Trim()) {
        throw "Cannot read published latest.md."
    }

    # Native git output can be decoded with the active Windows code page in Windows
    # PowerShell. Match timestamp-shaped metadata values instead of Korean field labels.
    $matches = [regex]::Matches(
        $publishedLatest,
        '(?m)^-[^:\r\n]+:\s+(?<value>\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2}\s+KST)\s*$'
    )
    if ($matches.Count -eq 0) {
        throw "Published latest.md has no basis-time metadata."
    }

    return $matches[$matches.Count - 1].Groups["value"].Value
}

function Test-CoverageHandoff {
    $messages=@(Get-ChildItem -LiteralPath $logDir -Filter "last_message_${timestamp}_attempt_*.txt" -File | Sort-Object LastWriteTime -Descending)
    if(-not $messages.Count){throw 'Final handoff message missing.'}
    Invoke-ReportStep -Name handoff -Arguments @('-File',$validateCoverageHandoffScript,'-Path',$messages[0].FullName,'-ExpectedRunEndKst',$runStartedAtKst.ToString("yyyy-MM-dd HH:mm 'KST'"))
}

function Test-ReportFormat {
    $reports=@(Get-ChildItem -LiteralPath $reportOutputDir -Filter "$reportDate*.md" -File)
    $latest=Join-Path $reportOutputDir 'latest.md'
    if($reports.Count -ne 1 -or -not (Test-Path -LiteralPath $latest)){throw 'Exactly one daily report and latest.md required in the shared draft directory.'}
    $daily=$reports[0].FullName
    $reportHash=(Get-FileHash -LiteralPath $daily).Hash
    if($reportHash -cne (Get-FileHash -LiteralPath $latest).Hash){throw 'Daily report and latest.md must be byte-identical.'}
    Invoke-ReportStep -Name context -Arguments @('-File',$validateReportContextScript,'-ExpectedDate',$reportDate,'-DailyReport',$daily,'-LatestReport',$latest)
    foreach($report in @($daily,$latest)) {
        Invoke-ReportStep -Name format -Arguments @('-File',$validateReportScript,'-Path',$report)
    }
    # Both names refer to identical content. Check every image once and recheck both hashes.
    $imageArgs=@('-File',$validateReportImagesScript,'-Path',$daily)
    if($env:REPORT_IMAGE_WARNINGS_AS_ERRORS -ne '0'){$imageArgs+=@('-TreatWarningsAsErrors')}
    Invoke-ReportStep -Name images -Arguments $imageArgs
    foreach($report in @($daily,$latest)){
        if((Get-FileHash -LiteralPath $report).Hash -cne $reportHash){throw 'Report changed during validation.'}
    }
    return $daily
}

function Test-ReportEvidence {
    param([string]$DailyReport)
    if((Get-FileHash -LiteralPath $discoveryPath).Hash -cne $script:discoveryHash){throw 'Wrapper discovery inputs were modified.'}
    if((Get-FileHash -LiteralPath $historyPath).Hash -cne $script:historyHash){throw 'Published history snapshot was modified.'}
    $messages=@(Get-ChildItem -LiteralPath $logDir -Filter "last_message_${timestamp}_attempt_*.txt" -File | Sort-Object LastWriteTime -Descending)
    Invoke-ReportStep -Name evidence -Arguments @('-File',$validateEvidenceScript,'-Path',$evidencePath,'-HistoryPath',$historyPath,'-ReportPath',$DailyReport,'-HandoffPath',$messages[0].FullName,'-ExpectedRunEndKst',$runStartedAtKst.ToString("yyyy-MM-dd HH:mm 'KST'"))
    Invoke-ReportStep -Name discovery_validation -Arguments @('-File',$discoveryValidator,'-InputPath',$discoveryPath,'-EvidencePath',$evidencePath,'-HistoryPath',$historyPath,'-TracePath',$script:executionTracePath)
}
function Publish-Reports {
    param(
        [Parameter(Mandatory = $true)]
        [string]$DailyReport
    )

    $commitMessage = "Daily TV monitor: $reportDate"

    foreach ($directory in @($gitDir, $workDir)) {
        $fullDirectory = [System.IO.Path]::GetFullPath($directory)
        $tempPrefix = [System.IO.Path]::GetFullPath($tempRoot).TrimEnd('\','/') + [System.IO.Path]::DirectorySeparatorChar
        if (-not (Test-Path -LiteralPath $fullDirectory)) {
            New-Item -ItemType Directory -Path $fullDirectory -Force | Out-Null
            if ($fullDirectory.StartsWith($tempPrefix, [StringComparison]::OrdinalIgnoreCase)) {
                $script:ownedTemporaryDirectories += $fullDirectory
            }
        }
    }
    Import-GitHubAuth

    if (-not (Test-Path (Join-Path $gitDir "HEAD"))) {
        Invoke-Git "--git-dir=$gitDir" init -q
        if ($LASTEXITCODE -ne 0) { throw "git init failed" }
    }

    Invoke-Git "--git-dir=$gitDir" config remote.origin.url $remoteUrl
    Invoke-Git "--git-dir=$gitDir" config remote.origin.fetch "+refs/heads/*:refs/remotes/origin/*"
    Invoke-Git "--git-dir=$gitDir" config http.version HTTP/1.1
    if ($LASTEXITCODE -ne 0) { throw "git remote setup failed" }
    if($LibraryOnly){
        Invoke-Git "--git-dir=$gitDir" config core.autocrlf false
        if($LASTEXITCODE -ne 0){throw 'Failed to pin line endings in temporary publication repository.'}
    }

    Invoke-Git "--git-dir=$gitDir" config user.name *> $null
    if ($LASTEXITCODE -ne 0) {
        Invoke-Git "--git-dir=$gitDir" config user.name "codex-automation"
    }
    Invoke-Git "--git-dir=$gitDir" config user.email *> $null
    if ($LASTEXITCODE -ne 0) {
        Invoke-Git "--git-dir=$gitDir" config user.email "codex-automation@users.noreply.github.com"
    }
    Invoke-Git "--git-dir=$gitDir" config credential.helper ""

    Write-RunLog ("[{0}] Publishing updated reports." -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss K"))
    Invoke-WithRetry "git fetch" { Invoke-Git "--git-dir=$gitDir" fetch origin $branch -q }

    if($LibraryOnly){
        $remoteTip=(& $gitBin "--git-dir=$gitDir" rev-parse "refs/remotes/origin/$branch" | Out-String).Trim()
        if($remoteTip -cne $expectedRemoteTip){throw 'Published branch changed. Refusing stale publication.'}
    }
    Invoke-Git "--git-dir=$gitDir" update-ref "refs/heads/$branch" "refs/remotes/origin/$branch"
    Invoke-Git "--git-dir=$gitDir" symbolic-ref HEAD "refs/heads/$branch"
    Invoke-Git "--git-dir=$gitDir" "--work-tree=$workDir" reset --hard "origin/$branch" -q
    if ($LASTEXITCODE -ne 0) { throw "git reset failed" }

    $reportDest = Join-Path $workDir "new_features"
    New-Item -ItemType Directory -Force -Path $reportDest | Out-Null

    $resolvedWorkDir = [System.IO.Path]::GetFullPath($workDir).TrimEnd([System.IO.Path]::DirectorySeparatorChar, [System.IO.Path]::AltDirectorySeparatorChar)
    $resolvedReportDest = [System.IO.Path]::GetFullPath($reportDest)
    if (-not $resolvedReportDest.StartsWith($resolvedWorkDir + [System.IO.Path]::DirectorySeparatorChar, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Refusing to update report destination outside temporary worktree: $resolvedReportDest"
    }

    $existingDateReports = @(Get-ChildItem -LiteralPath $reportDest -Filter "$reportDate*.md" -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -ne "latest.md" })
    foreach ($existingDateReport in $existingDateReports) {
        Remove-Item -LiteralPath $existingDateReport.FullName -Force
    }

    Copy-Item -LiteralPath $DailyReport -Destination $reportDest -Force
    Copy-Item -LiteralPath (Join-Path $reportOutputDir 'latest.md') -Destination $reportDest -Force

    Push-Location $workDir
    try {
        Invoke-Git "--git-dir=$gitDir" "--work-tree=$workDir" add "new_features/*.md"
        if ($LASTEXITCODE -ne 0) { throw "git add failed" }
    } finally {
        Pop-Location
    }

    Invoke-Git "--git-dir=$gitDir" "--work-tree=$workDir" diff --cached --quiet
    if ($LASTEXITCODE -eq 0) {
        Write-RunLog ("[{0}] No report changes to publish." -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss K"))
        return
    }

    Invoke-Git "--git-dir=$gitDir" "--work-tree=$workDir" commit -m $commitMessage -q
    if ($LASTEXITCODE -ne 0) { throw "git commit failed" }

    Invoke-WithRetry "git push" {
        if($LibraryOnly -and [DateTimeOffset]::UtcNow -ge $publishDeadline){throw 'Publication deadline reached.'}
        Invoke-Git "--git-dir=$gitDir" "--work-tree=$workDir" push origin $branch
    }
    Write-RunLog ("[{0}] Publish completed." -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss K"))
}

function Install-PublishedReport {
    param([string]$DailyReport)
    $publishedLocalDir=Join-Path $repoRoot 'new_features'
    foreach($oldReport in @(Get-ChildItem -LiteralPath $publishedLocalDir -Filter "$reportDate*.md" -File)) {
        if($oldReport.Name -eq (Split-Path $DailyReport -Leaf)) { continue }
        $archive=Join-Path $draftDir 'superseded_published'
        New-Item -ItemType Directory -Path $archive -Force | Out-Null
        $source=[IO.Path]::GetFullPath($oldReport.FullName)
        $target=[IO.Path]::GetFullPath((Join-Path $archive $oldReport.Name))
        if((Split-Path $source -Parent) -ne $publishedLocalDir -or (Split-Path $target -Parent) -ne $archive) { throw 'Superseded report archive escaped its directory.' }
        Move-Item -LiteralPath $source -Destination $target
    }
    Copy-Item -LiteralPath $DailyReport -Destination $publishedLocalDir -Force
    Copy-Item -LiteralPath (Join-Path $reportOutputDir 'latest.md') -Destination (Join-Path $publishedLocalDir 'latest.md') -Force
}

function Sync-LocalCheckoutIfOnlyReportsChanged {
    Invoke-Git -C $repoRoot rev-parse --is-inside-work-tree *> $null
    if ($LASTEXITCODE -ne 0) {
        return
    }

    $currentBranch = (& $gitBin -C $repoRoot branch --show-current 2>$null).Trim()
    if ($currentBranch -ne $branch) {
        Write-RunLog ("[{0}] Skipping local checkout sync; current branch is {1}, expected {2}." -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss K"), $(if ($currentBranch) { $currentBranch } else { "detached" }), $branch)
        return
    }

    $statusLines = @(& $gitBin -C $repoRoot status --porcelain=v1 --untracked-files=all)
    $hasNonReportChange = $false
    foreach ($line in $statusLines) {
        if (-not $line) { continue }
        $path = $line.Substring(3)
        if (-not $path.StartsWith("new_features/") -and -not $path.StartsWith("new_features\")) {
            $hasNonReportChange = $true
            break
        }
    }

    if ($hasNonReportChange) {
        Write-RunLog ("[{0}] Skipping local checkout sync; non-report changes are present." -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss K"))
        return
    }

    Invoke-Git -C $repoRoot diff --quiet
    $diffClean = $LASTEXITCODE -eq 0
    Invoke-Git -C $repoRoot diff --cached --quiet
    $cachedClean = $LASTEXITCODE -eq 0
    $untrackedReports = @(& $gitBin -C $repoRoot ls-files --others --exclude-standard -- new_features)
    if ($diffClean -and $cachedClean -and -not $untrackedReports) {
        return
    }

    Write-RunLog ("[{0}] Syncing local checkout after report publish." -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss K"))
    Invoke-WithRetry "local git fetch" { Invoke-Git -C $repoRoot fetch origin $branch -q }

    Invoke-Git -C $repoRoot merge-base --is-ancestor HEAD "origin/$branch"
    if ($LASTEXITCODE -ne 0) {
        Write-RunLog ("[{0}] Skipping local checkout sync; local HEAD is not an ancestor of origin/{1}." -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss K"), $branch)
        return
    }

    Invoke-Git -C $repoRoot clean -fd -- new_features | Tee-Object -FilePath $runLog -Append
    Invoke-Git -C $repoRoot reset --hard "origin/$branch" -q
    if ($LASTEXITCODE -ne 0) { throw "local checkout reset failed" }
    Write-RunLog ("[{0}] Local checkout synced to origin/{1}." -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss K"), $branch)
}

if($LibraryOnly){return}
try {
    try { $script:lockStream=[IO.File]::Open($lockFile,[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None) }
    catch [IO.IOException] { Write-RunLog 'Another run holds the exclusive lock; retry deferred.'; exit 75 }

    $terraStatePath = Join-Path $logDir 'last_successful_terra.json'
    $lastSuccessfulTerra = Get-LastSuccessfulTerra -StatePath $terraStatePath -Effort $reasoningEffort
    $autoTerra = -not $env:CODEX_MODEL
    if ($autoTerra) {
        try {
            $model = Select-LatestTerra -Models @(Get-TerraCatalog -CodexBin $codexBin) -Effort $reasoningEffort
            Write-RunLog "model_selection=latest Terra from Codex model/list (catalog may be cached)"
        } catch {
            if (-not $lastSuccessfulTerra) { throw }
            $model = $lastSuccessfulTerra
            Write-RunLog "Model catalog unavailable; using last successful Terra: $model. $($_.Exception.Message)"
        }
    } else { $model = $env:CODEX_MODEL }

    if($ResumeRun -and (Test-PublishedRunLog (Get-RunControlText -Path $runLog))) { Write-Host 'Checkpoint is already published.'; exit 0 }
    if($PublishValidatedRun) {
        $priorLog=Get-Content -LiteralPath $runLog -Raw -Encoding UTF8
        if(Test-PublishedRunLog $priorLog) { $script:publishSucceeded=$true; Write-Host 'This run is already published.'; exit 0 }
        if($priorLog -notmatch '(?m)^\[[^\r\n]+\] Finished with exit code 0\.' -or $priorLog -notmatch '(?m)^Validated draft retained; publication disabled by NoPublish\.$') { throw 'Only a completed NoPublish run can be published separately.' }
        $history=Get-Content -LiteralPath $historyPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $input=Get-Content -LiteralPath $discoveryPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if($input.schema_version -lt 2) { throw 'Original source snapshot validation is required before publication.' }
        $null=Get-PublishedReportBasis
        $remoteCommit=(& $gitBin -C $repoRoot rev-parse "origin/$branch" | Out-String).Trim()
        if($remoteCommit -cne $history.published_commit) { throw 'Published history changed after draft generation; regenerate against the new baseline.' }
        $message=@(Get-ChildItem -LiteralPath $logDir -Filter "last_message_${timestamp}_attempt_*.txt" -File | Sort-Object LastWriteTime -Descending)[0]
        $attempt=[regex]::Match($message.Name,'_attempt_(\d+)\.txt$').Groups[1].Value
        $script:reportOutputDir=Join-Path $draftDir 'new_features'
        $script:executionTracePath=Join-Path $logDir "events_${timestamp}_all.jsonl"
        if(-not (Test-Path -LiteralPath $script:executionTracePath)) {
            $script:reportOutputDir=Join-Path $draftDir "attempt_$attempt\new_features"
            $script:executionTracePath=Join-Path $logDir "events_${timestamp}_attempt_$attempt.jsonl"
        }
        $script:historyHash=(Get-FileHash -LiteralPath $historyPath).Hash
        $script:discoveryHash=(Get-FileHash -LiteralPath $discoveryPath).Hash
        Test-CoverageHandoff
        $dailyReport=Test-ReportFormat
        Test-ReportEvidence -DailyReport $dailyReport
        Publish-Reports -DailyReport $dailyReport
        $script:publishSucceeded=$true
        Install-PublishedReport -DailyReport $dailyReport
        Write-MonitorState -LogDir $logDir -ReportDate $reportDate -Status 'published' -Detail '검증된 초안을 재검증 후 게시 완료' -RunLog $runLog
        exit 0
    }

    if (-not (Get-Command $codexBin -ErrorAction SilentlyContinue)) {
        throw "Codex binary not found or not executable: $codexBin"
    }
    if (-not (Test-Path $promptFile)) {
        throw "Prompt file not found: $promptFile"
    }
    if (-not (Test-Path (Join-Path $repoRoot "new_features"))) {
        throw "Report output directory not found: $repoRoot\new_features"
    }

    Write-RunLog ("[{0}] Starting daily TV monitor run." -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss K"))
    Write-RunLog "repo_root=$repoRoot"
    Write-RunLog "codex_bin=$codexBin"
    Write-RunLog "prompt_file=$promptFile"
    Write-RunLog "model=$model"
    Write-RunLog "reasoning_effort=$reasoningEffort"
    Write-RunLog "sandbox=$codexSandbox"
    Write-RunLog 'evidence_contract=1'
    Write-RunLog 'discovery_contract=1'
    Write-RunLog "codex_max_attempts=$codexMaxAttempts"
    Write-RunLog "codex_timeout_minutes=$codexTimeoutMinutes"
    Write-RunLog "authoritative_kst_time=$runStartedAtKstText"
    Write-RunLog "authoritative_report_date=$reportDate"
    $publishedReportBasis = Get-PublishedReportBasis
    Write-RunLog "authoritative_published_report_basis=$publishedReportBasis"
    New-Item -ItemType Directory -Path $reportOutputDir -Force | Out-Null
    if($ResumeRun) {
        $checkpoint=Get-Content -LiteralPath $checkpointPath -Raw -Encoding UTF8 | ConvertFrom-Json
        Test-MonitorCheckpoint -Checkpoint $checkpoint -HistoryPath $historyPath -InputPath $discoveryPath -PublishedBasis $publishedReportBasis -ExpectedRunEnd $runStartedAtKst.ToString("yyyy-MM-dd HH:mm 'KST'")
        $currentCommit=(& $gitBin -C $repoRoot rev-parse "origin/$branch" | Out-String).Trim()
        if($currentCommit -cne $checkpoint.published_commit){throw 'Published commit changed; start a fresh run instead of resuming.'}
        $script:historyHash=$checkpoint.history_hash;$script:discoveryHash=$checkpoint.discovery_hash
        if($checkpoint.no_publish){$NoPublish=$true}
        Write-RunLog "Resuming immutable run context $ResumeRun; existing evidence, drafts and trace retained."
    } else {
    Restore-PublishedReports -RepoRoot $repoRoot -Revision "origin/$branch" -ArchiveRoot (Join-Path $logDir "drafts\reconcile_$timestamp") -GitBin $gitBin
    Invoke-ReportStep -Name history -Attempts 2 -Arguments @('-File',$historyScript,'-RepoRoot',$repoRoot,'-Revision',"origin/$branch",'-RunEndKst',$runStartedAtKst.ToString("yyyy-MM-dd HH:mm 'KST'"),'-OutputPath',$historyPath,'-GitBin',$gitBin,'-LogDir',$logDir)
    $script:historyHash = (Get-FileHash -LiteralPath $historyPath -Algorithm SHA256).Hash
    Invoke-ReportStep -Name discovery -Attempts 2 -Arguments @('-File',$discoveryBuilder,'-RepoRoot',$repoRoot,'-HistoryPath',$historyPath,'-WindowStartKst',$publishedReportBasis,'-RunEndKst',$runStartedAtKst.ToString("yyyy-MM-dd HH:mm 'KST'"),'-OutputPath',$discoveryPath,'-LogDir',$logDir)
    $script:discoveryHash = (Get-FileHash -LiteralPath $discoveryPath -Algorithm SHA256).Hash
    }
    if($PrepareOnly) {
        Write-RunLog 'Preparation completed; no report generated or published.'
        Write-Host "history=$historyPath`ndiscovery=$discoveryPath`ndrafts=$reportOutputDir"
        exit 0
    }
    if(-not $ResumeRun) {
        $historyMetadata=Get-Content -LiteralPath $historyPath -Raw -Encoding UTF8 | ConvertFrom-Json
        @{run_end_kst=$runStartedAtKst.ToString("yyyy-MM-dd HH:mm 'KST'");published_basis=$publishedReportBasis;published_commit=$historyMetadata.published_commit;history_hash=$script:historyHash;discovery_hash=$script:discoveryHash;no_publish=[bool]$NoPublish} | ConvertTo-Json | Set-Content -LiteralPath $checkpointPath -Encoding UTF8
    }
    Write-MonitorState -LogDir $logDir -ReportDate $reportDate -Status 'running' -Detail '리포트 조사·검증 진행 중; 아직 게시되지 않음' -RunLog $runLog

    $prompt = Get-Content -Path $promptFile -Raw -Encoding UTF8
    $prompt += @"


# Wrapper 제공 자동 실행 컨텍스트 (최우선)

- 권위 있는 현재 시각: $runStartedAtKstText
- 권위 있는 리포트 실행일: $reportDate
- 권위 있는 직전 게시 리포트 기준 시각: $publishedReportBasis
- 게시 이력 snapshot(읽기 전용): $historyPath
- 반드시 생성할 조사 근거 JSON: $evidencePath
- docs/report_evidence_contract.md의 스키마와 상세 인사이트 규칙을 적용한다. 근거 JSON도 게시 전 필수 검증 대상이며 기존 로그/history 파일은 수정하지 않는다.
- 반드시 생성할 일자 파일: $reportOutputDir/$reportDate.md 또는 $reportOutputDir/${reportDate}_요약.md
- 반드시 함께 갱신할 초안 파일: $reportOutputDir/latest.md
- 저장소 new_features는 게시본이며 읽기 전용이다. 모든 작성·검증은 위 초안 디렉터리에 한정한다. 기존 AGENTS.md의 출력 경로보다 이 경로가 우선한다. wrapper만 검증·게시 후 new_features를 갱신한다.
- 이전 리포트의 날짜, 웹 검색 결과의 날짜, UTC 날짜를 오늘 날짜로 재해석하지 않는다.
- 동적 검색 구간은 위 직전 게시 리포트 기준 시각부터 현재 KST 시각까지로 잡는다. 로컬 수정·미추적 일자 파일과 실패 실행이 남긴 latest.md는 게시 이력이 아니므로 검색 시작점을 앞당기는 근거로 사용하지 않는다.
- `실행일`, `실행 시각`, `기준 시각`은 위 KST 실행일을 사용한다. UTC 시각에 `KST`를 붙이지 않는다.
- 이번 실행에서는 $reportDate 이외 날짜의 일자 파일을 생성하거나 수정하지 않는다. 기존 파일은 중복 확인용 읽기 전용이다.
- latest.md는 이번에 생성한 $reportDate 일자 파일과 바이트 단위로 동일해야 한다.
- 이 컨텍스트와 기존 파일 내용이 충돌하면 이 컨텍스트를 따른다.
"@
    $prompt += "`nRead-only discovery input: $discoveryPath. Read only the current packet and relevant slices; use docs/research_runtime.md. Research checkpoints are expected, not publication success. Do not modify snapshots or trace."
    $cmdStatus = Invoke-CodexExecWithRetry -Prompt $prompt


    Write-RunLog ("[{0}] Finished with exit code {1}." -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss K"), $cmdStatus)
    if ($cmdStatus -ne 0) {
        if ($script:quotaBlocked) {
            $cooldownMinutes = if ($env:CODEX_QUOTA_COOLDOWN_MINUTES) { [int]$env:CODEX_QUOTA_COOLDOWN_MINUTES } else { 360 }
            if ($cooldownMinutes -lt 1) { $cooldownMinutes = 360 }
            $retryAfter = [DateTimeOffset]::UtcNow.AddMinutes($cooldownMinutes).ToString('o')
            Write-MonitorState -LogDir $logDir -ReportDate $reportDate -Status 'quota_blocked' -Detail '사용량 한도로 미게시. 즉시 반복 재시도 중단; 재시도 대기 시각은 실제 한도 초기화 시각을 보장하지 않음.' -RunLog $runLog -RetryAfterUtc $retryAfter
        } else {
            Write-MonitorState -LogDir $logDir -ReportDate $reportDate -Status 'failed' -Detail "리포트 생성 실패(exit $cmdStatus); 로컬 초안은 게시본이 아님" -RunLog $runLog
        }
        exit $cmdStatus
    }

    $dailyReport = $script:validatedDailyReport
    if ($model -match '^gpt-\d+(?:\.\d+)*-terra$') {
        $stateTemp = "$terraStatePath.$PID.tmp"
        @{model=$model;effort=$reasoningEffort;validated_at=[DateTimeOffset]::UtcNow.ToString('o')} |
            ConvertTo-Json | Set-Content -LiteralPath $stateTemp -Encoding UTF8
        Move-Item -LiteralPath $stateTemp -Destination $terraStatePath -Force
    }
    if($NoPublish) {
        Write-MonitorState -LogDir $logDir -ReportDate $reportDate -Status 'validated_draft' -Detail '검증된 초안; NoPublish 지정으로 미게시' -RunLog $runLog
        Write-RunLog 'Validated draft retained; publication disabled by NoPublish.'
        exit 0
    }
    Publish-Reports -DailyReport $dailyReport
    $script:publishSucceeded = $true
    Write-MonitorState -LogDir $logDir -ReportDate $reportDate -Status 'published' -Detail '리포트·조사 근거 검증 및 게시 완료' -RunLog $runLog
    Install-PublishedReport -DailyReport $dailyReport
    exit 0
} catch {
    Write-RunLog ("[{0}] Failed: {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss K"), $_.Exception.Message)
    Write-RunLog ("failure_location="+ $_.InvocationInfo.PositionMessage + "`n" + $_.ScriptStackTrace)
    if (-not $script:publishSucceeded) {
        Write-MonitorState -LogDir $logDir -ReportDate $reportDate -Status 'failed' -Detail $_.Exception.Message -RunLog $runLog
    }
    exit 1
} finally {
    foreach ($directory in $script:ownedTemporaryDirectories) {
        $resolvedDirectory = [System.IO.Path]::GetFullPath($directory)
        $tempPrefix = [System.IO.Path]::GetFullPath($tempRoot).TrimEnd('\','/') + [System.IO.Path]::DirectorySeparatorChar
        if ($resolvedDirectory.StartsWith($tempPrefix, [StringComparison]::OrdinalIgnoreCase) -and
            (Test-Path -LiteralPath $resolvedDirectory) -and
            -not ((Get-Item -LiteralPath $resolvedDirectory).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            Remove-Item -LiteralPath $resolvedDirectory -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
    if ($askpassScript) {
        Remove-Item -Path $askpassScript -Force -ErrorAction SilentlyContinue
    }
    if($script:lockStream) { $script:lockStream.Dispose() }
}
