# Offline regressions for bounded reads and resumable control flow. Never publishes.
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'report_audit_common.ps1')
. (Join-Path $PSScriptRoot 'discovery_common.ps1')
. (Join-Path $PSScriptRoot 'monitor_progress.ps1')
. (Join-Path $PSScriptRoot 'monitor_execution.ps1')
. (Join-Path $PSScriptRoot 'monitor_efficiency.ps1')
$root=Join-Path ([IO.Path]::GetTempPath()) ('vdai-runtime-test-'+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $root | Out-Null
$script:passed=0
function Check([bool]$condition,[string]$message){if(-not $condition){throw "FAIL: $message"};$script:passed++;Write-Host "PASS: $message"}
function Json($value,$path){$value|ConvertTo-Json -Depth 30|Set-Content -LiteralPath $path -Encoding UTF8}
try {
    $log=Join-Path $root 'run.log'
    $quoted=@{type='item.completed';item=@{type='command_execution';aggregated_output=('x'*200000+"`n[2026-12-08 07:00 KST] Publish completed.")}}|ConvertTo-Json -Depth 8 -Compress
    [IO.File]::WriteAllText($log,$quoted+"`n[2026-12-08 07:00 KST] Failed: real failure.`n",[Text.UTF8Encoding]::new($true))
    $control=Get-RunControlText $log
    Check ($control.Length -lt 200 -and $control -notmatch 'Publish completed') 'control log reader ignores nested historical claims and giant tool bodies'
    $view=& (Join-Path $PSScriptRoot 'read_monitor_context.ps1') -Kind log -Path $log
    Check ($view.Length -lt 1000) 'default log view remains small'
    $inputPath=Join-Path $root 'plan.json';$evidencePath=Join-Path $root 'evidence.json';$trace=Join-Path $root 'events.jsonl'
    [IO.File]::WriteAllText($trace,'',[Text.UTF8Encoding]::new($false))
    $checks=@(1..50 | ForEach-Object { @{id="check$_";bucket='priority_official';subject="subject$_";modes=@('search');source_urls=@();required_queries=@("query $_");window='2026-12-05 07:00 KST~2026-12-08 07:00 KST'} })
    $plan=@{schema_version=2;run_end_kst='2026-12-08 07:00 KST';window_start_kst='2026-12-05 07:00 KST';checks=$checks;source_snapshots=@();feeds=@(@{id='feed';url='https://example.test/feed';raw_path='';status='success';retention_gap=$false;entries=@(@{id='entry';url='https://example.test/news';title='TV';summary=('large '*5000);categories=@('TV');published='2026-12-07';updated='';date_status='in_window'})});pending_candidates=@(@{url='https://example.test/pending';title='Pending TV'});followups=@()}
    $evidence=@{coverage=@();feed_triage=@();discovery_candidates=@();followups=@()}
    Json $plan $inputPath;Json $evidence $evidencePath
    $progress=Get-MonitorProgress $inputPath $evidencePath $trace
    Check ($progress.pending_count -eq 52) 'progress includes all plan modes, RSS entries, and prior candidates'
    $pageJson=& (Join-Path $PSScriptRoot 'get_discovery_progress.ps1') -InputPath $inputPath -EvidencePath $evidencePath -TracePath $trace
    $page=$pageJson | ConvertFrom-Json
    Check ($page.pending.Count -eq 8 -and $page.next_offset -eq 8 -and $page.pending_count -eq 52 -and $pageJson.Length -lt 8000) 'default progress output is bounded without hiding total work'
    $fullPath=Join-Path $root 'full.json'
    $null=& (Join-Path $PSScriptRoot 'get_discovery_progress.ps1') -InputPath $inputPath -EvidencePath $evidencePath -TracePath $trace -OutputPath $fullPath
    Check (@((Get-Content $fullPath -Raw -Encoding UTF8|ConvertFrom-Json).pending).Count -eq 52) 'full progress persists only to explicit file'
    $entryView=& (Join-Path $PSScriptRoot 'read_monitor_context.ps1') -Kind entries -Path $inputPath -Id entry
    Check ($entryView.Length -lt 2000 -and $entryView -match 'TRUNCATED' -and $entryView -match 'summary_chars') 'large RSS summary is explicitly marked for focused follow-up'
    $evidence.coverage=@(@{plan_id='check1';mode='search';status='no_update';query_or_url='query 1'})
    Json $evidence $evidencePath
    Check ((Get-MonitorProgress $inputPath $evidencePath $trace).pending_count -eq 52) 'unexecuted claimed query is still pending'
    Json @{type='item.completed';item=@{id='one';type='web_search';action=@{type='search';queries=@('query 1')}}} (Join-Path $root 'unused.json')
    $event=@{type='item.completed';item=@{id='one';type='web_search';action=@{type='search';queries=@('query 1')}}}|ConvertTo-Json -Depth 10 -Compress
    [IO.File]::WriteAllText($trace,$event+"`n"+'{"type":',[Text.UTF8Encoding]::new($false))
    Check ((Get-MonitorProgress $inputPath $evidencePath $trace).pending_count -eq 51) 'cumulative trace advances progress and tolerates unfinished live last line'
    $textPath=Join-Path $root 'source.txt';[IO.File]::WriteAllText($textPath,('a'*12000)+'TARGET'+('b'*12000))
    $slice=(& (Join-Path $PSScriptRoot 'read_monitor_context.ps1') -Kind source_text -Path $textPath -Chars 1000)|ConvertFrom-Json
    Check ($slice.text.Length -eq 1000 -and $slice.next_offset -eq 1000) 'source text has deterministic continuation offsets'
    $hit=(& (Join-Path $PSScriptRoot 'read_monitor_context.ps1') -Kind source_text -Path $textPath -Query TARGET)|ConvertFrom-Json
    Check ($hit.records[0].text -match 'TARGET' -and $hit.records[0].text.Length -le 700) 'keyword lookup returns only surrounding source passage'

    $script:pending=2;$script:passes=@();$script:validations=0
    $code=Invoke-MonitorWorkLoop -GetProgress {[pscustomobject]@{pending_count=$script:pending}} -RunPass {
        param($pass,$phase,$p,$errorText,$remaining)
        $script:passes+=@{phase=$phase;error=$errorText}
        if($phase -eq 'research'){$script:pending--}
        return 0
    } -Validate { $script:validations++;if($script:validations -eq 1){throw 'Missing original-source support'} } -Log {param($message)}
    Check ($code -eq 0 -and $script:passes.Count -eq 4 -and $script:validations -eq 2) 'research checkpoints continue and exit-zero validation failure is repaired'
    Check ($script:passes[3].phase -eq 'repair' -and $script:passes[3].error -match 'original-source') 'specific validation failure reaches repair pass'
    $script:passes=0
    $code=Invoke-MonitorWorkLoop -GetProgress {[pscustomobject]@{pending_count=10}} -RunPass {$script:passes++;return 0} -Validate {throw 'must not run'} -Log {param($message)} -MaxNoProgress 3
    Check ($code -ne 0 -and $script:passes -eq 3) 'repeated incomplete exit-zero responses cannot publish or loop forever'
    $script:passes=0
    $code=Invoke-MonitorWorkLoop -GetProgress {[pscustomobject]@{pending_count=1}} -RunPass {$script:passes++;return 75} -Validate {throw 'must not run'} -Log {param($message)}
    Check ($code -eq 75 -and $script:passes -eq 1) 'quota halts checkpoint loop immediately'
    $code=Invoke-MonitorWorkLoop -GetProgress {[pscustomobject]@{pending_count=0}} -RunPass {return 0} -Validate {throw 'invalid report'} -Log {param($message)} -MaxNoProgress 2
    Check ($code -ne 0) 'persistent validator failure never becomes successful publication'

    $checkpoint=@{run_end_kst='2026-12-08 07:00 KST';published_basis='2026-12-05 07:00 KST';history_hash=(Get-FileHash $textPath).Hash;discovery_hash=(Get-FileHash $inputPath).Hash}
    Test-MonitorCheckpoint $checkpoint $textPath $inputPath '2026-12-05 07:00 KST' '2026-12-08 07:00 KST'
    Check $true 'same-run immutable checkpoint accepted'
    $rejected=$false;try{Test-MonitorCheckpoint $checkpoint $textPath $inputPath '2026-12-06 07:00 KST' '2026-12-08 07:00 KST'}catch{$rejected=$true}
    Check $rejected 'resume rejects changed published baseline'
    $checkpoint.discovery_hash='tampered';$rejected=$false
    try{Test-MonitorCheckpoint $checkpoint $textPath $inputPath '2026-12-05 07:00 KST' '2026-12-08 07:00 KST'}catch{$rejected=$true}
    Check $rejected 'resume rejects changed immutable snapshot'

    $tokens=$null;$errors=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'run_daily_report.ps1'),[ref]$tokens,[ref]$errors)
    Check ($errors.Count -eq 0) 'runner parses'
    # Exercise the actual wrapper packet/evidence wiring using synthetic research, never the model.
    $retryFn=$ast.Find({param($node)$node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Invoke-CodexExecWithRetry'},$true)
    . ([scriptblock]::Create($retryFn.Extent.Text))
    $logDir=Join-Path $root 'workflow';New-Item -ItemType Directory $logDir|Out-Null
    $timestamp='2026-12-08_07-00-00';$draftDir=Join-Path $logDir 'draft';$script:reportOutputDir=Join-Path $draftDir 'new_features'
    $discoveryPath=$inputPath;$historyPath=Join-Path $root 'history.json';$evidencePath=Join-Path $logDir 'evidence.json'
    Json @{published_commit='fixture'} $historyPath
    $plan.checks=@($checks[0],$checks[1]);$plan.feeds=@();$plan.pending_candidates=@();Json $plan $inputPath
    $runStartedAtKst=[DateTimeOffset]::Parse('2026-12-08T07:00:00+09:00');$script:discoveryHash=(Get-FileHash $inputPath).Hash
    $workBatchSize=1;$workflowMinutes=5;$codexMaxAttempts=3;$model='fixture';$reasoningEffort='high';$script:validationCalls=0
    function Write-RunLog {param($message) Write-Host $message}
    function Test-CoverageHandoff { $script:validationCalls++;if($script:validationCalls -eq 1){throw 'handoff needs repair'} }
    function Test-ReportFormat {return 'fixture-report'}
    function Test-ReportEvidence {param($DailyReport)}
    function Invoke-CodexExec {
        param($Prompt,$Attempt)
        $packet=Get-Content (Join-Path $draftDir ("work/packet_{0:D3}.json" -f $Attempt)) -Raw -Encoding UTF8 | ConvertFrom-Json
        if($packet.phase -eq 'research') {
            $e=Get-Content $evidencePath -Raw -Encoding UTF8|ConvertFrom-Json
            foreach($task in $packet.tasks) {
                $e.coverage+=@{plan_id=$task.id;mode='search';status='no_update';query_or_url=$task.required_queries[0]}
                @{type='item.completed';item=@{id="event_$Attempt";type='web_search';action=@{type='search';queries=@($task.required_queries[0])}}}|ConvertTo-Json -Compress -Depth 8|Add-Content $script:executionTracePath -Encoding UTF8
            }
            Json $e $evidencePath
        }
        return 0
    }
    $result=Invoke-CodexExecWithRetry 'fixture'
    Check ($result -eq 0 -and $script:validationCalls -eq 2 -and @((Get-Content $evidencePath -Raw -Encoding UTF8|ConvertFrom-Json).coverage).Count -eq 2) 'actual wrapper retains evidence through research, compose and validation repair'
    $result=Invoke-CodexExecWithRetry 'resume fixture'
    Check ($result -eq 0 -and (Test-Path (Join-Path $draftDir 'work/packet_005.json')) -and @(Get-ExecutedSearchQueries $script:executionTracePath).Count -eq 2) 'same-run continuation preserves packet numbering and cumulative search trace'
    $argFn=$ast.Find({param($node)$node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'ConvertTo-CommandLineArg'},$true)
    . ([scriptblock]::Create($argFn.Extent.Text))
    $child=Join-Path $root 'failed child.ps1'
    [IO.File]::WriteAllText($child,"[Console]::Error.WriteLine('specific input-generation fault'); exit 7")
    $r=Invoke-MonitorProcess -FileName powershell.exe -Arguments @('-NoProfile','-ExecutionPolicy','Bypass','-File',$child) -WorkingDirectory $root -LogPrefix (Join-Path $root 'child') -TimeoutSeconds 10
    Check ($r.exit_code -eq 7 -and $r.detail -match 'specific input-generation fault' -and (Test-Path $r.stderr_path)) 'child exit code and stderr survive process failure and space-containing paths'
    $repo=Split-Path $PSScriptRoot -Parent
    Check ((Get-Item (Join-Path $repo 'AGENTS.md')).Length -lt 16384) 'core instructions fit configured project budget'
    $old=[IO.File]::ReadAllText((Join-Path $repo 'docs/monitor_policy_reference.md'))
    $new=[IO.File]::ReadAllText((Join-Path $repo 'docs/monitor_sources.md'))
    $pattern='(?m)^- ([^\r\n:]+): (https://[^\s\)]+)'
    $oldUrls=@([regex]::Matches($old,$pattern)|ForEach-Object {$_.Groups[2].Value}|Sort-Object)
    $newUrls=@([regex]::Matches($new,$pattern)|ForEach-Object {$_.Groups[2].Value}|Sort-Object)
    Check (($oldUrls -join '|') -ceq ($newUrls -join '|')) 'instruction condensation preserves every source URL'
    Write-Host "All $script:passed runtime checks passed."
} finally {
    $resolved=[IO.Path]::GetFullPath($root)
    $prefix=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\','/')+[IO.Path]::DirectorySeparatorChar
    if($resolved.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase) -and (Split-Path $resolved -Leaf) -like 'vdai-runtime-test-*'){Remove-Item -LiteralPath $resolved -Recurse -Force}
}
