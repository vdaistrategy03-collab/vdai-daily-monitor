# Reuse facts, never fabricate search traces or advance published coverage windows.
function Repair-MonitorSearchRows {
    param([string]$EvidencePath,[string]$TracePath,[string]$InputPath='')
    $data=Get-Content -LiteralPath $EvidencePath -Raw -Encoding UTF8 | ConvertFrom-Json
    $queries=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach($q in @(Get-ExecutedSearchQueries $TracePath)){[void]$queries.Add($q.query)}
    $changed=0; $rows=[Collections.Generic.List[object]]::new()
    foreach($row in $data.coverage){
        $parts=@([regex]::Split([string]$row.query_or_url,' \| '))
        if($row.mode -eq 'search' -and $parts.Count -gt 1 -and -not $queries.Contains($row.query_or_url) -and @($parts | Where-Object {-not $queries.Contains($_)}).Count -eq 0){
            foreach($part in $parts){$copy=$row | ConvertTo-Json -Depth 30 | ConvertFrom-Json; $copy.query_or_url=$part; $rows.Add($copy)}
            $changed++
        }else{$rows.Add($row)}
    }
    if($InputPath){
        # Only replace an invalid attempt after all planned queries for this ID have live proof.
        $plan=Get-Content -LiteralPath $InputPath -Encoding UTF8 -Raw | ConvertFrom-Json
        $saved=@{}
        foreach($row in $rows){
            if($row.mode -ne 'search' -or -not $row.PSObject.Properties['plan_id'] -or -not $queries.Contains($row.query_or_url)){continue}
            if(-not $saved.ContainsKey($row.plan_id)){$saved[$row.plan_id]=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)}
            [void]$saved[$row.plan_id].Add($row.query_or_url)
        }
        $done=@{}
        foreach($c in $plan.checks){
            if(-not $saved.ContainsKey($c.id) -or -not $c.PSObject.Properties['required_queries'] -or -not $c.required_queries.Count){continue}
            if(-not @($c.required_queries | Where-Object {-not $saved[$c.id].Contains($_)}).Count){$done[$c.id]=$true}
        }
        $superseded=@($rows | Where-Object {$_.mode -eq 'search' -and $_.PSObject.Properties['plan_id'] -and $done.ContainsKey($_.plan_id) -and -not $queries.Contains($_.query_or_url)})
        if($superseded.Count){
            $backup="$EvidencePath.superseded_$([guid]::NewGuid().ToString('N')).json"
            Copy-Item -LiteralPath $EvidencePath -Destination $backup
            foreach($row in $superseded){[void]$rows.Remove($row);$changed++}
        }
    }
    if($changed){$data.coverage=@($rows.ToArray());$temp="$EvidencePath.repair.tmp";$data|ConvertTo-Json -Depth 40|Set-Content -LiteralPath $temp -Encoding UTF8;Move-Item -LiteralPath $temp -Destination $EvidencePath -Force}
    return $changed
}
function Get-EntryFingerprint($Entry){
    return Get-DiscoveryId ((@($Entry.url,$Entry.title,($Entry.summary -join '|'),($Entry.categories -join '|'),($Entry.published -join '|'),($Entry.updated -join '|'))) -join "`n")
}
function Import-MonitorPriorTriage {
    param([string]$LogDir,[string]$InputPath,[string]$EvidencePath)
    $plan=Get-Content $InputPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $current=Get-Content $EvidencePath -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach($file in @(Get-ChildItem $LogDir -Filter 'checkpoint_*.json' | Sort-Object Name -Descending)){
        $stamp=$file.BaseName.Substring(11);$oldInput=Join-Path $LogDir "discovery_$stamp.json";$oldEvidence=Join-Path $LogDir "evidence_$stamp.json"
        if(-not (Test-Path $oldInput) -or -not (Test-Path $oldEvidence) -or $oldEvidence -eq $EvidencePath){continue}
        $checkpoint=Get-Content $file.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
        if($checkpoint.run_end_kst -ge $plan.run_end_kst -or $checkpoint.published_commit -ne $plan.published_commit){continue}
        if((Get-FileHash $oldInput).Hash -ne $checkpoint.discovery_hash){continue}
        $oldPlan=Get-Content $oldInput -Raw -Encoding UTF8|ConvertFrom-Json
        $old=Get-Content $oldEvidence -Raw -Encoding UTF8|ConvertFrom-Json
        $priorEntries=@{};foreach($entry in $oldPlan.feeds.entries){$priorEntries[$entry.id]=$entry}
        $currentEntries=@{};foreach($entry in $plan.feeds.entries){$currentEntries[(Get-EntryFingerprint $entry)]=$entry.id}
        $seen=@{};foreach($group in $current.feed_triage){foreach($id in $group.entry_ids){$seen[$id]=$true}}
        $count=0
        foreach($group in $old.feed_triage){
            # Only stable editorial exclusions. News candidates and duplicate judgements need current history review.
            if($group.decision -notin @('out_of_scope','pure_promotion')){continue}
            foreach($id in $group.entry_ids){
                if(-not $priorEntries.ContainsKey($id)){continue}
                if($group.decision -eq 'out_of_scope' -and $priorEntries[$id].title -match '(?i)\b(TV|TVs|television|projector|monitor|OLED|tvOS|webOS|Chromecast|Roku)\b|电视|電視|テレビ|프로젝터|모니터'){continue}
                $key=Get-EntryFingerprint $priorEntries[$id];if(-not $currentEntries.ContainsKey($key)){continue}
                $newId=$currentEntries[$key];if($seen.ContainsKey($newId)){continue}
                $reason=$group.reason
                if($group.entry_ids.Count -gt 1){
                    if(-not $group.PSObject.Properties['entry_reviews']){continue}
                    $review=@($group.entry_reviews|Where-Object entry_id -CEQ $id);if($review.Count -ne 1){continue};$reason=$review[0].reason
                }
                $current.feed_triage+=@([pscustomobject]@{entry_ids=@($newId);decision=$group.decision;reason=$reason;candidate_urls=@();duplicate_of='';reused_from=$oldEvidence;content_fingerprint=$key})
                $seen[$newId]=$true;$count++
            }
        }
        $current | Add-Member -NotePropertyName prior_research_reference -NotePropertyValue $oldEvidence -Force
        $temp="$EvidencePath.reuse.tmp";$current|ConvertTo-Json -Depth 40|Set-Content $temp -Encoding UTF8;Move-Item $temp $EvidencePath -Force
        return "reused_rss_exclusions=$count prior_research_reference=$oldEvidence"
    }
    return 'reused_rss_exclusions=0'
}
