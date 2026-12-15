# Explicit, bounded live smoke test: two genuine research checks, no report/publication.
param([Parameter(Mandatory=$true)][string]$InputPath,[Parameter(Mandatory=$true)][string]$HistoryPath)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$repoRoot=Split-Path $PSScriptRoot -Parent
. (Join-Path $PSScriptRoot 'report_audit_common.ps1')
. (Join-Path $PSScriptRoot 'discovery_common.ps1')
. (Join-Path $PSScriptRoot 'monitor_progress.ps1')
. (Join-Path $PSScriptRoot 'resolve_terra_model.ps1')
$tokens=$null;$errors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'run_daily_report.ps1'),[ref]$tokens,[ref]$errors)
foreach($name in @('Write-RunLog','Resolve-CodexBinary','ConvertTo-CommandLineArg','Invoke-CodexExec')) {
    $fn=$ast.Find({param($node)$node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name},$true)
    . ([scriptblock]::Create($fn.Extent.Text))
}
$timestamp='smoke_'+[DateTimeOffset]::UtcNow.ToString('yyyyMMdd_HHmmss')
$logDir=Join-Path $repoRoot ('logs/qa/'+$timestamp)
New-Item -ItemType Directory -Path $logDir -Force | Out-Null
$runLog=Join-Path $logDir 'control.log'
$codexBin=Resolve-CodexBinary
$model=Select-LatestTerra -Models @(Get-TerraCatalog $codexBin) -Effort high
$reasoningEffort='high';$autoTerra=$false;$lastSuccessfulTerra=$null;$codexSandbox='danger-full-access';$codexTimeoutMinutes=12;$script:passRemainingSeconds=720;$script:quotaBlocked=$false
$draftDir=$logDir;$reportOutputDir=Join-Path $logDir 'draft';$initialReportOutputDir=$reportOutputDir
$script:executionTracePath=Join-Path $logDir "events_${timestamp}_all.jsonl"
[IO.File]::WriteAllText($script:executionTracePath,'',[Text.UTF8Encoding]::new($false))
$discoveryPath=[IO.Path]::GetFullPath($InputPath);$historyPath=[IO.Path]::GetFullPath($HistoryPath)
$plan=Get-Content -LiteralPath $discoveryPath -Raw -Encoding UTF8 | ConvertFrom-Json
$history=Get-Content -LiteralPath $historyPath -Raw -Encoding UTF8 | ConvertFrom-Json
# Explicit loop avoids scope confusion between checks and snapshots.
$selectedSource=$null
foreach($check in $plan.checks) {
    if($check.modes -notcontains 'source' -or $check.source_urls.Count -ne 1){continue}
    $url=$check.source_urls[0]
    if(@($plan.source_snapshots | Where-Object {$_.url -ceq $url -and $_.status -eq 'success'}).Count){$selectedSource=$check;break}
}
$selectedSearch=@($plan.checks | Where-Object id -eq 'brand_lg_hardware')[0]
if(-not $selectedSource){throw 'No successful source snapshot for smoke test.'}
$evidencePath=Join-Path $logDir 'evidence.json'
@{schema_version=1;run_end_kst=$plan.run_end_kst;published_commit=$history.published_commit;discovery_input_sha256=(Get-FileHash $discoveryPath).Hash;items=@();entity_review=@();coverage=@();fallbacks=@();feed_triage=@();discovery_candidates=@();followups=@()} | ConvertTo-Json -Depth 10 | Set-Content $evidencePath -Encoding UTF8
$tasks=@($selectedSearch,$selectedSource)
$packetPath=Join-Path $logDir 'packet.json'
@{phase='research';tasks=$tasks;input_path=$discoveryPath;history_path=$historyPath;evidence_path=$evidencePath;trace_path=$script:executionTracePath;instruction='Live smoke test. Complete ONLY these two checks and save real evidence. Do not generate a report or handoff. Do not inspect past logs. Return CHECKPOINT.'} | ConvertTo-Json -Depth 15 -Compress | Set-Content $packetPath -Encoding UTF8
$prompt="Read $packetPath first, then docs/research_runtime.md. Perform only the two assigned checks using real web search and source review. Use read_monitor_context.ps1 for focused reads. All writes stay under $logDir. Save evidence incrementally at $evidencePath. Do not alter other files. Return CHECKPOINT after both checks. This is a test, not a full report run."
$code=Invoke-CodexExec -Prompt $prompt -Attempt 1
$progress=Get-MonitorProgress $discoveryPath $evidencePath $script:executionTracePath
$missing=@($progress.pending | Where-Object {$_.id -in @($selectedSearch.id,$selectedSource.id)})
$result=[ordered]@{exit_code=$code;model=$model;selected_checks=@($selectedSearch.id,$selectedSource.id);missing_selected=$missing;executed_queries=$progress.executed_query_count;log_dir=$logDir}
$result | ConvertTo-Json -Depth 12 | Set-Content (Join-Path $logDir 'result.json') -Encoding UTF8
$result | ConvertTo-Json -Depth 12 -Compress
if($code -ne 0 -or $missing.Count){exit 1}
