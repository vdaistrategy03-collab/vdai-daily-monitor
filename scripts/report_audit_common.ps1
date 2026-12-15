# Shared read-only parsing helpers. Dot-sourcing this file performs no I/O.
function Get-RunControlText {
    param([string]$Path)
    # Stream old logs; ignore JSONL model/tool bodies and quoted success markers.
    $reader=[IO.StreamReader]::new($Path,[Text.Encoding]::UTF8)
    $lines=[Collections.Generic.List[string]]::new()
    try {
        while($null -ne ($line=$reader.ReadLine())) {
            if($line -match '^(?:\[\d{4}-[^\]]+\] |[a-z_]+=|Coverage handoff validation passed|Report (?:format|evidence) validation passed|Discovery evidence validation passed:|Validated draft retained;|Preparation completed;)') { $lines.Add($line) }
        }
    } finally { $reader.Dispose() }
    return ($lines -join "`n")
}
function Get-ReportItems {
    param([string]$Text, [string]$Report = '')
    foreach ($section in [regex]::Matches($Text, '(?ms)^## (?<name>[^\r\n]+)\r?\n(?<body>.*?)(?=^## |\z)')) {
        if ($section.Groups['name'].Value -notin @('신규 발표 확인 사항','간접 서비스','AI 규제 동향','기타 항목')) { continue }
        foreach ($item in [regex]::Matches($section.Groups['body'].Value, '(?ms)^\d+\.\s+\*\*(?<title>[^\r\n]+?)\*\*(?<body>.*?)(?=^\d+\.\s+\*\*|\z)')) {
            $body = $item.Groups['body'].Value
            $urls = @([regex]::Matches($body, '(?<!!)\[[^\]\r\n]+\]\((?<url>https?://[^\s)]+)\)') | ForEach-Object { $_.Groups['url'].Value } | Sort-Object -Unique)
            $relevance = [regex]::Match($body, '관련성[: ]+([상중하])').Groups[1].Value
            $importance = [regex]::Match($body, '중요도[: ]+([상중하])').Groups[1].Value
            $candidateTitle=$item.Groups['title'].Value.Trim()
            if($candidateTitle.StartsWith('[') -and $candidateTitle.EndsWith(']')){
                $candidateTitle=$candidateTitle.Substring(1,$candidateTitle.Length-2).Trim()
            }
            [pscustomobject]@{
                report=$Report; section=$section.Groups['name'].Value; title=$item.Groups['title'].Value
                entity_candidate=($candidateTitle -split '[:：]',2)[0].Trim()
                relevance=$relevance; importance=$importance; urls=$urls; body=$body.Trim()
            }
        }
    }
}

function ConvertTo-CanonicalSourceUrl {
    param([string]$Url)
    $uri = [uri]$Url
    if (-not $uri.IsAbsoluteUri -or $uri.Scheme -notin @('http','https')) { throw "Invalid source URL: $Url" }
    $query = @($uri.Query.TrimStart('?') -split '&' | Where-Object { $_ -and $_ -notmatch '^(utm_[^=]*|fbclid|gclid|mc_cid|mc_eid)=' } | Sort-Object)
    $result = $uri.GetLeftPart([System.UriPartial]::Path).TrimEnd('/')
    if ($query.Count) { $result += '?' + ($query -join '&') }
    return $result
}

function Test-PublishedRunLog {
    param([string]$Text)
    # Only wrapper log lines count: quoted prompts and model prose cannot mark a publish.
    $evidenceValid = ($Text -notmatch '(?m)^evidence_contract=1\s*$') -or ($Text -match '(?m)^Report evidence validation passed')
    $discoveryValid = ($Text -notmatch '(?m)^discovery_contract=1\s*$') -or ($Text -match '(?m)^Discovery evidence validation passed:')
    return $discoveryValid -and $evidenceValid -and ($Text -match '(?m)^\[\d{4}-[^\]\r\n]+\] Finished with exit code 0\.\s*$') -and
        ($Text -match '(?m)^Coverage handoff validation passed') -and
        ($Text -match '(?m)^Report format validation passed\.') -and
        ($Text -match '(?m)^\[\d{4}-[^\]\r\n]+\] (Publish completed\.|No report changes to publish\.)\s*$')
}

function Test-QuotaFailure {
    param([string]$Output)
    foreach ($line in ($Output -split '\r?\n')) {
        if (-not $line.TrimStart().StartsWith('{')) { continue }
        try { $event=$line | ConvertFrom-Json } catch { continue }
        if ($event.type -eq 'error' -and $event.PSObject.Properties['message']) {
            if ($event.message -match '(?i)usage limit|insufficient_quota|usage_limit_reached') { return $true }
        }
        if ($event.type -eq 'turn.failed' -and $event.PSObject.Properties['error'] -and $event.error -and $event.error.PSObject.Properties['message']) {
            if ($event.error.message -match '(?i)usage limit|insufficient_quota|usage_limit_reached') { return $true }
        }
    }
    return $Output -match '(?im)^\s*(?:ERROR:\s*)?(?:you.ve hit your usage limit|usage limit (?:has been )?(?:reached|exceeded)|.*\b(?:insufficient_quota|usage_limit_reached)\b)'
}

function Write-MonitorState {
    param([string]$LogDir, [string]$ReportDate, [string]$Status, [string]$Detail, [string]$RunLog, [string]$RetryAfterUtc = '')
    $state = [ordered]@{ report_date=$ReportDate; status=$Status; updated_at_utc=[DateTimeOffset]::UtcNow.ToString('o'); detail=$Detail; run_log=$RunLog; retry_after_utc=$RetryAfterUtc }
    $target = Join-Path $LogDir 'monitor_status.json'
    $temp = "$target.$PID.tmp"
    $state | ConvertTo-Json | Set-Content -LiteralPath $temp -Encoding UTF8
    Move-Item -LiteralPath $temp -Destination $target -Force
    if ($Status -in @('failed','quota_blocked','unpublished')) {
        $state | ConvertTo-Json -Compress | Add-Content -LiteralPath (Join-Path $LogDir 'alerts.jsonl') -Encoding UTF8
    }
}
