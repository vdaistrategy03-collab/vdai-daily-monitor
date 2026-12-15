# Full progress stays in memory/files. User-facing tools return only pages.
function Get-MonitorProgress {
    param([string]$InputPath,[string]$EvidencePath,[string]$TracePath,[string]$QueriesPath='')
    $plan=Get-Content -LiteralPath $InputPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $scoped=$null -ne $plan.PSObject.Properties['lane']
    $coverage=@(); $triage=@(); $candidates=@(); $followups=@()
    if($EvidencePath -and (Test-Path -LiteralPath $EvidencePath)) {
        $evidence=Get-Content -LiteralPath $EvidencePath -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach($field in @('coverage','feed_triage','discovery_candidates','followups')) { if(-not $evidence.PSObject.Properties[$field]) { throw "Evidence missing array: $field" } }
        $coverage=@($evidence.coverage);$triage=@($evidence.feed_triage);$candidates=@($evidence.discovery_candidates);$followups=@($evidence.followups)
    }
    $queries=@(); if($TracePath -and (Test-Path -LiteralPath $TracePath)) { $queries=@(Get-ExecutedSearchQueries $TracePath) }
    $querySet=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach($q in $queries) { [void]$querySet.Add($q.query) }
    if($QueriesPath){[IO.File]::WriteAllText($QueriesPath,(ConvertTo-Json -InputObject @($querySet) -Compress),[Text.UTF8Encoding]::new($false))}
    $rowsById=@{}; $snapshots=@{}
    foreach($row in $coverage) { if($row.PSObject.Properties['plan_id']) { $rowsById[$row.plan_id]=@($rowsById[$row.plan_id])+@($row) } }
    foreach($s in $plan.source_snapshots) { $snapshots[$s.url]=$s }
    $pending=[Collections.Generic.List[object]]::new()
    foreach($check in $plan.checks) {
        foreach($mode in $check.modes) {
            $rows=@($rowsById[$check.id] | Where-Object { $_ -and $_.mode -eq $mode -and $_.status -in @('success','no_update','fallback_success') })
            $reason=''
            if(-not $rows.Count) { $reason='missing evidence' }
            elseif($mode -eq 'search') {
                if($check.PSObject.Properties['required_queries']) { foreach($query in $check.required_queries) { if(-not @($rows | Where-Object query_or_url -CEQ $query).Count) { $reason='required concrete query missing' } } }
                foreach($row in $rows) { if(-not $querySet.Contains($row.query_or_url)) { $reason='query absent from execution trace' } }
            } elseif($mode -eq 'source' -and $plan.schema_version -ge 2) {
                $reviews=@($rows | Where-Object { $_.PSObject.Properties['source_reviews'] } | ForEach-Object { $_.source_reviews })
                foreach($url in $check.source_urls) {
                    $review=@($reviews | Where-Object url -CEQ $url)
                    if($review.Count -ne 1 -or -not $review[0].PSObject.Properties['excerpt'] -or $review[0].excerpt.Length -lt 20) { $reason='source content review missing'; continue }
                    if(-not $snapshots.ContainsKey($url)) { $reason='source collection missing'; continue }
                    if($scoped){
                        $item=$review[0]
                        if(-not $item.PSObject.Properties['assessment'] -or -not $item.assessment){$reason='individual source assessment missing';continue}
                        if($check.bucket -match '_full_' -and (-not $item.PSObject.Properties['full_review'] -or $item.full_review -isnot [bool] -or -not $item.full_review)){
                            $reason='full original review required';continue
                        }
                        if($snapshots[$url].status -eq 'success'){
                            $excerpt=[regex]::Replace($item.excerpt,'\s+',' ').Trim()
                            $text=Get-Content -LiteralPath $snapshots[$url].text_path -Encoding UTF8 -Raw
                            if(-not $text.Contains($excerpt)){$reason='excerpt absent from original';continue}
                        }elseif(-not @($rows | Where-Object status -EQ 'fallback_success').Count){
                            $reason='original failed, document an actual alternative as fallback_success';continue
                        }
                    }
                    if($snapshots[$url].status -ne 'success' -and (-not $review[0].PSObject.Properties['fallback_query'] -or -not $querySet.Contains($review[0].fallback_query))) { $reason='source fallback absent from trace' }
                }
            }
            if($reason) { $pending.Add([pscustomobject]@{kind='check';id=$check.id;bucket=$check.bucket;mode=$mode;subject=$check.subject;window=$check.window;source_urls=$check.source_urls;required_queries=@(if($check.PSObject.Properties['required_queries']){$check.required_queries});reason=$reason}) }
        }
    }
    $seen=@{};foreach($g in $triage) {foreach($id in $g.entry_ids){$seen[$id]=$true}}
    $ledger=@{};foreach($c in $candidates){$ledger[(ConvertTo-CanonicalSourceUrl $c.url)]=$true}
    foreach($feed in $plan.feeds) {
        if($feed.status -notin @('success','no_update') -or $feed.retention_gap) {
            $rows=@($coverage | Where-Object { $_.PSObject.Properties['feed_id'] -and $_.feed_id -ceq $feed.id -and $_.status -eq 'fallback_success' })
            $feedStart=if($feed.PSObject.Properties['window_start_kst']){$feed.window_start_kst}else{$plan.window_start_kst}
            if(-not $rows.Count -or -not @($rows | Where-Object { $querySet.Contains($_.query_or_url) }).Count) { $pending.Add([pscustomobject]@{kind='feed_fallback';id=$feed.id;bucket='failed_fallbacks';url=$feed.url;window=($feedStart+'~'+$plan.run_end_kst);reason='current feed fallback required'}) }
        }
        foreach($entry in $feed.entries) { if(-not $seen.ContainsKey($entry.id)) { $pending.Add([pscustomobject]@{kind='entry';id=$entry.id;bucket='priority_rss_media';feed_id=$feed.id;title=$entry.title;reason='RSS entry not reviewed'}) } }
    }
    foreach($prior in $plan.pending_candidates) { if(-not $ledger.ContainsKey((ConvertTo-CanonicalSourceUrl $prior.url))) { $pending.Add([pscustomobject]@{kind='candidate';id=$prior.url;bucket='failed_fallbacks';title=$prior.title;reason='previous unverified candidate requires recheck'}) } }
    foreach($f in $plan.followups) {
        if(-not @($followups | Where-Object id -CEQ $f.id).Count -or ($f.due_kst -le $plan.run_end_kst -and -not $ledger.ContainsKey((ConvertTo-CanonicalSourceUrl $f.url)))) { $pending.Add([pscustomobject]@{kind='followup';id=$f.id;bucket='event_active_search';url=$f.url;reason='followup reconciliation required'}) }
    }
    return [pscustomobject]@{planned_checks=@($plan.checks).Count;executed_query_count=$querySet.Count;pending_count=$pending.Count;pending=@($pending.ToArray());by_kind=@($pending | Group-Object kind | Select-Object Name,Count);by_bucket=@($pending | Group-Object bucket | Select-Object Name,Count)}
}
