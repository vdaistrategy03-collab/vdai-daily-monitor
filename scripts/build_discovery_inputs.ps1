param(
    [Parameter(Mandatory=$true)][string]$RepoRoot,
    [Parameter(Mandatory=$true)][string]$HistoryPath,
    [Parameter(Mandatory=$true)][string]$WindowStartKst,
    [Parameter(Mandatory=$true)][string]$RunEndKst,
    [Parameter(Mandatory=$true)][string]$OutputPath,
    [string]$LogDir='',
    [switch]$Offline,
    [ValidateSet('all','tv','regulation')][string]$Lane='all',
    [string]$TargetStatePath='',
    [ValidateRange(1,60)][int]$TimeoutSeconds=15
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'report_audit_common.ps1')
. (Join-Path $PSScriptRoot 'discovery_common.ps1')
. (Join-Path $PSScriptRoot 'discovery_queries.ps1')
. (Join-Path $PSScriptRoot 'source_snapshots.ps1')
$history=Get-Content -LiteralPath $HistoryPath -Raw -Encoding UTF8 | ConvertFrom-Json
$end=ConvertFrom-Kst $RunEndKst
$start=@((ConvertFrom-Kst $WindowStartKst),$end.AddHours(-72)) | Sort-Object | Select-Object -First 1
$bootstrap=-not ($history.PSObject.Properties['previous_discovery_validated'] -and $history.previous_discovery_validated)
$planPreviousHandoff=$history.previous_handoff
if ($bootstrap) {
    # Do not treat old self-reported completeness as validated discovery.
    # This expands discovery only; the authoritative report window is unchanged.
    $start=@($start,$end.AddDays(-14)) | Sort-Object | Select-Object -First 1
    $planPreviousHandoff=''
}
if ((ConvertFrom-Kst $WindowStartKst) -gt $end) { throw 'Discovery window starts after run end.' }
$checks=[Collections.Generic.List[object]]::new()
$targetWindows=@{}
if($TargetStatePath){
    $targetState=Get-Content -LiteralPath $TargetStatePath -Raw -Encoding UTF8 | ConvertFrom-Json
    if($targetState.PSObject.Properties['missed_from'] -and $targetState.missed_from){
        $start=@($start,(ConvertFrom-Kst $targetState.missed_from)) | Sort-Object | Select-Object -First 1
    }
    foreach($record in $targetState.targets){
        $targetWindows[$record.id]=$record
    }
}
function Add-Check {
    param([string]$Id,[string]$Bucket,[string]$Subject,[string[]]$Modes=@('search'),[string[]]$Urls=@())
    $isReg=$Bucket.StartsWith('ai_')
    if(($Lane -eq 'tv' -and $isReg) -or ($Lane -eq 'regulation' -and -not $isReg)){return}
    $window=Get-DiscoveryBucketWindow $Bucket $planPreviousHandoff $start $end
    if($targetWindows.ContainsKey($Id)){
        $state=$targetWindows[$Id]
        if($state.retry_from){
            $earliest=$state.retry_from
            if($window -and ($window -split '~')[0] -lt $earliest){$earliest=($window -split '~')[0]}
            $window=$earliest+'~'+$RunEndKst
        }elseif($window -and $state.completed -and $state.completed -lt $RunEndKst -and $Bucket -notmatch 'weekly|monthly|lang_(mon|wed|fri)_'){
            $overlap=Format-Kst ($end.AddHours(-72))
            $window=(@($overlap,$state.completed) | Sort-Object | Select-Object -First 1)+'~'+$RunEndKst
        }
    }
    if ($null -eq $window) { return }
    $checks.Add([ordered]@{id=$Id;bucket=$Bucket;subject=$Subject;modes=$Modes;source_urls=$Urls;window=$window})
}
$sourceCatalog=Join-Path $RepoRoot 'docs/monitor_sources.md'
if(-not (Test-Path -LiteralPath $sourceCatalog)) { $sourceCatalog=Join-Path $RepoRoot 'AGENTS.md' }
$agents=Get-Content -LiteralPath $sourceCatalog -Raw -Encoding UTF8
$sourceRows=@([regex]::Matches($agents,'(?m)^- ([^\r\n:]+): (https://[^\s\)]+)') | ForEach-Object { [pscustomobject]@{name=$_.Groups[1].Value;url=$_.Groups[2].Value.TrimEnd('.') } })
$agencyBlock=[regex]::Match($agents,'(?ms)^## 규제기관\s*\n(.*?)(?=^## |\z)').Groups[1].Value
$mediaBlock=[regex]::Match($agents,'(?ms)^## 매체\s*\n(.*?)(?=^## |\z)').Groups[1].Value
$feedSources=@($sourceRows | Where-Object {
    ($_.url -match '/feed|rss|\.atom') -and ($Lane -eq 'all' -or (($Lane -eq 'regulation') -eq $agencyBlock.Contains($_.url)))
} | Sort-Object url -Unique)
$mediaDomains=@{}
foreach ($source in $sourceRows) {
    $sourceBucket=if($agencyBlock.Contains($source.url)){'ai_tier1_t1_t5'}else{'priority_rss_media'}
    Add-Check ('source_'+(Get-DiscoveryId $source.url).Substring(0,16)) $sourceBucket $source.name @('source') @($source.url)
    if($mediaBlock.Contains($source.url)){
        $domain=([uri]$source.url).Host -replace '^(?:feeds?|www)\.',''
        if(-not $mediaDomains.ContainsKey($domain)){
            $mediaDomains[$domain]=$true
            Add-Check ('media_site_'+(Get-DiscoveryId $domain).Substring(0,16)) 'priority_rss_media' $domain @('search')
        }
    }
}
$brands=@('Samsung','LG','Sony','TCL','Hisense','Panasonic','Philips TP Vision','Sharp','Xiaomi','Amazon Fire TV','Google TV Android TV','Roku','Apple TV')
# Supplemental paths share the same generic plan/validator as every other path.
foreach ($domain in @('etnews.com','zdnet.co.kr','ddaily.co.kr')) {
    $id=@{'etnews.com'='ko_media_etnews';'zdnet.co.kr'='ko_media_zdnet';'ddaily.co.kr'='ko_media_ddaily'}[$domain]
    Add-Check $id 'lang_ko' "$domain Korean product/service news" @('search','source') @('https://'+$domain)
}
Add-Check 'ko_tv_commerce' 'lang_ko' 'Korean TV advertising/commerce' @('search')
Add-Check 'en_tv_commerce' 'priority_rss_media' 'English TV/CTV advertising/commerce' @('search')
Add-Check 'official_samsung_ads' 'priority_official' 'Samsung Ads' @('search','source') @('https://www.samsungads.com/')
Add-Check 'official_amazon_ads' 'priority_official' 'Amazon Ads' @('search','source') @('https://advertising.amazon.com/')
foreach ($brand in $brands) {
    foreach ($topic in @('hardware','platform_ux_developer','security_privacy')) {
        Add-Check ('brand_'+($brand -replace ' ','_').ToLowerInvariant()+'_'+$topic) 'priority_official' "$brand / $topic" @('search')
    }
    $brandUrls=@{
        Samsung=@('https://news.samsung.com/global/','https://developer.samsung.com/tizen')
        LG=@('https://www.lg.com/global/newsroom/news/','https://webostv.developer.lge.com/')
        Sony=@('https://www.sony.com/en/SonyInfo/News/Press/')
        TCL=@('https://www.tcl.com/global/en/news')
        Hisense=@('https://www.hisense.com/global/newsroom.html')
        Panasonic=@('https://news.panasonic.com/global/')
        'Philips TP Vision'=@('https://www.tpvision.com/news-releases/')
        Sharp=@('https://global.sharp/corporate/news/')
        Xiaomi=@('https://www.mi.com/global/discover/newsroom/')
        'Amazon Fire TV'=@('https://developer.amazon.com/apps-and-games/blogs')
        'Google TV Android TV'=@('https://blog.google/products/google-tv/','https://android-developers.googleblog.com/')
        Roku=@('https://blog.roku.com/','https://blog.roku.com/developer/')
        'Apple TV'=@('https://www.apple.com/newsroom/','https://developer.apple.com/news/')
    }
    Add-Check ('brand_'+($brand -replace ' ','_').ToLowerInvariant()+'_official') 'priority_official' "$brand official newsroom/developer/support" @('source') $brandUrls[$brand]
}
foreach ($topic in @('hardware','platform_ux_apps','new_entrant_oem_os','advertising_commerce','gaming_media_smart_home','panel_soc_standards','privacy_tracking','microphone_network','vulnerability_remediation')) {
    Add-Check ('topic_'+$topic) 'emerging_entrants' "Brand-neutral $topic" @('search')
}
foreach ($provider in @('Google Gemini','Amazon Alexa','Apple Siri','Microsoft Copilot Xbox','OpenAI','Meta AI','Anthropic','Perplexity','xAI','Baidu','Alibaba Qwen','ByteDance Doubao','Tencent','Naver','Kakao')) {
    Add-Check ('consumer_'+($provider -replace ' ','_').ToLowerInvariant()) 'indirect_ai_services' "$provider consumer capabilities / home / media" @('search')
}
foreach ($topic in @('memory_personalization','voice_vision_translation','image_video_creation','media_search_recommendation','agent_actions','on_device','accessibility_family','shopping_home')) {
    Add-Check ('consumer_topic_'+$topic) 'indirect_ai_services' "Provider-neutral $topic" @('search')
}
$languageGroups=@{lang_en_global=@('en');lang_ko=@('ko');lang_zh_cn=@('zh-CN');lang_ja=@('ja');lang_mon_in_hi_pt_es=@('en-IN','hi','pt-BR','es');lang_wed_de_fr_it_tr=@('de','fr','it','tr');lang_fri_zh_tw_id_vi_th_ar=@('zh-TW','id','vi','th','ar')}
foreach ($bucket in $languageGroups.Keys) { foreach ($lang in $languageGroups[$bucket]) { foreach ($topic in @('product_market','platform_service','security_privacy')) {
    Add-Check ('language_'+$lang+'_'+$topic) $bucket "$lang original-language $topic" @('search')
} } }
foreach ($jurisdiction in @('EU','US','KR','UK','CN')) { foreach ($theme in @('T1','T2','T3','T4','T5')) {
    Add-Check ('regulation_'+$jurisdiction+'_'+$theme) 'ai_tier1_t1_t5' "$jurisdiction $theme (CN: Chinese original queries)" @('search')
} }
foreach ($region in @('India','Brazil','Japan','Canada','Australia','Middle_East','Southeast_Asia','other_selling_markets')) {
    Add-Check ('regulation_tier2_'+$region) 'ai_tier2_weekly' "$region official legislation/enforcement/guidance" @('search')
}
$matrix=Get-Content -LiteralPath (Join-Path $RepoRoot 'docs/discovery_search_matrix.md') -Raw -Encoding UTF8
$t5=[regex]::Match($matrix,'(?s)## T5 .*?(?=\r?\n## |\z)').Value
foreach ($url in @([regex]::Matches($t5,'https://[^\s)]+') | ForEach-Object { $_.Value } | Sort-Object -Unique)) {
    Add-Check ('standards_'+(Get-DiscoveryId $url).Substring(0,16)) 'ai_tier1_t1_t5' 'TV/AI device standards and certification' @('source') @($url)
}
Add-Check 'event_calendar' 'event_calendar_monthly' 'Official event dates: CES AWE IFA CEDIA InfoComm Display Week NAB' @('source') @('https://www.ces.tech/','https://www.awe.com.cn/','https://www.ifa-berlin.com/','https://cediaexpo.com/','https://www.infocommshow.org/','https://www.displayweek.org/','https://www.nabshow.com/')
Add-Check 'event_activation' 'event_active_search' 'Compare saved event windows with current date' @('state')
foreach ($row in @([regex]::Match($history.previous_handoff,'(?m)^event_calendar=(.*)').Groups[1].Value -split ';')) {
    $parts=$row.Trim() -split '\|'; if ($parts.Count -ne 5) { continue }
    $eventStart=[datetime]::ParseExact($parts[1],'yyyy-MM-dd',[cultureinfo]::InvariantCulture)
    $eventEnd=[datetime]::ParseExact($parts[2],'yyyy-MM-dd',[cultureinfo]::InvariantCulture)
    if ($end.Date -ge $eventStart.AddDays(-7) -and $end.Date -le $eventEnd.AddDays(7)) {
        Add-Check ('event_'+(Get-DiscoveryId $parts[0]).Substring(0,16)) 'event_active_search' "$($parts[0]) exhibitors, local language, brand-neutral announcements" @('search','source') @($parts[3])
    }
}
# Derive instrument checks from the maintained catalog instead of copying a second law list.
$catalog=Get-Content -LiteralPath (Join-Path $RepoRoot 'docs/ai_regulatory_source_catalog.md') -Encoding UTF8
foreach ($line in $catalog) {
    if ($line -notmatch '^\| \*\*(P[012])') { continue }
    $tier=$Matches[1].ToLowerInvariant(); $columns=$line -split '\|'
    if ($columns.Count -lt 5) { throw 'Malformed regulatory catalog row.' }
    $title=$columns[1].Trim(); $official=$columns[2]; $monitor=$columns[3]
    foreach ($urlMatch in [regex]::Matches($monitor,'https://[^\s)]+')) {
        $bucket=if($tier -eq 'p2'){'ai_p2_signal_daily'}else{'ai_'+$tier+'_daily'}
        $id='catalog_'+$tier+'_'+(Get-DiscoveryId $urlMatch.Value).Substring(0,16)
        if (-not @($checks | Where-Object { $_.id -eq $id }).Count) { Add-Check $id $bucket $title @('source') @($urlMatch.Value) }
    }
    $bucket=if($tier -eq 'p2'){'ai_p2_full_monthly'}else{'ai_'+$tier+'_full_weekly'}
    $urls=@([regex]::Matches($official,'https://[^\s)]+') | ForEach-Object { $_.Value })
    Add-Check ('catalog_full_'+(Get-DiscoveryId $title).Substring(0,16)) $bucket $title @('source') $urls
}
# Apply by report cutoff, not wall clock: today's retries retain their original policy.
$carryUnverifiedCandidates=$end -lt (ConvertFrom-Kst '2026-12-10 00:00 KST')
# Published evidence still supplies scheduled followups and empty-report context.
$pending=@(); $followups=@(); $previousEmpty=0; $previousEvidence=''
if ($LogDir -and (Test-Path -LiteralPath $LogDir)) {
    foreach ($log in @(Get-ChildItem -LiteralPath $LogDir -Filter 'run_*.log' -File | Sort-Object Name -Descending)) {
        if (-not (Test-PublishedRunLog (Get-RunControlText -Path $log.FullName))) { continue }
        $candidatePath=Join-Path $LogDir ('evidence_'+$log.BaseName.Substring(4)+'.json')
        if (-not (Test-Path -LiteralPath $candidatePath)) { continue }
        $old=Get-Content -LiteralPath $candidatePath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ((ConvertFrom-Kst $old.run_end_kst) -ge $end) { continue }
        $previousEvidence=$candidatePath
        if ($carryUnverifiedCandidates -and $old.PSObject.Properties['discovery_candidates']) { $pending=@($old.discovery_candidates | Where-Object { $_.decision -eq 'unverified' }) }
        if ($old.PSObject.Properties['followups']) { $followups=@($old.followups | Where-Object { $_.status -eq 'pending' }) }
        if (@($old.items).Count -eq 0) { $previousEmpty=1 }
        break
    }
}
foreach ($row in @([regex]::Match($history.previous_handoff,'(?m)^emerging_watch=(.*)').Groups[1].Value -split ';')) {
    $parts=$row.Trim() -split '\|'; if ($parts.Count -ne 7) { continue }
    $age=($end.Date-[datetime]::ParseExact($parts[2],'yyyy-MM-dd',[cultureinfo]::InvariantCulture)).Days
    $lastMonday=$end.Date.AddDays(-((([int]$end.DayOfWeek-1)+7)%7))
    $weeklyMissed=$parts[4] -eq 'none' -or (ConvertFrom-Kst $parts[4]) -lt $lastMonday
    if ($parts[1] -eq 'permanent' -or $age -le 30 -or $weeklyMissed) {
        $trackingId='tracked_'+(Get-DiscoveryId $parts[0]).Substring(0,16)
        $officialUrl=$parts[5].Trim()
        $parsedUrl=$null
        if([uri]::TryCreate($officialUrl,[UriKind]::Absolute,[ref]$parsedUrl) -and
           $parsedUrl.Scheme -in @('https','http') -and $parsedUrl.Host){
            Add-Check $trackingId 'emerging_entrants' $parts[0] @('search','source') @($officialUrl)
        }else{
            # The handoff permits "none". Keep the scheduled review and look up the official source.
            Add-Check $trackingId 'emerging_entrants' $parts[0] @('search') @()
        }
        if ($Lane -ne 'regulation' -and $weeklyMissed -and $parts[4] -ne 'none') {
            $checks[$checks.Count-1].window=(Format-Kst (@($start,(ConvertFrom-Kst $parts[4])) | Sort-Object | Select-Object -First 1))+'~'+$RunEndKst
        }
    }
}
if($Lane -ne 'all'){
    if($Lane -eq 'regulation'){$pending=@()}
    $followups=@($followups|Where-Object {
        $regEvent=($_.PSObject.Properties['lane'] -and $_.lane -eq 'regulation')
        ($Lane -eq 'regulation') -eq $regEvent
    })
}
foreach($check in $checks) {
    if($check.modes -contains 'search') { $check.required_queries=@(Get-RequiredDiscoveryQueries $check) }
}
$outputDir=Split-Path -Parent ([IO.Path]::GetFullPath($OutputPath))
$rawDir=Join-Path $outputDir (([IO.Path]::GetFileNameWithoutExtension($OutputPath))+'_raw')
New-Item -ItemType Directory -Path $rawDir -Force | Out-Null
$feeds=@()
if (-not $Offline) { Add-Type -AssemblyName System.Net.Http; $client=[Net.Http.HttpClient]::new(); $client.Timeout=[TimeSpan]::FromSeconds($TimeoutSeconds); $client.DefaultRequestHeaders.UserAgent.ParseAdd('TVMonitor/1.0 RSS discovery'); }
try {
    # Start independent HTTP requests together; all responses/failures are recorded.
    $requests=@($feedSources | ForEach-Object { [pscustomobject]@{source=$_;task=$(if(-not $Offline){$client.GetAsync($_.url)}else{$null})} })
    foreach ($request in $requests) {
        $source=$request.source; $id=(Get-DiscoveryId $source.url).Substring(0,16)
        $feedStart=$start
        if($Lane -eq 'regulation'){
            $tierWindow=Get-DiscoveryBucketWindow 'ai_tier1_t1_t5' $planPreviousHandoff $start $end
            $feedStart=ConvertFrom-Kst ($tierWindow -split '~')[0]
        }
        if($targetWindows.ContainsKey("feed:$id")){
            $state=$targetWindows["feed:$id"]
            if($state.retry_from){
                $feedStart=@($feedStart,(ConvertFrom-Kst $state.retry_from)) | Sort-Object | Select-Object -First 1
            }elseif($state.completed -and $state.completed -lt $RunEndKst){
                $feedStart=@($end.AddHours(-72),(ConvertFrom-Kst $state.completed)) | Sort-Object | Select-Object -First 1
            }
        }
        $row=[ordered]@{id=$id;url=$source.url;name=$source.name;status='not_run';checked_at_utc=[DateTimeOffset]::UtcNow.ToString('o');raw_path='';sha256='';error='';entries=@();parsed_count=0;undated_count=0;retention_gap=$false}
        $row.window_start_kst=Format-Kst $feedStart
        if (-not $Offline) {
            $response=$null
            try {
                $response=$request.task.GetAwaiter().GetResult()
                if (-not $response.IsSuccessStatusCode) { throw ('HTTP_'+[int]$response.StatusCode) }
                $body=$response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
                $rawPath=Join-Path $rawDir ($id+'.xml')
                [IO.File]::WriteAllText($rawPath,$body,[Text.UTF8Encoding]::new($false))
                $row.raw_path=$rawPath; $row.sha256=(Get-FileHash -LiteralPath $rawPath -Algorithm SHA256).Hash
                $parsed=Read-DiscoveryFeed $body $source.url $feedStart $end
                foreach ($key in @('entries','parsed_count','undated_count','retention_gap')) { $row[$key]=$parsed[$key] }
                $row.status=if($parsed.stale){'stale'}elseif($parsed.undated_count){'partial'}elseif(@($parsed.entries).Count){'success'}else{'no_update'}
            } catch { $row.status='failed'; $row.error=$_.Exception.Message }
            finally { if ($null -ne $response) { $response.Dispose() } }
        }
        $feeds+=$row
    }
} finally { if (-not $Offline) { $client.Dispose() } }
$sourceUrls=@($checks | Where-Object { $_.modes -contains 'source' } | ForEach-Object { $_.source_urls } | Where-Object { $_ } | Sort-Object -Unique)
$pdfCache=if($LogDir){Join-Path $LogDir 'pdf_text_cache'}else{''}
$sourceSnapshots=@(Get-OfficialSourceSnapshots -Urls $sourceUrls -Directory (Join-Path $rawDir 'sources') -TimeoutSeconds $TimeoutSeconds -Offline:$Offline -PdfCache $pdfCache)
$discoveryInput=[ordered]@{schema_version=2;run_end_kst=$RunEndKst;window_start_kst=(Format-Kst $start);bootstrap=$bootstrap;published_commit=$history.published_commit;checks=@($checks.ToArray());feeds=$feeds;source_snapshots=$sourceSnapshots;pending_candidates=$pending;followups=$followups;previous_evidence=$previousEvidence;previous_empty=$previousEmpty;offline=[bool]$Offline}
if($Lane -ne 'all'){$discoveryInput.lane=$Lane}
$discoveryInput | ConvertTo-Json -Depth 30 | Set-Content -LiteralPath $OutputPath -Encoding UTF8
$entryCount=0
foreach ($feed in $feeds) { $entryCount+=@($feed['entries']).Count }
Write-Host "Discovery input: $($checks.Count) due checks; $($feeds.Count) feed attempts; $entryCount entries; $($pending.Count) pending candidates."
