param(
    [Parameter(Mandatory=$true)][string]$InputPath,
    [Parameter(Mandatory=$true)][string]$EvidencePath,
    [Parameter(Mandatory=$true)][string]$HistoryPath,
    [string]$TracePath='',
    [switch]$ResearchOnly,
    [ValidateSet('all','tv','regulation')][string]$Scope='all'
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'report_audit_common.ps1')
. (Join-Path $PSScriptRoot 'discovery_common.ps1')
function Require { param([bool]$Test,[string]$Message) if(-not $Test){throw $Message} }
function Text-Required { param($Value,[string]$Name) Require (-not [string]::IsNullOrWhiteSpace([string]$Value)) "Missing discovery evidence: $Name" }
$discoveryInput=Get-Content -LiteralPath $InputPath -Raw -Encoding UTF8 | ConvertFrom-Json
$evidence=Get-Content -LiteralPath $EvidencePath -Raw -Encoding UTF8 | ConvertFrom-Json
$history=Get-Content -LiteralPath $HistoryPath -Raw -Encoding UTF8 | ConvertFrom-Json
function Test-CalendarCheck($row) {
    return ($row.PSObject.Properties['plan_id'] -and $row.plan_id -ceq 'event_activation' -and
        $row.mode -ceq 'state' -and $row.bucket -ceq 'event_active_search' -and
        $row.status -eq 'no_update' -and $row.query_or_url -match 'history\.previous_handoff' -and
        $history.previous_handoff -match '(?m)^event_calendar=none\s*$' -and
        $history.previous_handoff -match '(?m)^active_event_windows=none\s*$')
}
Require (-not $discoveryInput.offline) 'Offline discovery inputs cannot authorize publication.'
if($Scope -ne 'all'){
    Require ($discoveryInput.lane -ceq $Scope -and [bool]$TracePath) 'Invalid scoped discovery input or missing trace.'
    Require (@($discoveryInput.checks|Where-Object {($_.bucket.StartsWith('ai_')) -ne ($Scope -eq 'regulation')}).Count -eq 0) 'Wrong scope in discovery plan.'
    if($Scope -eq 'regulation'){
        Require (@($discoveryInput.checks | Where-Object id -Match '^regulation_(EU|US|KR|UK|CN)_T[1-5]$').Count -eq 25) 'Missing daily regulatory search families.'
        foreach($check in $discoveryInput.deferred_sources){
            Require ($check.bucket.StartsWith('ai_') -and $check.modes.Count -eq 1 -and $check.modes[0] -eq 'source' -and $check.source_urls.Count -gt 0) 'Only separately tracked source reviews may be deferred.'
            foreach($url in $check.source_urls){Require (@($discoveryInput.source_snapshots | Where-Object url -CEQ $url).Count -eq 1) "Missing regulatory source attempt: $url"}
        }
    }else{
        Require ($discoveryInput.feeds.Count -gt 0 -and @($discoveryInput.checks | Where-Object id -Like 'brand_*').Count -ge 52) 'TV plan lacks brands or RSS.'
    }
}
Require ($discoveryInput.run_end_kst -ceq $evidence.run_end_kst -and $discoveryInput.published_commit -ceq $history.published_commit) 'Discovery input run/history mismatch.'
Require ($evidence.discovery_input_sha256 -ceq (Get-FileHash -LiteralPath $InputPath -Algorithm SHA256).Hash) 'Discovery input fingerprint mismatch.'
$sourceText=@{}; $snapshots=@{}
# Repeating a template is not an individual review, even when copied excerpts exist.
foreach($group in @($evidence.coverage | Where-Object { $_.PSObject.Properties['source_reviews'] } | ForEach-Object { $_.source_reviews } | Where-Object { $_ } | Group-Object assessment)) {
    Require (@($group.Group.url | Sort-Object -Unique).Count -lt 3) 'Repeated source assessment across unrelated URLs; individual factual review is required.'
}
foreach($row in $evidence.coverage) {
    $inspected=@($row.result_urls | Where-Object { $_ -notmatch '^https?://(www\.)?(google\.com|bing\.com)/(search)?/?$' })
    Require ($inspected.Count -gt 0 -or (Test-CalendarCheck $row)) 'Search-engine homepage cannot stand in for inspected result URLs.'
}
foreach($group in @($evidence.discovery_candidates | Where-Object { $_.decision -eq 'exclude' -and $_.reason_code -ne 'pure_promotion' } | Group-Object reason)) {
    Require (@($group.Group.url | Sort-Object -Unique).Count -lt 3) 'Repeated candidate exclusion without individual factual reasons.'
}
if($discoveryInput.schema_version -ge 2) {
    foreach($snapshot in $discoveryInput.source_snapshots) {
        $snapshots[$snapshot.url]=$snapshot
        if($snapshot.raw_path) { Require ((Test-Path -LiteralPath $snapshot.raw_path) -and (Get-FileHash -LiteralPath $snapshot.raw_path).Hash -ceq $snapshot.sha256) "Source snapshot modified/missing: $($snapshot.url)" }
        if($snapshot.status -eq 'success') {
            Require ((Test-Path -LiteralPath $snapshot.text_path) -and (Get-FileHash -LiteralPath $snapshot.text_path).Hash -ceq $snapshot.text_sha256) "Source text modified/missing: $($snapshot.url)"
            $sourceText[$snapshot.url]=Get-Content -LiteralPath $snapshot.text_path -Raw -Encoding UTF8
        }
    }
}
$exceptions=@{}
$proofQueries=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
if($TracePath){foreach($entry in @(Get-ExecutedSearchQueries $TracePath)){[void]$proofQueries.Add($entry.query)}}
if($Scope -ne 'all' -and $discoveryInput.PSObject.Properties['terminal_gaps']){
    foreach($gap in $discoveryInput.terminal_gaps){
        $key=$gap.kind+'|'+$gap.id
        $shared=$gap.PSObject.Properties['shared_alternate'] -and $gap.shared_alternate -eq $true
        Require (-not $exceptions.ContainsKey($key) -and ($gap.attempts -gt 0 -or ($shared -and $gap.kind -eq 'feed_fallback')) -and @($gap.proof).Count -gt 0) "Invalid gap: $key"
        foreach($proof in $gap.proof){
            if($gap.kind -eq 'source' -and $proof.PSObject.Properties['http_status']){
                $snap=$snapshots[$proof.url]
                Require ($snap -and $snap.status -eq 'failed' -and $snap.http_status -in @(401,403,412,429,451) -and
                    $snap.http_status -eq $proof.http_status -and $snap.checked_at_utc -and $snap.checked_at_utc -ceq $proof.checked_at_utc) "Unproven access denial: $key"
            }else{
                Require ($proofQueries.Contains($proof.query) -and $proof.detail) "Untraced gap: $key"
            }
        }
        if($gap.kind -eq 'feed_fallback'){
            $matching=@($discoveryInput.feeds | Where-Object id -CEQ $gap.id)
            Require ($matching.Count -eq 1 -and $gap.bucket -eq 'failed_fallbacks' -and $gap.proof[0].url -ceq $matching[0].url) "Wrong feed gap: $key"
            Require ($matching[0].status -notin @('success','no_update','not_run') -or $matching[0].retention_gap) "Feed gap without actual failure: $key"
            if($shared){
                $feedHost=([uri]$matching[0].url).Host -replace '^(?:www\.|feeds\.)',''
                $q=$gap.proof[0].query
                $start=if($matching[0].PSObject.Properties['window_start_kst']){$matching[0].window_start_kst}else{$discoveryInput.window_start_kst}
                Require ($q -match ('^site:(?:www\.)?'+[regex]::Escape($feedHost)+'\s')) "Unrelated site search for feed: $key"
                $owner=@($evidence.coverage | Where-Object {$_.mode -eq 'search' -and $_.query_or_url -ceq $q -and
                      ($_.search_window -split '~')[0] -le $start -and ($_.search_window -split '~')[1] -ge $discoveryInput.run_end_kst})
                Require ($owner.Count -gt 0) "Existing site search does not cover the feed window: $key"
            }
        }else{
            $matching=@($discoveryInput.checks | Where-Object id -CEQ $gap.id)
            Require ($matching.Count -eq 1 -and $gap.kind -in @('source','search') -and $matching[0].modes -contains $gap.kind -and $gap.bucket -ceq $matching[0].bucket -and $gap.window -ceq $matching[0].window) "Wrong target: $key"
            if($gap.kind -eq 'source'){
                foreach($proof in $gap.proof){
                    $url=$proof.url
                    Require ($matching[0].source_urls -ccontains $url -and $snapshots.ContainsKey($url) -and $snapshots[$url].status -ne 'not_run' -and @($gap.proof | Where-Object url -CEQ $url).Count -eq 1) "Unattempted source: $url"
                }
            }else{
                Require ($gap.reason -eq 'no_inspectable_result') "Invalid query limitation: $key"
                foreach($proof in $gap.proof){
                    Require ($matching[0].required_queries -ccontains $proof.query -and -not $proof.url) "Unrelated gap query: $key"
                }
            }
        }
        $exceptions[$key]=$gap
    }
}
foreach ($check in $discoveryInput.checks) {
    $rows=@($evidence.coverage | Where-Object { $_.PSObject.Properties['plan_id'] -and $_.plan_id -ceq $check.id -and $_.bucket -ceq $check.bucket })
    Require ($rows.Count -gt 0 -or $exceptions.ContainsKey('source|'+$check.id) -or $exceptions.ContainsKey('search|'+$check.id)) "Missing planned discovery: $($check.id)"
    foreach ($mode in $check.modes) {
        if($exceptions.ContainsKey($mode+'|'+$check.id)){continue}
        $matches=@($rows | Where-Object { $_.mode -eq $mode -and $_.status -in @('success','no_update','fallback_success') })
        Require ($matches.Count -gt 0) "Missing successful $mode check: $($check.id)"
    }
    foreach ($row in $rows) {
        Text-Required $row.query_or_url $check.id
        Text-Required $row.result $check.id
        $null=ConvertFrom-Kst $row.checked_at_kst
        Require (@($row.result_urls).Count -gt 0 -or (Test-CalendarCheck $row)) "No inspected URLs: $($check.id)"
        foreach ($url in $row.result_urls) { $null=ConvertTo-CanonicalSourceUrl $url }
        $span=$row.search_window -split '~'; $required=$check.window -split '~'
        Require ($span.Count -eq 2) "Invalid search window: $($check.id)"
        Require ((ConvertFrom-Kst $span[0]) -le (ConvertFrom-Kst $required[0]) -and (ConvertFrom-Kst $span[1]) -ge (ConvertFrom-Kst $required[1])) "Shortened discovery window: $($check.id)"
        Require ($row.status -in @('success','no_update','fallback_success')) "Unfinished planned discovery: $($check.id)"
    }
    if($check.PSObject.Properties['required_queries']) {
        foreach($query in $check.required_queries) {
            if($exceptions.ContainsKey('search|'+$check.id) -and @($exceptions['search|'+$check.id].proof | Where-Object query -CEQ $query).Count){continue}
            Require (@($rows | Where-Object { $_.mode -eq 'search' -and $_.query_or_url -ceq $query }).Count -gt 0) "Required concrete query not recorded: $($check.id): $query"
        }
    }
    if($discoveryInput.schema_version -ge 2 -and $check.modes -contains 'source') {
        Require (@($check.source_urls).Count -gt 0) "Source check has no original URLs: $($check.id)"
        $reviews=@($rows | Where-Object { $_.mode -eq 'source' -and $_.PSObject.Properties['source_reviews'] } | ForEach-Object { $_.source_reviews })
        foreach($url in $check.source_urls) {
            Require ($snapshots.ContainsKey($url)) "Missing wrapper source attempt: $url"
            if($exceptions.ContainsKey('source|'+$check.id) -and @($exceptions['source|'+$check.id].proof | Where-Object url -CEQ $url).Count){continue}
            $review=@($reviews | Where-Object { $_.url -ceq $url })
            Require ($review.Count -eq 1) "Every original source needs exactly one content review: $($check.id): $url"
            Text-Required $review[0].assessment "source metadata/content assessment: $url"
            if($Scope -eq 'regulation' -and $check.bucket -match '_full_'){
                Require ($review[0].PSObject.Properties['full_review'] -and $review[0].full_review -is [bool] -and $review[0].full_review) "Full regulatory review incomplete: $url"
            }
            Require ([string]$review[0].excerpt -and $review[0].excerpt.Length -ge 20) "Source review needs an inspected body excerpt: $url"
            if($snapshots[$url].status -eq 'success') {
                $excerpt=[regex]::Replace($review[0].excerpt,'\s+',' ').Trim()
                Require ($sourceText[$url].Contains($excerpt)) "Source excerpt absent from wrapper-fetched body: $url"
                if($review[0].PSObject.Properties['page_reviews']){
                    $body=$sourceText[$url].Replace(([string][char]13+[char]10),[string][char]10)
                    $position=0
                    Require ($review[0].text_sha256 -ceq $snapshots[$url].text_sha256) "Wrong reviewed document: $url"
                    foreach($part in $review[0].page_reviews){
                        $width=[int]$part.utf16_length
                        Require ($part.kind -ceq 'R' -and $part.assessment -and $part.excerpt.Length -ge 20 -and
                            $width -gt 0 -and $position+$width -le $body.Length) "Invalid page review: $url"
                        Require ($body.Substring($position,$width).Contains($part.excerpt)) "Page excerpt absent from range: $url"
                        $position+=$width
                    }
                    Require ($position -eq $body.Length) "Incomplete page range: $url"
                }
            } else {
                Text-Required $review[0].fallback_query "actual fallback query for failed source: $url"
                $owners=@($rows | Where-Object { $_.mode -eq 'source' -and $_.PSObject.Properties['source_reviews'] -and @($_.source_reviews | Where-Object { $_.url -ceq $url }).Count -gt 0 })
                Require (@($owners | Where-Object status -NE 'fallback_success').Count -eq 0) "Failed original source must be marked fallback_success, not recovered/no_update: $url"
            }
        }
    }
}
$entries=@{}; $seen=@{}
foreach ($feed in $discoveryInput.feeds) {
    if ($feed.raw_path) {
        Require ((Test-Path -LiteralPath $feed.raw_path) -and (Get-FileHash -LiteralPath $feed.raw_path -Algorithm SHA256).Hash -ceq $feed.sha256) "Feed snapshot modified/missing: $($feed.url)"
    }
    foreach ($entry in $feed.entries) { $entries[$entry.id]=$entry }
    if (($feed.status -notin @('success','no_update') -or $feed.retention_gap) -and -not $exceptions.ContainsKey('feed_fallback|'+$feed.id)) {
        $rows=@($evidence.coverage | Where-Object { $_.PSObject.Properties['feed_id'] -and $_.feed_id -ceq $feed.id -and $_.status -eq 'fallback_success' })
        Require ($rows.Count -gt 0) "Feed failure/staleness/retention gap needs current fallback: $($feed.url)"
        foreach ($row in $rows) {
            Text-Required $row.query_or_url 'feed fallback query'
            Text-Required $row.result 'feed fallback result'
            Require (@($row.result_urls).Count -gt 0) 'Feed fallback has no URLs.'
            $span=$row.search_window -split '~'
            $feedStart=if($feed.PSObject.Properties['window_start_kst']){$feed.window_start_kst}else{$discoveryInput.window_start_kst}
            Require ($span.Count -eq 2 -and $span[0] -le $feedStart -and $span[1] -ge $discoveryInput.run_end_kst) 'Feed fallback leaves a discovery gap.'
        }
    }
}
$candidateByUrl=@{}
$includedUrls=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach ($candidate in $evidence.discovery_candidates) {
    $key=ConvertTo-CanonicalSourceUrl $candidate.url
    Require (-not $candidateByUrl.ContainsKey($key)) "Duplicate candidate ledger URL: $key"
    $candidateByUrl[$key]=$candidate
    Text-Required $candidate.tv_path 'candidate TV relevance or reason out of scope'
    Text-Required $candidate.reason 'candidate decision reason'
    Require ($candidate.verification -in @('official','major_media','corroborated','unverified')) 'Invalid candidate verification.'
    Require ($candidate.reason_code -in @('new','follow_up','missed','no_material_change','out_of_scope','pure_promotion','unsupported','pending_verification')) 'Invalid candidate reason_code.'
    if($candidate.reason_code -eq 'pending_verification') {
        Require ($candidate.decision -eq 'unverified') 'Pending verification must remain unverified, not silently excluded.'
    }
    if ($candidate.decision -eq 'include') {
        foreach($url in @($candidate.basis_urls)+@($candidate.url)){$null=$includedUrls.Add([string]$url)}
        Require ($candidate.verification -ne 'unverified') 'Unverified candidate cannot be included.'
        Require ($candidate.reason_code -in @('new','follow_up','missed')) 'Included candidate lacks a new/material event.'
        Require (@($candidate.verification_urls).Count -gt 0) 'Included candidate needs verification URLs.'
        foreach ($url in $candidate.verification_urls) { $null=ConvertTo-CanonicalSourceUrl $url }
        if ($candidate.verification -eq 'corroborated') {
            $domains=@($candidate.verification_urls | ForEach-Object { ([uri]$_).Host -replace '^www\.','' } | Sort-Object -Unique)
            Require ($domains.Count -ge 2) 'Corroboration requires independent source domains.'
        }
    }
    if ($candidate.reason_code -eq 'no_material_change') {
        Require (@($candidate.basis_urls | Where-Object { (ConvertTo-CanonicalSourceUrl $_) -ne $key }).Count -gt 0) "Duplicate exclusion needs earlier announcement evidence. $($candidate.url)"
        Text-Required $candidate.compared_facts 'specific old/new facts compared for duplicate exclusion'
    }
    if ($candidate.verification -eq 'unverified') { Require ($candidate.decision -ne 'include') 'Unverified article promoted.' }
}
foreach ($group in $evidence.feed_triage) {
    Text-Required $group.reason 'feed triage reason'
    Require ($group.decision -in @('candidate','out_of_scope','pure_promotion','duplicate_entry')) 'Invalid feed triage decision.'
    Require (@($group.entry_ids).Count -gt 0) 'Empty feed triage group.'
    if ($group.decision -in @('out_of_scope','pure_promotion') -and @($group.entry_ids).Count -gt 1) {
        Require ([bool]$group.PSObject.Properties['entry_reviews']) 'Grouped exclusions require entry_reviews; blanket exclusion is not auditable.'
        Require (@($group.entry_reviews).Count -eq @($group.entry_ids).Count) 'Every grouped exclusion needs its own review.'
        foreach ($id in $group.entry_ids) {
            $reviews=@($group.entry_reviews | Where-Object { $_.entry_id -ceq $id })
            Require ($reviews.Count -eq 1) "Missing/duplicate exclusion review: $id"
            Text-Required $reviews[0].reason "specific exclusion reason: $id"
        }
    }
    foreach ($id in $group.entry_ids) {
        Require ($entries.ContainsKey($id)) "Unknown feed entry in triage: $id"
        Require (-not $seen.ContainsKey($id)) "Feed entry triaged twice: $id"
        $seen[$id]=$true
        # Preservation guard after date filtering, not a discovery allowlist or exclusion filter.
        if ($group.decision -eq 'out_of_scope' -and $entries[$id].title -match '(?i)\b(TV|TVs|television|projector|monitor|OLED|tvOS|webOS|Chromecast|Roku)\b|电视|電視|テレビ|프로젝터|모니터') {
            $url=$entries[$id].url
            Require ($url -and $candidateByUrl.ContainsKey((ConvertTo-CanonicalSourceUrl $url))) "Direct screen signal needs an inspected candidate decision, not blanket out_of_scope: $($entries[$id].title)"
        }
        if ($group.decision -eq 'candidate') {
            Require (@($group.candidate_urls).Count -gt 0) 'Candidate triage has no ledger links.'
            foreach ($url in $group.candidate_urls) { Require ($candidateByUrl.ContainsKey((ConvertTo-CanonicalSourceUrl $url))) 'Feed candidate disappeared before verification.' }
            if ($entries[$id].url) {
                Require ($candidateByUrl.ContainsKey((ConvertTo-CanonicalSourceUrl $entries[$id].url))) 'Collected candidate URL must be preserved in ledger.'
            }
        }
        if ($group.decision -eq 'duplicate_entry') {
            Require ($entries.ContainsKey($group.duplicate_of) -and $group.duplicate_of -ne $id) 'Invalid duplicate entry reference.'
            Require ($entries[$id].url -and $entries[$group.duplicate_of].url -and (ConvertTo-CanonicalSourceUrl $entries[$id].url) -eq (ConvertTo-CanonicalSourceUrl $entries[$group.duplicate_of].url)) 'Different event URLs cannot be discarded as duplicate feed entries.'
            $targets=@($evidence.feed_triage | Where-Object { $_.entry_ids -contains $group.duplicate_of -and $_.decision -ne 'duplicate_entry' })
            Require ($targets.Count -eq 1) 'Duplicate chain/cycle has no reviewed original.'
        }
    }
}
foreach ($id in $entries.Keys) { Require ($seen.ContainsKey($id)) "Unreviewed collected entry: $id" }
foreach ($prior in $discoveryInput.pending_candidates) {
    Require ($candidateByUrl.ContainsKey((ConvertTo-CanonicalSourceUrl $prior.url))) "Unverified candidate silently lost: $($prior.url)"
}
foreach ($item in $evidence.items) {
    $linked=$false
    foreach($source in $item.sources){
        if($includedUrls.Contains([string]$source.url)){$linked=$true;break}
    }
    Require $linked "Report item has no discovery decision: $($item.title)"
}
foreach ($prior in $discoveryInput.followups) {
    Require (@($evidence.followups | Where-Object { $_.id -ceq $prior.id }).Count -eq 1) "Scheduled event silently lost: $($prior.id)"
}
foreach ($followup in $evidence.followups) {
    foreach ($field in @('id','url','event','due_kst','status','reason')) { Text-Required $followup.$field "followup $field" }
    $null=ConvertTo-CanonicalSourceUrl $followup.url
    $due=ConvertFrom-Kst $followup.due_kst
    Require ($followup.status -in @('pending','resolved','cancelled')) 'Invalid followup status.'
    if ($due -le (ConvertFrom-Kst $discoveryInput.run_end_kst)) {
        Require ($candidateByUrl.ContainsKey((ConvertTo-CanonicalSourceUrl $followup.url))) 'Due event was not rechecked.'
    }
}
# Empty reports must receive an independent second discovery pass, not filler items.
if (-not $ResearchOnly -and @($evidence.items).Count -eq 0) {
    $auditStart=if ($discoveryInput.previous_empty) { Format-Kst ((ConvertFrom-Kst $discoveryInput.window_start_kst).AddDays(-4)) } else { $discoveryInput.window_start_kst }
    $audits=@('audit_hardware','audit_platform_services','audit_regulation')
    if($Scope -eq 'tv'){$audits=@('audit_hardware','audit_platform_services')}
    if($Scope -eq 'regulation'){$audits=@('audit_regulation')}
    foreach ($id in $audits) {
        $rows=@($evidence.coverage | Where-Object { $_.PSObject.Properties['plan_id'] -and $_.plan_id -ceq $id -and $_.mode -eq 'search' -and $_.status -in @('success','no_update') })
        Require ($rows.Count -gt 0) "Empty report requires independent recheck: $id"
        foreach ($row in $rows) {
            Text-Required $row.query_or_url 'independent audit query'
            Text-Required $row.result 'independent audit result'
            $span=$row.search_window -split '~'
            Require ($span.Count -eq 2 -and $span[0] -le $auditStart -and $span[1] -ge $discoveryInput.run_end_kst) 'Empty report audit window too short.'
            Require (@($row.result_urls).Count -gt 0) 'No independent audit result URLs.'
        }
    }
}
if ($TracePath) {
    $searchEvents=@(Get-ExternalSearchTrace $TracePath)
    Require ($searchEvents.Count -gt 0) 'No completed external web search in execution trace; research claims alone cannot authorize publication.'
    foreach ($row in @($evidence.coverage | Where-Object { $_.PSObject.Properties['mode'] -and $_.mode -eq 'search' })) {
        Require ($proofQueries.Contains([string]$row.query_or_url)) "Search query absent from actual tool trace: $($row.query_or_url)"
    }
    if($discoveryInput.schema_version -ge 2) {
        foreach($row in @($evidence.coverage | Where-Object { $_.PSObject.Properties['source_reviews'] })) {
            foreach($review in $row.source_reviews) {
                if($snapshots.ContainsKey($review.url) -and $snapshots[$review.url].status -ne 'success') {
                    Require ($proofQueries.Contains([string]$review.fallback_query)) "Failed source fallback absent from tool trace: $($review.url)"
                }
            }
        }
    }
    if($ResearchOnly){Write-Host "Research audit only: $($discoveryInput.checks.Count) checks, $($entries.Count) entries, $($exceptions.Count) outstanding limitations. No publication authorization."}
    else{Write-Host "Discovery evidence validation passed: $($discoveryInput.checks.Count) planned checks; $($entries.Count) collected entries reconciled; $($searchEvents.Count) external search events."}
} else {
    Write-Host 'Discovery evidence preflight passed; final wrapper validation still requires the execution trace.'
}
