param(
    [Parameter(Mandatory=$true)][string]$InputPath,
    [Parameter(Mandatory=$true)][string]$TracePath,
    [string]$EvidencePath='', [string]$OutputPath='',
    [string]$Bucket='', [ValidateRange(0,100000)][int]$Offset=0,
    [ValidateRange(1,30)][int]$Limit=8
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'report_audit_common.ps1')
. (Join-Path $PSScriptRoot 'discovery_common.ps1')
. (Join-Path $PSScriptRoot 'monitor_progress.ps1')
$result=Get-MonitorProgress -InputPath $InputPath -EvidencePath $EvidencePath -TracePath $TracePath
if($OutputPath) { $result | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $OutputPath -Encoding UTF8 }
$filtered=@($result.pending | Where-Object { -not $Bucket -or $_.bucket -eq $Bucket })
$page=@($filtered | Select-Object -Skip $Offset -First $Limit)
[ordered]@{planned_checks=$result.planned_checks;executed_query_count=$result.executed_query_count;pending_count=$result.pending_count;by_kind=$result.by_kind;by_bucket=$result.by_bucket;offset=$Offset;returned=$page.Count;next_offset=$(if($Offset+$page.Count -lt $filtered.Count){$Offset+$page.Count}else{$null});pending=$page;full_output_path=$OutputPath;note='Page size limits output, never discovery scope. Final publication validation remains mandatory.'} | ConvertTo-Json -Depth 12 -Compress