param(
    [Parameter(Mandatory=$true)][string]$Path,
    [Parameter(Mandatory=$true)][string]$HistoryPath,
    [Parameter(Mandatory=$true)][string]$ReportPath,
    [Parameter(Mandatory=$true)][string]$HandoffPath,
    [Parameter(Mandatory=$true)][string]$ExpectedRunEndKst,
    [string]$InputPath='',
    [ValidateSet('all','tv','regulation')][string]$Scope='all'
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'report_audit_common.ps1')
function Assert-Evidence { param([bool]$Condition,[string]$Message) if (-not $Condition) { throw $Message } }
function Assert-Text { param($Value,[string]$Name) Assert-Evidence (-not [string]::IsNullOrWhiteSpace([string]$Value)) "Missing evidence: $Name" }
function Get-SnapshotEntries {
    param([string]$Text,[string]$Key)
    $value = [regex]::Match($Text, '(?m)^'+[regex]::Escape($Key)+'=(.*)\r?$').Groups[1].Value.Trim()
    if ($value -and $value -ne 'none') { return @($value -split ';' | Where-Object { $_ }) }
    return @()
}
function Assert-Result {
    param($Record,[string]$Name)
    Assert-Text $Record.query_or_url "$Name query_or_url"
    Assert-Text $Record.result "$Name result"
    if($Record.PSObject.Properties['plan_id'] -and $Record.plan_id -ceq 'event_activation' -and
        $Record.mode -ceq 'state' -and $Record.bucket -ceq 'event_active_search' -and $Record.status -eq 'no_update' -and
        $Record.query_or_url -match 'history\.previous_handoff' -and
        $history.previous_handoff -match '(?m)^event_calendar=none\s*$' -and $history.previous_handoff -match '(?m)^active_event_windows=none\s*$'){return}
    Assert-Evidence (@($Record.result_urls).Count -gt 0) "$Name has no inspected result URLs."
    foreach ($url in $Record.result_urls) { $null = ConvertTo-CanonicalSourceUrl $url }
}
$evidence = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
$history = Get-Content -LiteralPath $HistoryPath -Raw -Encoding UTF8 | ConvertFrom-Json
$handoff = Get-Content -LiteralPath $HandoffPath -Raw -Encoding UTF8
$report = Get-Content -LiteralPath $ReportPath -Raw -Encoding UTF8
Assert-Evidence ($evidence.schema_version -eq 1) 'Unknown evidence schema.'
Assert-Evidence ($evidence.run_end_kst -eq $ExpectedRunEndKst -and $history.run_end_kst -eq $ExpectedRunEndKst) 'Evidence/history run time mismatch.'
Assert-Evidence ($evidence.published_commit -eq $history.published_commit) 'Evidence does not use the pinned published history commit.'
$items = @(Get-ReportItems -Text $report)
if($Scope -eq 'tv'){
    Assert-Evidence (@($items|Where-Object section -EQ 'AI 규제 동향').Count -eq 0) 'TV draft cannot claim regulatory results.'
    Assert-Evidence ($report -match '(?m)^## AI 규제 동향\s*\r?\n별도 조사 중\. 확인된 결과는 오전 9시 전까지 반영합니다\.\s*$') 'TV draft must disclose independent regulatory coverage.'
}
if($Scope -eq 'regulation'){
    Assert-Evidence (@($items|Where-Object section -NotIn @('AI 규제 동향','기타 항목','신규 발표 확인 사항')).Count -eq 0) 'Unexpected section in regulation supplement.'
}
Assert-Evidence (@($evidence.items).Count -eq $items.Count) 'Evidence/report item count mismatch.'
foreach ($item in $items) {
    $entries = @($evidence.items | Where-Object { $_.title -ceq $item.title -and $_.section -ceq $item.section })
    Assert-Evidence ($entries.Count -eq 1) "Expected one evidence entry: $($item.title)"
    $entry = $entries[0]
    Assert-Evidence ($entry.novelty -in @('new','follow_up','missed')) "Invalid novelty: $($item.title)"
    Assert-Text $entry.delta "$($item.title) delta"
    Assert-Evidence (@($entry.sources).Count -gt 0) "No verified sources: $($item.title)"
    $sourceUrls = @()
    foreach ($source in $entry.sources) {
        Assert-Evidence ($item.urls -contains $source.url) "Evidence source is not cited in item: $($source.url)"
        $null = ConvertTo-CanonicalSourceUrl $source.url
        Assert-Text $source.locator 'source passage locator'
        Assert-Evidence (@($source.facts).Count -gt 0) 'Source has no verified facts.'
        foreach ($fact in $source.facts) { Assert-Text $fact 'verified fact' }
        $sourceUrls += $source.url
    }
    $canonical = @($item.urls | ForEach-Object { ConvertTo-CanonicalSourceUrl $_ })
    $collisions = @($history.items | Where-Object {
        $old = $_
        $sameUrl = @($old.urls | Where-Object { $canonical -contains (ConvertTo-CanonicalSourceUrl $_) }).Count -gt 0
        $sameUrl -or $old.title -ceq $item.title
    })
    foreach ($old in $collisions) {
        Assert-Evidence (@($entry.prior_refs | Where-Object { $_.report -ceq $old.report -and $_.title -ceq $old.title }).Count -gt 0) "Unreviewed prior URL/title collision: $($old.report) / $($old.title)"
    }
    if ($entry.novelty -eq 'follow_up' -or $collisions.Count -gt 0) {
        Assert-Evidence (@($entry.prior_refs).Count -gt 0) 'Follow-up requires prior report references.'
        Assert-Evidence ($item.body -match '이전 보도 대비 변경:') "Report must explain the material delta: $($item.title)"
    }
    foreach ($prior in $entry.prior_refs) {
        $oldItems = @($history.items | Where-Object { $_.report -ceq $prior.report -and $_.title -ceq $prior.title })
        Assert-Evidence ($oldItems.Count -gt 0) "Prior reference absent from published history: $($prior.report) / $($prior.title)"
        if ($item.body -notmatch [regex]::Escape(([regex]::Match($prior.report,'\d{4}-\d{2}-\d{2}').Value))) { throw 'Prior report date must appear in the report delta.' }
        foreach ($old in $oldItems) {
            if ($old.relevance -ne $item.relevance -or $old.importance -ne $item.importance) {
                Assert-Text $entry.grade_change_reason 'grade change reason'
                Assert-Evidence ($item.body -match '등급 변경 이유:') 'Changed grade must be explained in the report.'
            }
        }
    }
    $labels = @('의미','참고할 점','제안')
    if ($item.section -eq '기타 항목') { $labels = @() }
    elseif ($item.section -ne 'AI 규제 동향' -and $item.title -match '^(Samsung|삼성전자|삼성):') { $labels = @('의미') }
    Assert-Evidence (@($entry.insights).Count -eq $labels.Count) "Insight evidence count mismatch: $($item.title)"
    foreach ($label in $labels) {
        $reviews = @($entry.insights | Where-Object { $_.label -ceq $label })
        Assert-Evidence ($reviews.Count -eq 1) "Missing/duplicate insight review: $label"
        $review = $reviews[0]
        Assert-Text $review.basis "$label factual premise / inference / proposed action"
        Assert-Text $review.limitation "$label limits and conditions"
        Assert-Evidence (@($review.source_urls).Count -gt 0) "No premise source for insight: $label"
        foreach ($url in $review.source_urls) { Assert-Evidence ($sourceUrls -contains $url) "Insight uses an unverified source: $url" }
        $value = [regex]::Match($item.body, '(?m)^\s*-\s+'+[regex]::Escape($label)+':\s*([^\r\n]+)').Groups[1].Value
        Assert-Text $value "report insight $label"
        if ($value.Length -lt 100) {
            $reason=if($review.PSObject.Properties['short_reason']){$review.short_reason}else{''}
            Assert-Text $reason "$($item.title) / $label is short and short_reason is missing. Explain the evidence limit instead of padding."
        }
    }
}

$tracked = @{}
foreach ($row in @(Get-SnapshotEntries $handoff 'emerging_watch')) {
    $parts = $row -split '\|'
    Assert-Evidence ($parts.Count -eq 7 -and $parts[1] -in @('watch','permanent')) "Invalid emerging_watch entry: $row"
    Assert-Evidence (-not $tracked.ContainsKey($parts[0])) "Duplicate tracked entity in handoff: $($parts[0])"
    $tracked[$parts[0]] = $parts[1]
}
$candidates = @(@($history.entity_candidates | ForEach-Object { $_.candidate }) + @($items | Where-Object { $_.section -ne 'AI 규제 동향' } | ForEach-Object { $_.entity_candidate }) | Sort-Object -Unique)
foreach ($candidate in $candidates) {
    if($Scope -eq 'regulation' -and -not @($items|Where-Object entity_candidate -CEQ $candidate).Count){continue}
    $reviews = @($evidence.entity_review | Where-Object { $_.candidate -ceq $candidate })
    Assert-Evidence ($reviews.Count -gt 0) "Entity candidate not reconciled: $candidate"
    Assert-Evidence (@($reviews.entity | Sort-Object -Unique).Count -eq $reviews.Count) "Duplicate normalized entity review: $candidate"
    foreach ($review in $reviews) {
        Assert-Text $review.entity 'normalized entity'
        Assert-Text $review.reason 'entity tracking/promotion decision reason'
        Assert-Evidence ($review.decision -in @('priority','watch','permanent','exclude')) "Invalid entity decision: $candidate"
        if ($review.decision -in @('watch','permanent')) {
            Assert-Evidence ($tracked.ContainsKey($review.entity)) "Entity missing from handoff: $($review.entity)"
            Assert-Evidence ($tracked[$review.entity] -eq $review.decision) "Entity tier mismatch: $($review.entity)"
        }
    }
}
foreach ($row in @(Get-SnapshotEntries $history.previous_handoff 'emerging_watch')) {
    $parts = $row -split '\|'
    if ($parts[1] -eq 'permanent') {
        if (-not $tracked.ContainsKey($parts[0]) -or $tracked[$parts[0]] -ne 'permanent') {
            $corrections = @($evidence.entity_review | Where-Object { $_.candidate -ceq $parts[0] -and $_.decision -eq 'exclude' -and $_.reason -match '정정' })
            Assert-Evidence ($corrections.Count -eq 1) "Prior permanent entity lost without explicit correction: $($parts[0])"
        }
    }
}
foreach ($bucket in [regex]::Matches($handoff, '(?m)^bucket\.([^=]+)=(PASS|NO_UPDATE|FALLBACK_PASS);attempt_window=([^;\r\n]+);')) {
    $records = @($evidence.coverage | Where-Object { $_.bucket -ceq $bucket.Groups[1].Value })
    Assert-Evidence ($records.Count -gt 0) "No query/source evidence for completed bucket: $($bucket.Groups[1].Value)"
    foreach ($record in $records) {
        if($Scope -eq 'all'){Assert-Evidence ($record.window -ceq $bucket.Groups[3].Value) 'Coverage evidence window differs from handoff.'}
        else{
            $span=$record.window -split '~'
            Assert-Evidence ($span.Count -eq 2 -and $span[1] -ceq $ExpectedRunEndKst -and $span[0] -ge ($bucket.Groups[3].Value -split '~')[0]) 'Target window outside coverage envelope.'
        }
        Assert-Result $record $bucket.Groups[1].Value
    }
}
# A broad language/brand completion claim is not evidence of these discovery paths.
$requiredDiscoveryChecks = @{
    lang_ko = @('ko_media_etnews','ko_media_zdnet','ko_media_ddaily','ko_tv_commerce')
    priority_official = @('official_samsung_ads','official_amazon_ads')
    priority_rss_media = @('en_tv_commerce')
}
foreach ($bucketId in $requiredDiscoveryChecks.Keys) {
    if ($handoff -notmatch ('(?m)^bucket\.'+[regex]::Escape($bucketId)+'=(PASS|NO_UPDATE|FALLBACK_PASS);')) { continue }
    foreach ($checkId in $requiredDiscoveryChecks[$bucketId]) {
        $records = @($evidence.coverage | Where-Object {
            $_.bucket -ceq $bucketId -and $_.PSObject.Properties['check_id'] -and $_.check_id -ceq $checkId
        })
        Assert-Evidence ($records.Count -gt 0) "Missing mandatory discovery check: $checkId"
        foreach ($record in $records) {
            Assert-Result $record $checkId
            Assert-Text $record.checked_at_kst "$checkId checked_at_kst"
        }
    }
}
Assert-Evidence ($null -ne $evidence.PSObject.Properties['discovery_candidates']) 'Missing discovery_candidates ledger (use [] only when no candidates were found).'
$citedUrls=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach($item in $evidence.items){
    foreach($source in $item.sources){$null=$citedUrls.Add([string]$source.url)}
}
foreach ($candidate in @($evidence.discovery_candidates)) {
    foreach ($field in @('url','title','published_at','event_date','decision','reason')) {
        Assert-Text $candidate.$field "discovery candidate $field"
    }
    $null = ConvertTo-CanonicalSourceUrl $candidate.url
    Assert-Evidence ($candidate.decision -in @('include','exclude','unverified')) 'Invalid discovery candidate decision.'
    Assert-Evidence (@($candidate.basis_urls).Count -gt 0) "Candidate decision needs inspected basis URLs. $($candidate.url)"
    foreach ($url in $candidate.basis_urls) { $null = ConvertTo-CanonicalSourceUrl $url }
    if ($candidate.decision -eq 'include') {
        $linked=$false
        foreach($url in @($candidate.url)+@($candidate.basis_urls)){
            if($citedUrls.Contains([string]$url)){$linked=$true;break}
        }
        Assert-Evidence $linked "Included candidate is absent from report evidence: $($candidate.title) / $($candidate.url)"
    }
}
$failures = @{}
foreach ($row in @((Get-SnapshotEntries $history.previous_handoff 'failed_sources')) + @((Get-SnapshotEntries $handoff 'failed_sources'))) {
    $parts = $row -split '\|'
    Assert-Evidence ($parts.Count -eq 3) "Invalid failed source entry: $row"
    if (-not $failures.ContainsKey($parts[0]) -or $parts[2] -lt $failures[$parts[0]]) { $failures[$parts[0]] = $parts[2] }
}
$currentFailures = @(Get-SnapshotEntries $handoff 'failed_sources')
$limited=@{}
if($Scope -ne 'all' -and $InputPath){
    $plan=Get-Content $InputPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if($plan.PSObject.Properties['terminal_gaps']){
        $note=($report -split '## 불확실성 및 검증 공백')[-1]
        foreach($gap in $plan.terminal_gaps){
            Assert-Evidence ($note.Contains($gap.name.Trim())) "Undisclosed investigation gap: $($gap.id)"
            foreach($proof in $gap.proof){
                if($proof.url){
                    $limited[$proof.url]=$true
                    Assert-Evidence (@($currentFailures | Where-Object {($_ -split '\|')[0] -ceq $proof.url -and ($_ -split '\|')[1] -eq 'NOT_RUN' -and ($_ -split '\|')[2] -le ($gap.window -split '~')[0]}).Count -eq 1) "Missing failure carryover: $($proof.url)"
                }
            }
        }
    }
}
foreach ($url in $failures.Keys) {
    if($limited.ContainsKey($url)){
        Assert-Evidence (@($currentFailures | Where-Object {($_ -split '\|')[0] -ceq $url -and ($_ -split '\|')[2] -le $failures[$url]}).Count -eq 1) "Advanced retry date: $url"
        continue
    }
    $records = @($evidence.fallbacks | Where-Object { $_.source_url -ceq $url })
    Assert-Evidence ($records.Count -eq 1) "Missing/duplicate source-specific fallback: $url"
    $record = $records[0]
    Assert-Result $record $url
    $retryStart = [datetime]::ParseExact($record.retry_start_kst,"yyyy-MM-dd HH:mm 'KST'",[cultureinfo]::InvariantCulture)
    $preservedStart = [datetime]::ParseExact($failures[$url],"yyyy-MM-dd HH:mm 'KST'",[cultureinfo]::InvariantCulture)
    Assert-Evidence ($retryStart -le $preservedStart) "Fallback silently shortened the retry window: $url"
    Assert-Evidence ($record.window_end_kst -ceq $ExpectedRunEndKst) "Fallback does not reach current run: $url"
    Assert-Evidence ($record.resolved -is [bool]) 'Fallback resolved must be boolean.'
    $carried = @($currentFailures | Where-Object { ($_ -split '\|')[0] -ceq $url })
    if (-not $record.resolved) {
        Assert-Evidence ($carried.Count -eq 1) "Unresolved source disappeared from handoff: $url"
        Assert-Evidence (($carried[0] -split '\|')[2] -le $failures[$url]) "Unresolved source retry start advanced: $url"
    } else { Assert-Evidence ($carried.Count -eq 0) "Resolved source still marked failed: $url" }
}
Write-Host 'Report evidence validation passed (traceability and consistency only; factual review remains required).'
