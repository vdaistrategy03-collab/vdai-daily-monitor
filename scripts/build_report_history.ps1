param(
    [Parameter(Mandatory=$true)][string]$RepoRoot,
    [Parameter(Mandatory=$true)][string]$Revision,
    [Parameter(Mandatory=$true)][string]$RunEndKst,
    [Parameter(Mandatory=$true)][string]$OutputPath,
    [string]$GitBin = 'git',
    [string]$LogDir = '',
    [string]$IndexedHistory = ''
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'report_audit_common.ps1')
$savedEncoding = [Console]::OutputEncoding
try {
    [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
    $commit = (& $GitBin -C $RepoRoot rev-parse --verify "$Revision^{commit}" | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) { throw 'Cannot resolve published history revision.' }
    $end = [datetime]::ParseExact($RunEndKst, "yyyy-MM-dd HH:mm 'KST'", [cultureinfo]::InvariantCulture)
    $start = $end.Date.AddDays(-90).ToString('yyyy-MM-dd')
    if($IndexedHistory){
        $index=Get-Content -LiteralPath $IndexedHistory -Raw -Encoding UTF8 | ConvertFrom-Json
        if($index.revision -cne $commit){throw 'Event index revision mismatch.'}
        $reports=@($index.reports)
        $items=@($index.items)
    }else{
    $paths = @(& $GitBin -C $RepoRoot -c core.quotepath=false ls-tree -r --name-only $commit -- new_features)
    if ($LASTEXITCODE -ne 0) { throw 'Cannot list published reports.' }
    $reports = @(); $items = @()
    foreach ($path in $paths) {
        if ($path -notmatch '^new_features/(\d{4}-\d{2}-\d{2})(?:_.+)?\.md$') { continue }
        $date = $Matches[1]
        if ($date -lt $start -or $date -gt $end.ToString('yyyy-MM-dd')) { continue }
        $text = & $GitBin -C $RepoRoot show "${commit}:$path" | Out-String
        if ($LASTEXITCODE -ne 0) { throw "Cannot read published report: $path" }
        $reports += $path
        $items += @(Get-ReportItems -Text $text -Report $path)
    }
    }
    $entities = @($items | Where-Object { $_.section -in @('신규 발표 확인 사항','간접 서비스','기타 항목') } | Group-Object entity_candidate | ForEach-Object {
        [pscustomobject]@{ candidate=$_.Name; reports=@($_.Group.report | Sort-Object -Unique); titles=@($_.Group.title | Sort-Object -Unique) }
    })
    $previousHandoff = ''
    $previousDiscoveryValidated = $false
    if ($LogDir -and (Test-Path -LiteralPath $LogDir)) {
        foreach ($log in @(Get-ChildItem -LiteralPath $LogDir -Filter 'run_*.log' -File | Sort-Object Name -Descending)) {
            $logText = Get-RunControlText -Path $log.FullName
            if (-not (Test-PublishedRunLog $logText)) { continue }
            $stamp = $log.BaseName.Substring(4)
            foreach ($message in @(Get-ChildItem -LiteralPath $LogDir -Filter "last_message_$stamp*.txt" -File | Sort-Object LastWriteTime -Descending)) {
                $messageText = Get-Content -LiteralPath $message.FullName -Raw -Encoding UTF8
                $block = [regex]::Matches($messageText, '(?ms)^COVERAGE_HANDOFF_V1\s*\r?\n.*?^END_COVERAGE_HANDOFF\s*$')
                if ($block.Count -eq 1) {
                    $previousHandoff = $block[0].Value
                    $previousDiscoveryValidated = $logText -match '(?m)^discovery_contract=1\s*$' -and $logText -match '(?m)^Discovery evidence validation passed:'
                    break
                }
            }
            if ($previousHandoff) { break }
        }
    }
    [ordered]@{ schema_version=1; published_commit=$commit; run_end_kst=$RunEndKst; window_start=$start; reports=$reports; items=$items; entity_candidates=$entities; previous_handoff=$previousHandoff; previous_discovery_validated=$previousDiscoveryValidated } |
        ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $OutputPath -Encoding UTF8
    Write-Host "Published history snapshot created: $($reports.Count) reports, $($entities.Count) entity candidates."
} finally { [Console]::OutputEncoding = $savedEncoding }
