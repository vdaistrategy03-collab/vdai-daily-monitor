# Deterministic discovery helpers; dot-sourcing performs no I/O.
function Get-DiscoveryId {
    param([string]$Text)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Text)))).Replace('-','').ToLowerInvariant() }
    finally { $sha.Dispose() }
}
function ConvertFrom-Kst {
    param([string]$Text)
    return [datetime]::ParseExact($Text,"yyyy-MM-dd HH:mm 'KST'",[cultureinfo]::InvariantCulture)
}
function Format-Kst { param([datetime]$Value) return $Value.ToString("yyyy-MM-dd HH:mm 'KST'") }
function Get-FeedDate {
    param([string]$Text)
    if (-not $Text) { return $null }
    $date=[DateTimeOffset]::MinValue
    $Text=$Text.Trim() -replace '\s+GMT$',' +00:00' -replace '\s+UTC$',' +00:00'
    if ([DateTimeOffset]::TryParse($Text,[cultureinfo]::InvariantCulture,[Globalization.DateTimeStyles]::AssumeUniversal,[ref]$date)) { return $date }
    return $null
}
function Read-ExecutionTraceSnapshot {
    param([string]$Path)
    # Bound the read to the file size at open time, even while the runner appends.
    $stream=[IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
    try {
        $remaining=$stream.Length
        $memory=[IO.MemoryStream]::new()
        try {
            $buffer=New-Object byte[] 65536
            while($remaining -gt 0) {
                $count=$stream.Read($buffer,0,[int][Math]::Min($remaining,$buffer.Length))
                if(-not $count) { break }
                $memory.Write($buffer,0,$count); $remaining-=$count
            }
            return [Text.Encoding]::UTF8.GetString($memory.ToArray()).TrimStart([char]0xFEFF)
        } finally { $memory.Dispose() }
    } finally { $stream.Dispose() }
}
function Get-ExternalSearchTrace {
    param([string]$Path)
    $snapshot=Read-ExecutionTraceSnapshot $Path
    # A live writer may be partway through its final line; never treat it as a complete event.
    $lines=$snapshot -split '\r?\n'
    for($lineIndex=0;$lineIndex -lt $lines.Count;$lineIndex++) {
        $line=$lines[$lineIndex]
        if (-not $line.Trim()) { continue }
        try { $event=$line | ConvertFrom-Json } catch {
            if($lineIndex -eq $lines.Count-1 -and -not $snapshot.EndsWith("`n")){continue}
            throw 'Malformed structured execution trace.'
        }
        if ($event.type -ne 'item.completed' -or -not $event.PSObject.Properties['item']) { continue }
        $item=$event.item
        if ($item.PSObject.Properties['status'] -and $item.status -in @('failed','in_progress')) { continue }
        $external=$item.type -eq 'web_search'
        if ($item.type -eq 'mcp_tool_call' -and $item.PSObject.Properties['tool']) {
            $external=$item.tool -match '(web.*(search|run)|search.*web|web_search)'
            if ($item.PSObject.Properties['error'] -and $null -ne $item.error) { $external=$false }
            if ($item.PSObject.Properties['result'] -and $item.result -and $item.result.PSObject.Properties['isError'] -and $item.result.isError) { $external=$false }
        }
        if ($external) { $item | ConvertTo-Json -Depth 100 -Compress }
    }
}
function Get-ExecutedSearchQueries {
    param([string]$Path)
    # Inspect tool INPUT fields only. Result text and quoted earlier logs are not proof.
    foreach ($json in @(Get-ExternalSearchTrace $Path)) {
        $item=$json | ConvertFrom-Json
        $queries=@()
        if ($item.type -eq 'web_search') {
            if ($item.PSObject.Properties['action'] -and $item.action) {
                $action=$item.action
                if ($action.PSObject.Properties['type'] -and $action.type -ne 'search') { continue }
                if ($action.PSObject.Properties['queries']) { $queries+=@($action.queries) }
                elseif ($action.PSObject.Properties['query']) { $queries+=@($action.query) }
            }
            if (-not $queries.Count -and $item.PSObject.Properties['query']) { $queries+=@($item.query) }
        } elseif ($item.PSObject.Properties['arguments']) {
            $arguments=$item.arguments
            if ($arguments -is [string]) { try { $arguments=$arguments | ConvertFrom-Json } catch { continue } }
            if ($arguments.PSObject.Properties['search_query']) {
                foreach ($query in $arguments.search_query) { if ($query.PSObject.Properties['q']) { $queries+=@($query.q) } }
            }
        }
        foreach ($query in $queries) {
            if (-not [string]::IsNullOrWhiteSpace([string]$query)) {
                [pscustomobject]@{query=[string]$query;event_id=$(if($item.PSObject.Properties['id']){$item.id}else{''})}
            }
        }
    }
}
function Read-DiscoveryFeed {
    param([string]$Text,[string]$SourceUrl,[datetime]$StartKst,[datetime]$EndKst)
    $settings=[Xml.XmlReaderSettings]::new()
    $settings.DtdProcessing=[Xml.DtdProcessing]::Prohibit
    $settings.XmlResolver=$null
    $reader=[Xml.XmlReader]::Create([IO.StringReader]::new($Text),$settings)
    try { $doc=[Xml.XmlDocument]::new(); $doc.XmlResolver=$null; $doc.Load($reader) } finally { $reader.Dispose() }
    if ($doc.DocumentElement.LocalName -notin @('rss','feed','RDF')) { throw 'Not an RSS/Atom document.' }
    $entries=@(); $allDates=@(); $undated=0; $ordinal=0
    # Parse every entry, including non-English titles, before filtering dates.
    foreach ($node in $doc.SelectNodes('//*[local-name()="item" or local-name()="entry"]')) {
        $ordinal++
        $fields=@{}
        foreach ($name in @('title','description','summary','content','encoded','pubDate','published','updated','date')) {
            $child=$node.SelectSingleNode('./*[local-name()="'+$name+'"]')
            $fields[$name]=if ($child) { $child.InnerText } else { '' }
        }
        $dates=@(@('pubDate','published','updated','date') | ForEach-Object { Get-FeedDate $fields[$_] } | Where-Object { $null -ne $_ })
        $allDates+=@($dates | ForEach-Object { $_.ToOffset([TimeSpan]::FromHours(9)).DateTime })
        if ($dates.Count -eq 0) { $undated++ }
        $inWindow=@($dates | Where-Object { $k=$_.ToOffset([TimeSpan]::FromHours(9)).DateTime; $k -ge $StartKst -and $k -le $EndKst }).Count -gt 0
        if ($dates.Count -gt 0 -and -not $inWindow) { continue }
        $url=''
        foreach ($link in $node.SelectNodes('./*[local-name()="link"]')) {
            if ($link.HasAttribute('href') -and ($link.GetAttribute('rel') -in @('','alternate'))) { $url=$link.GetAttribute('href'); break }
            if ($link.InnerText.Trim()) { $url=$link.InnerText.Trim(); break }
        }
        if ($url) { try { $url=([uri]::new([uri]$SourceUrl,$url)).AbsoluteUri } catch { $url='' } }
        $summary=@('description','summary','content','encoded') | ForEach-Object { $fields[$_] } | Where-Object { $_ }
        $categories=@($node.SelectNodes('./*[local-name()="category"]') | ForEach-Object { if ($_.HasAttribute('term')) { $_.GetAttribute('term') } else { $_.InnerText } })
        $id=Get-DiscoveryId ($SourceUrl+'|'+$url+'|'+$fields.title+'|'+($dates -join '|')+'|'+$ordinal)
        $entries+= [ordered]@{id=$id;url=$url;title=$fields.title;summary=($summary -join "`n");categories=$categories;published=$fields.pubDate+$fields.published+$fields.date;updated=$fields.updated;date_status=$(if ($dates.Count) {'in_window'} else {'unknown'} )}
    }
    $latest=if ($allDates.Count) { ($allDates | Sort-Object -Descending)[0] } else { $null }
    $oldest=if ($allDates.Count) { ($allDates | Sort-Object)[0] } else { $null }
    return [ordered]@{entries=$entries;parsed_count=$ordinal;undated_count=$undated;latest_kst=$(if($latest){Format-Kst $latest}else{''});oldest_kst=$(if($oldest){Format-Kst $oldest}else{''});retention_gap=($null -ne $oldest -and $oldest -gt $StartKst);stale=($null -eq $latest -or $latest -lt $StartKst)}
}
function Get-DiscoveryBucketWindow {
    param([string]$Bucket,[string]$PreviousHandoff,[datetime]$Start,[datetime]$End)
    $lastText=[regex]::Match($PreviousHandoff,'(?m)^bucket\.'+[regex]::Escape($Bucket)+'=[^\r\n]*last_completed_end_kst=([^\r\n]+)').Groups[1].Value.Trim()
    $last=if ($lastText -and $lastText -ne 'none') { ConvertFrom-Kst $lastText } else { $null }
    $days=@{lang_mon_in_hi_pt_es=1;lang_wed_de_fr_it_tr=3;lang_fri_zh_tw_id_vi_th_ar=5;ai_tier2_weekly=1;ai_p0_full_weekly=1;ai_p1_full_weekly=1}
    $due=$null
    if ($days.ContainsKey($Bucket)) { $due=$End.Date.AddDays(-((([int]$End.DayOfWeek-$days[$Bucket])+7)%7)) }
    elseif ($Bucket -in @('ai_p2_full_monthly','event_calendar_monthly')) { $due=[datetime]::new($End.Year,$End.Month,1) }
    if ($null -ne $due -and $null -ne $last -and $last -ge $due) { return $null }
    $begin=$Start
    if ($null -ne $due) {
        if ($null -eq $last) { $begin=@($Start,$End.AddDays(-14)) | Sort-Object | Select-Object -First 1 }
        elseif ($End.Date -eq $due -and $last -ge $End.AddDays(-7)) { $begin=$End.AddDays(-7) }
        else { $begin=$last }
    } elseif ($null -ne $last -and $last -lt $begin) { $begin=$last }
    return (Format-Kst $begin)+'~'+(Format-Kst $End)
}
