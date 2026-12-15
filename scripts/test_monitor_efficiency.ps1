Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
. "$PSScriptRoot/report_audit_common.ps1"
. "$PSScriptRoot/discovery_common.ps1"
. "$PSScriptRoot/monitor_efficiency.ps1"
$root=Join-Path ([IO.Path]::GetTempPath()) ('vdai-efficiency-'+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory $root | Out-Null
function Save($v,$p){$v|ConvertTo-Json -Depth 30|Set-Content $p -Encoding UTF8}
function Check($ok,$msg){if(-not $ok){throw $msg};Write-Host "PASS: $msg"}
$trace=Join-Path $root 'trace.jsonl';$evidence=Join-Path $root 'evidence.json'
@('first','second')|ForEach-Object {@{type='item.completed';item=@{id=$_;type='web_search';action=@{type='search';query=$_}}}|ConvertTo-Json -Depth 8 -Compress}|Set-Content $trace
$data=@{coverage=@(@{mode='search';query_or_url='first | second';status='success';result='review';result_urls=@('https://example.test')});feed_triage=@()}
Save $data $evidence
$hash=(Get-FileHash $trace).Hash
Check ((Repair-MonitorSearchRows $evidence $trace) -eq 1) 'trace-proven combined queries split'
Check ((Repair-MonitorSearchRows $evidence $trace) -eq 0) 'normalization idempotent'
Check ((Get-FileHash $trace).Hash -eq $hash) 'trace unchanged'
$data.coverage[0].query_or_url='first | unexecuted';Save $data $evidence
Check ((Repair-MonitorSearchRows $evidence $trace) -eq 0) 'unexecuted query cannot be repaired into success'
$entry=@{id='old';url='https://example.test/a';title='Promotion';summary='same';categories=@();published='2026-12-10';updated=''}
$oldPlan=@{feeds=@(@{entries=@($entry)})};$stamp='2026-12-10_07-00-00'
$oldPath=Join-Path $root "discovery_$stamp.json";Save $oldPlan $oldPath
Save @{run_end_kst='2026-12-10 07:00 KST';published_commit='same';discovery_hash=(Get-FileHash $oldPath).Hash} (Join-Path $root "checkpoint_$stamp.json")
Save @{feed_triage=@(@{entry_ids=@('old');decision='pure_promotion';reason='Only a discount'})} (Join-Path $root "evidence_$stamp.json")
$entry.id='new';$plan=@{run_end_kst='2026-12-11 07:00 KST';published_commit='same';feeds=@(@{entries=@($entry)})};$inputPath=Join-Path $root 'new.json';Save $plan $inputPath
Save @{feed_triage=@();coverage=@()} $evidence
$null=Import-MonitorPriorTriage $root $inputPath $evidence
$out=Get-Content $evidence -Raw|ConvertFrom-Json
Check ($out.feed_triage.Count -eq 1 -and $out.feed_triage[0].entry_ids[0] -eq 'new') 'unchanged RSS content reused across changed IDs'
Check ($out.coverage.Count -eq 0) 'reuse does not certify new coverage'
$entry.summary='new product announcement';Save $plan $inputPath;Save @{feed_triage=@();coverage=@()} $evidence
$null=Import-MonitorPriorTriage $root $inputPath $evidence
Check ((Get-Content $evidence -Raw|ConvertFrom-Json).feed_triage.Count -eq 0) 'changed article cannot inherit exclusion'
Write-Host 'All 7 efficiency checks passed.'
