param(
    [Parameter(Mandatory=$true)][ValidateSet('summary','checks','entries','pending','sources','source_text','history','entities','handoff','evidence','document','log')][string]$Kind,
    [Parameter(Mandatory=$true)][string]$Path,
    [string]$Id='', [string]$Bucket='', [string]$Query='',
    [ValidateRange(0,100000000)][int]$Offset=0,
    [ValidateRange(1,30)][int]$Limit=8,
    [ValidateRange(500,12000)][int]$Chars=6000
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
function Clip($value,[int]$count=700) {
    $s=[string]$value
    if($s.Length -gt $count){return $s.Substring(0,$count)+' [TRUNCATED: inspect this record separately]'}
    return $s
}
if($Kind -eq 'log') {
    . (Join-Path $PSScriptRoot 'report_audit_common.ps1')
    $records=@((Get-RunControlText -Path $Path) -split '\r?\n' | Where-Object { $_ -and (-not $Query -or $_ -match [regex]::Escape($Query)) } | ForEach-Object { Clip $_ 800 })
} elseif($Kind -in @('document','source_text')) {
    $text=Get-Content -LiteralPath $Path -Raw -Encoding UTF8
    if($Query) {
        $records=@([regex]::Matches($text,[regex]::Escape($Query),[Text.RegularExpressions.RegexOptions]::IgnoreCase) | ForEach-Object { $start=[Math]::Max(0,$_.Index-180); [pscustomobject]@{char_offset=$start;text=$text.Substring($start,[Math]::Min(700,$text.Length-$start))} })
    } else {
        $length=[Math]::Min($Chars,[Math]::Max(0,$text.Length-$Offset))
        [ordered]@{path=$Path;total_chars=$text.Length;offset=$Offset;next_offset=$(if($Offset+$length -lt $text.Length){$Offset+$length}else{$null});text=$(if($length){$text.Substring($Offset,$length)}else{''})} | ConvertTo-Json -Compress
        exit 0
    }
} else {
    $data=Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
    switch($Kind) {
        summary { [ordered]@{run_end_kst=$data.run_end_kst;window_start_kst=$data.window_start_kst;bootstrap=$data.bootstrap;checks=@($data.checks).Count;feeds=@($data.feeds).Count;entries=@($data.feeds | ForEach-Object {$_.entries}).Count;pending_candidates=@($data.pending_candidates).Count;by_bucket=@($data.checks | Group-Object bucket | Select-Object Name,Count)} | ConvertTo-Json -Compress -Depth 5; exit 0 }
        checks { $records=@($data.checks | Where-Object {(-not $Id -or $_.id -ceq $Id) -and (-not $Bucket -or $_.bucket -eq $Bucket)}) }
        entries { $records=@($data.feeds | ForEach-Object { $feed=$_; foreach($entry in $feed.entries){if(-not $Id -or $entry.id -ceq $Id){[ordered]@{id=$entry.id;feed_id=$feed.id;url=$entry.url;title=$entry.title;summary=(Clip $entry.summary);summary_chars=([string]$entry.summary).Length;categories=$entry.categories;published=$entry.published;updated=$entry.updated;date_status=$entry.date_status;raw_path=$feed.raw_path}}} }) }
        pending { $records=@($data.pending_candidates | Where-Object { -not $Id -or $_.url -ceq $Id } | Select-Object url,title,published_at,event_date,decision,reason,verification) }
        sources { $records=@($data.source_snapshots | Where-Object {-not $Id -or $_.url -ceq $Id} | Select-Object url,status,title,text_path,raw_path,error,last_modified) }
        history { $records=@($data.items | Where-Object { (-not $Id -or $_.report -eq $Id) -and (-not $Query -or (($_.title+' '+$_.body+' '+($_.urls -join ' ')) -match [regex]::Escape($Query))) } | ForEach-Object { [ordered]@{report=$_.report;title=$_.title;relevance=$_.relevance;importance=$_.importance;urls=$_.urls;body=(Clip $_.body 1200)} }) }
        entities { $records=@($data.entity_candidates) }
        handoff { $records=@($data.previous_handoff -split '\r?\n' | Where-Object { $_ -and (-not $Query -or $_ -match [regex]::Escape($Query)) }) }
        evidence {
            if(-not $Id) { $records=@($data.PSObject.Properties | ForEach-Object { [ordered]@{field=$_.Name;count=@($_.Value).Count} }) }
            else { if(-not $data.PSObject.Properties[$Id]) {throw "Unknown evidence field: $Id"}; $records=@($data.$Id | Where-Object { -not $Query -or (($_ | ConvertTo-Json -Depth 20 -Compress) -match [regex]::Escape($Query)) }) }
        }
    }
}
$page=[Collections.Generic.List[object]]::new();$used=0
foreach($record in @($records | Select-Object -Skip $Offset -First $Limit)) {
    $json=$record | ConvertTo-Json -Depth 30 -Compress
    if($used+$json.Length -gt $Chars -and $page.Count){break}
    if($json.Length -gt $Chars){$page.Add([ordered]@{oversized=$true;record_offset=$Offset;preview=(Clip $json ($Chars-200));instruction='Parse JSON locally and select only needed fields; do not print the full file.'});break}
    $page.Add($record);$used+=$json.Length
}
[ordered]@{kind=$Kind;total=$records.Count;offset=$Offset;returned=$page.Count;next_offset=$(if($Offset+$page.Count -lt $records.Count){$Offset+$page.Count}else{$null});records=@($page.ToArray())} | ConvertTo-Json -Depth 40 -Compress
