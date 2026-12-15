# Offline tests for omissions, bad exclusions, retry gaps, and publication gates.
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'discovery_common.ps1')
. (Join-Path $PSScriptRoot 'report_audit_common.ps1')
$testRoot=Join-Path ([IO.Path]::GetTempPath()) ('vdai-discovery-test-'+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $testRoot | Out-Null
$script:passed=0
function Check { param([bool]$Test,[string]$Name) if(-not $Test){throw "FAIL: $Name"}; $script:passed++; Write-Host "PASS: $Name" }
function Json { param($Value,[string]$Path) $Value | ConvertTo-Json -Depth 40 | Set-Content -LiteralPath $Path -Encoding UTF8 }
try {
    $start=ConvertFrom-Kst '2026-11-10 07:00 KST'; $end=ConvertFrom-Kst '2026-11-13 07:00 KST'
    $xml='<rss><channel><item><title>old</title><link>https://example.test/old</link><pubDate>2026-10-01T00:00:00Z</pubDate></item>'
    for($i=0;$i -lt 60;$i++) { $xml+="<item><title>entry $i</title><link>https://example.test/$i</link><pubDate>2026-11-12T23:00:00+09:00</pubDate></item>" }
    $xml+='<item><title>&#30005;&#35270;</title><link>https://example.test/chinese</link><description>platform commerce</description><pubDate>2026-11-12T21:00:00+09:00</pubDate></item><item><title>undated</title><link>https://example.test/unknown</link></item></channel></rss>'
    $feed=Read-DiscoveryFeed $xml 'https://example.test/feed' $start $end
    Check ($feed.parsed_count -eq 63 -and $feed.entries.Count -eq 62) 'all entries parsed before dates, no First N cutoff'
    Check (@($feed.entries | Where-Object url -eq 'https://example.test/chinese').Count -eq 1) 'non-English entry survives discovery'
    Check ($feed.undated_count -eq 1) 'undated entry retained for review'
    $atom='<feed xmlns="http://www.w3.org/2005/Atom"><entry><title>update</title><link rel="alternate" href="/new"/><published>2026-01-01T00:00:00Z</published><updated>2026-11-12T23:00:00+09:00</updated><category term="TV"/><summary>new price</summary></entry></feed>'
    $atomResult=Read-DiscoveryFeed $atom 'https://example.test/feed' $start $end
    Check ($atomResult.entries.Count -eq 1 -and $atomResult.entries[0].url -eq 'https://example.test/new') 'Atom update date and relative link retained'
    Check ($atomResult.entries[0].categories[0] -eq 'TV') 'category retained'
    $bad=''; try { Read-DiscoveryFeed '<html>blocked</html>' 'https://example.test' $start $end | Out-Null } catch { $bad=$_.Exception.Message }
    Check ($bad -match 'Not an RSS') 'HTTP 200 HTML is not a successful feed'
    $bad=''; try { Read-DiscoveryFeed '<!DOCTYPE rss [<!ENTITY x SYSTEM "file:///secret">]><rss>&x;</rss>' 'https://example.test' $start $end | Out-Null } catch { $bad=$_.Exception.Message }
    Check ([bool]$bad) 'external XML entities blocked'
    $prior='bucket.lang_mon_in_hi_pt_es=PASS;attempt_window=none;last_completed_end_kst=2026-10-26 07:00 KST'
    Check ((Get-DiscoveryBucketWindow 'lang_mon_in_hi_pt_es' $prior $start $end).StartsWith('2026-10-26')) 'missed weekly sweep preserves old start rather than latest seven days'
    $prior='bucket.lang_mon_in_hi_pt_es=PASS;attempt_window=none;last_completed_end_kst=2026-11-09 07:00 KST'
    Check ($null -eq (Get-DiscoveryBucketWindow 'lang_mon_in_hi_pt_es' $prior $start $end)) 'completed weekly sweep not repeated as mandatory'
    $success="[2026-11-12 07:00:00 +09:00] Finished with exit code 0.`nCoverage handoff validation passed.`nReport format validation passed.`n[2026-11-12 07:05:00 +09:00] Publish completed."
    Check (-not(Test-PublishedRunLog ("discovery_contract=1`n"+$success))) 'new runs cannot claim success without discovery validation'
    Check (Test-PublishedRunLog ("discovery_contract=1`nDiscovery evidence validation passed: fixture`n"+$success)) 'validated publication marker recognized'

    $inputPath=Join-Path $testRoot 'input.json'; $evidencePath=Join-Path $testRoot 'evidence.json'; $historyPath=Join-Path $testRoot 'history.json'
    $rawPath=Join-Path $testRoot 'feed.xml'; $xml | Set-Content -LiteralPath $rawPath -Encoding UTF8
    $history=@{published_commit='fixture';run_end_kst='2026-11-13 07:00 KST';previous_handoff='';items=@();entity_candidates=@()}
    Json $history $historyPath
    $window='2026-11-10 07:00 KST~2026-11-13 07:00 KST'
    $entry=@{id='collected';url='https://example.test/news';title='new TV commerce';summary='new capability'}
    $discovery=@{schema_version=1;run_end_kst='2026-11-13 07:00 KST';window_start_kst='2026-11-10 07:00 KST';published_commit='fixture';offline=$false;previous_empty=0;checks=@(@{id='brand_example';bucket='priority_official';modes=@('search','source');window=$window});feeds=@(@{id='feed';url='https://example.test/feed';status='success';retention_gap=$false;raw_path=$rawPath;sha256=(Get-FileHash $rawPath).Hash;entries=@($entry)});pending_candidates=@();followups=@()}
    $coverage=@('search','source') | ForEach-Object { @{plan_id='brand_example';bucket='priority_official';mode=$_;status='success';checked_at_kst='2026-11-13 07:01 KST';search_window=$window;query_or_url='example TV query';result_urls=@('https://example.test/news');result='new confirmed functionality'} }
    $candidate=@{url='https://example.test/news';decision='include';tv_path='direct TV capability';reason='new feature';verification='official';verification_urls=@('https://example.test/news');reason_code='new';basis_urls=@('https://example.test/news');compared_facts=''}
    $evidence=@{run_end_kst='2026-11-13 07:00 KST';coverage=@($coverage);discovery_candidates=@($candidate);feed_triage=@(@{entry_ids=@('collected');decision='candidate';reason='direct TV news';candidate_urls=@('https://example.test/news');duplicate_of=''});followups=@();items=@(@{title='new feature';sources=@(@{url='https://example.test/news'})})}
    function Validate {
        param([string]$TracePath='')
        Json $discovery $inputPath
        $evidence.discovery_input_sha256=(Get-FileHash $inputPath).Hash
        Json $evidence $evidencePath
        & (Join-Path $PSScriptRoot 'validate_discovery_evidence.ps1') -InputPath $inputPath -EvidencePath $evidencePath -HistoryPath $historyPath -TracePath $TracePath
    }
    function Reject { param([string]$Pattern,[string]$Name) $errorText=''; try{Validate}catch{$errorText=$_.Exception.Message}; Check ($errorText -match $Pattern) "$Name [$errorText]" }
    Validate; Check $true 'valid full candidate pipeline passes'
    $tracePath=Join-Path $testRoot 'events.jsonl'
    $livePath=Join-Path $testRoot 'live.jsonl'
    $writer=[IO.StreamWriter]::new($livePath,$false,[Text.UTF8Encoding]::new($false))
    $writer.AutoFlush=$true
    try {
        $writer.WriteLine('{"type":"item.completed","item":{"type":"web_search","query":"first live query"}}')
        Check (@(Get-ExecutedSearchQueries $livePath).Count -eq 1) 'trace is readable while runner still owns write handle'
        $writer.WriteLine('{"type":"item.completed","item":{"type":"web_search","query":"second live query"}}')
        Check (@(Get-ExecutedSearchQueries $livePath).Count -eq 2) 'live trace snapshot includes newly completed searches'
    } finally { $writer.Dispose() }
    '{"type":"item.completed","item":{"type":"agent_message","text":"I searched example TV query"}}' | Set-Content -LiteralPath $tracePath -Encoding UTF8
    $failure=''; try { Validate $tracePath } catch { $failure=$_.Exception.Message }
    Check ($failure -match 'No completed external') 'claims in final text do not count as external research'
    '{"type":"item.completed","item":{"id":"item_1","type":"web_search","query":"different query"}}' | Set-Content -LiteralPath $tracePath -Encoding UTF8
    $failure=''; try { Validate $tracePath } catch { $failure=$_.Exception.Message }
    Check ($failure -match 'query absent') 'unrelated web search cannot support claimed query'
    '{"type":"item.completed","item":{"id":"item_1","type":"web_search","query":"example TV query"}}' | Set-Content -LiteralPath $tracePath -Encoding UTF8
    Validate $tracePath; Check $true 'actual matching web-search event accepted'
    $discovery.checks[0].required_queries=@('real original-language query with dates')
    Reject 'Required concrete query' 'executing internal plan labels cannot replace concrete discovery queries'
    $discovery.checks[0].Remove('required_queries')
    '{"type":"item.completed","item":{"id":"item_2","type":"web_search","query":"truncated summary ...","action":{"type":"search","queries":["example TV query","second query"]}}}' | Set-Content -LiteralPath $tracePath -Encoding UTF8
    Validate $tracePath; Check $true 'full batched input queries accepted despite truncated display query'
    '{"type":"item.completed","item":{"id":"item_3","type":"mcp_tool_call","tool":"web_search","arguments":{"search_query":[{"q":"different query"}]},"result":{"text":"example TV query"}}}' | Set-Content -LiteralPath $tracePath -Encoding UTF8
    $failure=''; try { Validate $tracePath } catch { $failure=$_.Exception.Message }
    Check ($failure -match 'query absent') 'query quoted inside search results cannot authorize publication'
    '{"type":"item.completed","item":{"id":"item_4","type":"mcp_tool_call","tool":"web_search","arguments":{"search_query":[{"q":"example TV query"}]},"result":{"isError":true}}}' | Set-Content -LiteralPath $tracePath -Encoding UTF8
    $failure=''; try { Validate $tracePath } catch { $failure=$_.Exception.Message }
    Check ($failure -match 'No completed external') 'failed MCP response is not successful research'
    # v2 binds every source review to independently collected source text.
    $sourceText=Join-Path $testRoot 'source.txt'
    'Official release on November 12 2026. The television platform adds voice search.' | Set-Content -LiteralPath $sourceText -Encoding UTF8
    $discovery.schema_version=2
    $discovery.checks[0].source_urls=@('https://example.test/news')
    $discovery.source_snapshots=@(@{url='https://example.test/news';status='success';raw_path=$rawPath;sha256=(Get-FileHash $rawPath).Hash;text_path=$sourceText;text_sha256=(Get-FileHash $sourceText).Hash})
    Reject 'exactly one content review' 'URL-only source records cannot claim content review'
    $evidence.coverage[1].source_reviews=@(@{url='https://example.test/news';excerpt='The television platform adds voice search.';assessment='Release dated November 12 adds TV voice search.'})
    Validate; Check $true 'source review matches immutable fetched body'
    $originalReviews=$evidence.coverage[1].source_reviews
    $evidence.coverage[1].source_reviews=@('one','two','three') | ForEach-Object { @{url="https://example.test/$_";assessment='Same blanket no-update claim';excerpt='The television platform adds voice search.'} }
    Reject 'Repeated source assessment' 'copied body excerpts cannot legitimize blanket source assessments'
    $evidence.coverage[1].source_reviews=$originalReviews
    $originalUrls=$evidence.coverage[0].result_urls
    $evidence.coverage[0].result_urls=@('https://www.google.com/search')
    Reject 'Search-engine homepage' 'generic search homepage cannot replace inspected sources'
    $evidence.coverage[0].result_urls=$originalUrls
    $originalCandidates=$evidence.discovery_candidates
    $evidence.discovery_candidates=@('one','two','three') | ForEach-Object { @{url="https://example.test/$_";decision='exclude';reason_code='out_of_scope';reason='No qualifying change confirmed'} }
    Reject 'Repeated candidate exclusion' 'mass candidate exclusion is rejected despite separate ledger rows'
    $evidence.discovery_candidates=$originalCandidates
    $candidate.reason_code='pending_verification'; $candidate.decision='exclude'
    Reject 'Pending verification' 'unverified pending article cannot be silently excluded'
    $candidate.reason_code='new'; $candidate.decision='include'
    $evidence.coverage[1].source_reviews[0].excerpt='Invented update text absent from the real source.'
    Reject 'excerpt absent' 'invented original source excerpt rejected'
    $evidence.coverage[1].source_reviews[0].excerpt='The television platform adds voice search.'
    $discovery.source_snapshots[0].status='failed'
    $evidence.coverage[1].source_reviews[0].fallback_query='site:example.test real fallback'
    Reject 'must be marked fallback_success' 'fallback cannot masquerade as recovered original source'
    $evidence.coverage[1].status='fallback_success'
    '{"type":"item.completed","item":{"type":"web_search","query":"example TV query"}}' | Set-Content -LiteralPath $tracePath -Encoding UTF8
    $failure=''; try { Validate $tracePath } catch { $failure=$_.Exception.Message }
    Check ($failure -match 'fallback absent') 'failed source fallback requires actual external search'
    '{"type":"item.completed","item":{"type":"web_search","query":"site:example.test real fallback"}}' | Add-Content -LiteralPath $tracePath -Encoding UTF8
    Validate $tracePath; Check $true 'actual source fallback trace accepted'
    $discovery.schema_version=1; $discovery.Remove('source_snapshots'); $discovery.checks[0].Remove('source_urls'); $evidence.coverage[1].Remove('source_reviews'); $evidence.coverage[1].status='success'
    Check (Test-QuotaFailure '{"type":"error","message":"usage limit reached"}') 'structured quota error still stops retries'
    Check (-not(Test-QuotaFailure '{"type":"item.completed","item":{"type":"agent_message","text":"usage limit reached previously"}}')) 'quoted old quota error is not current failure'
    $saved=$evidence.coverage; $evidence.coverage=@()
    Reject 'Missing planned' 'blanket completion cannot replace individual checks'
    $evidence.coverage=@($saved | Where-Object mode -eq search)
    Reject 'Missing successful source' 'search-only cannot replace official source check'
    $evidence.coverage=$saved
    $evidence.coverage[0].search_window='2026-11-12 07:00 KST~2026-11-13 07:00 KST'
    Reject 'Shortened discovery' '72-hour overlap cannot silently shrink'
    $evidence.coverage[0].search_window=$window
    $savedTriage=$evidence.feed_triage; $evidence.feed_triage=@()
    Reject 'Unreviewed collected' 'collected news cannot disappear before screening'
    $evidence.feed_triage=$savedTriage+$savedTriage
    Reject 'triaged twice' 'duplicate triage rejected'
    $evidence.feed_triage=$savedTriage
    $extra=@{id='second';url='https://example.test/second';title='unrelated article';summary='unrelated subject'}
    $discovery.feeds[0].entries+=@($extra)
    $evidence.feed_triage=@(@{entry_ids=@('collected','second');decision='out_of_scope';reason='generic exclusion';candidate_urls=@();duplicate_of=''})
    Reject 'entry_reviews' 'blanket exclusion cannot hide unreviewed RSS entries'
    $discovery.feeds[0].entries=@($entry); $evidence.feed_triage=$savedTriage
    $evidence.discovery_candidates=@()
    Reject 'disappeared' 'plausible TV candidate cannot disappear after discovery'
    $evidence.feed_triage=@(@{entry_ids=@('collected');decision='out_of_scope';reason='generic technology article';candidate_urls=@();duplicate_of=''})
    Reject 'Direct screen signal' 'obvious TV news cannot be silently discarded outside candidate ledger'
    $evidence.feed_triage=$savedTriage
    $evidence.discovery_candidates=@($candidate)
    $candidate.verification='unverified'
    Reject 'Unverified candidate cannot' 'unverified article cannot enter report'
    $candidate.verification='corroborated'
    Reject 'independent source domains' 'two-source verification cannot use one domain'
    $candidate.verification='official'; $candidate.reason_code='no_material_change'; $candidate.decision='exclude'
    Reject 'earlier announcement evidence' 'same product name is insufficient duplicate evidence'
    $candidate.reason_code='new'; $candidate.decision='include'
    $discovery.pending_candidates=@(@{url='https://example.test/pending'})
    Reject 'silently lost' 'unresolved candidate survives beyond RSS overlap'
    $discovery.pending_candidates=@()
    $discovery.feeds[0].status='failed'
    Reject 'needs current fallback' 'failed source cannot masquerade as no news'
    $evidence.coverage+=@{feed_id='feed';status='fallback_success';search_window=$window;query_or_url='site:example.test';result_urls=@('https://example.test/news');result='fallback checked';mode='source'}
    Validate; Check $true 'documented fallback passes'
    $discovery.feeds[0].status='success'; $evidence.coverage=$saved
    $discovery.feeds[0].retention_gap=$true
    Reject 'retention gap needs' 'successful but short feed history requires fallback'
    $discovery.feeds[0].retention_gap=$false
    $discovery.followups=@(@{id='release';url='https://example.test/release'})
    Reject 'Scheduled event silently lost' 'future release cannot disappear'
    $discovery.followups=@()
    $evidence.items=@(); $candidate.decision='exclude'; $candidate.reason_code='out_of_scope'
    Reject 'independent recheck' 'empty report requires another discovery pass'
    foreach($id in @('audit_hardware','audit_platform_services','audit_regulation')) {
        $evidence.coverage+=@{plan_id=$id;mode='search';status='no_update';query_or_url='independent query';result_urls=@('https://example.test/independent');result='independent source reviewed';search_window=$window}
    }
    Validate; Check $true 'empty report with independent review passes'
    $discovery.previous_empty=1
    Reject 'audit window too short' 'consecutive empty reports expand lookback'
    $discovery.previous_empty=0; $discovery.offline=$true
    Reject 'Offline discovery' 'dry runs cannot authorize publication'
    $discovery.offline=$false
    'tampered' | Set-Content -LiteralPath $rawPath -Encoding UTF8
    Reject 'snapshot modified' 'raw response modification rejected'

    # Generate the actual plan without network from the repository's maintained source lists.
    $planPath=Join-Path $testRoot 'plan.json'
    & (Join-Path $PSScriptRoot 'build_discovery_inputs.ps1') -RepoRoot (Split-Path $PSScriptRoot -Parent) -HistoryPath $historyPath -WindowStartKst '2026-11-12 07:00 KST' -RunEndKst '2026-11-13 07:00 KST' -OutputPath $planPath -Offline
    $plan=Get-Content -LiteralPath $planPath -Raw -Encoding UTF8 | ConvertFrom-Json
    Check (@($plan.checks | Where-Object id -like 'brand_*').Count -eq 52) '13 brands have hardware/platform/security and official paths'
    Check (@($plan.checks | Where-Object id -like 'catalog_*').Count -gt 30) 'regulatory catalog expands into individual source checks'
    Check (@($plan.checks | Where-Object id -like 'language_*').Count -ge 12) 'daily and missed local-language groups planned'
    Check (@($plan.feeds).Count -ge 30) 'maintained source list expands to feed attempts'
    Check (@($plan.checks.id | Sort-Object -Unique).Count -eq @($plan.checks).Count) 'plan IDs unique'
    Check (@($plan.checks | Where-Object { $_.modes -contains 'search' -and (-not $_.required_queries.Count) }).Count -eq 0) 'every search check has executable minimum queries'
    $cn=@($plan.checks | Where-Object id -eq 'regulation_CN_T1')[0]
    Check ($cn.required_queries[0] -match '生成式人工智能' -and $cn.required_queries[0] -match 'after:2026-10-29 before:2026-11-14') 'Chinese regulation uses original-language terms and full catch-up dates'
    $ko=@($plan.checks | Where-Object id -eq 'language_ko_security_privacy')[0]
    Check ($ko.required_queries.Count -eq 3) 'privacy microphone and vulnerability discovery remain separate queries'
    Check ($plan.bootstrap -and $plan.window_start_kst -eq '2026-10-30 07:00 KST') 'first strengthened run catches up fourteen days'
    $history.previous_discovery_validated=$true
    Json $history $historyPath
    & (Join-Path $PSScriptRoot 'build_discovery_inputs.ps1') -RepoRoot (Split-Path $PSScriptRoot -Parent) -HistoryPath $historyPath -WindowStartKst '2026-11-12 07:00 KST' -RunEndKst '2026-11-13 07:00 KST' -OutputPath $planPath -Offline
    $plan=Get-Content -LiteralPath $planPath -Raw -Encoding UTF8 | ConvertFrom-Json
    Check (-not $plan.bootstrap -and $plan.window_start_kst -eq '2026-11-10 07:00 KST') 'validated pipeline returns to seventy-two-hour overlap'
    # Exercise actual input generation across the rollout boundary with published evidence.
    $priorDir=Join-Path $testRoot 'published'
    New-Item -ItemType Directory -Path $priorDir | Out-Null
    $success | Set-Content -LiteralPath (Join-Path $priorDir 'run_2026-11-12_07-00-00.log') -Encoding UTF8
    $priorPath=Join-Path $priorDir 'evidence_2026-11-12_07-00-00.json'
    Json @{run_end_kst='2026-11-12 07:00 KST';items=@();discovery_candidates=@(@{url='https://example.test/old-unverified';decision='unverified'});followups=@(@{id='scheduled-launch';status='pending';due_kst='2026-12-10 07:00 KST'})} $priorPath
    $priorHash=(Get-FileHash -LiteralPath $priorPath).Hash
    foreach($cutoff in @('2026-12-09 07:00 KST','2026-12-10 00:00 KST','2026-12-10 07:00 KST')) {
        & (Join-Path $PSScriptRoot 'build_discovery_inputs.ps1') -RepoRoot (Split-Path $PSScriptRoot -Parent) -HistoryPath $historyPath -WindowStartKst '2026-12-05 07:00 KST' -RunEndKst $cutoff -OutputPath $planPath -LogDir $priorDir -Offline
        $plan=Get-Content -LiteralPath $planPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $expected=if($cutoff.StartsWith('2026-12-09')){1}else{0}
        Check (@($plan.pending_candidates).Count -eq $expected) "candidate carryover rollout: $cutoff"
        Check (@($plan.followups).Count -eq 1 -and $plan.followups[0].id -eq 'scheduled-launch') "scheduled event retained: $cutoff"
        Check ($plan.window_start_kst -eq '2026-12-05 07:00 KST') "missed-day discovery retained: $cutoff"
    }
    Check ((Get-FileHash -LiteralPath $priorPath).Hash -eq $priorHash) 'historical evidence remains unchanged'
    # An unknown watch URL is a lookup task, never a literal HTTP request.
    $history.previous_handoff='emerging_watch=BBC iPlayer|watch|2026-12-03|2026-12-03|2026-12-05 07:00 KST|none|en;Malformed|permanent|2026-08-01|2026-12-02|none|/news|en;Known|permanent|2026-08-01|2026-12-02|none|https://example.test/news|en'
    Json $history $historyPath
    & (Join-Path $PSScriptRoot 'build_discovery_inputs.ps1') -RepoRoot (Split-Path $PSScriptRoot -Parent) -HistoryPath $historyPath -WindowStartKst '2026-12-15 07:00 KST' -RunEndKst '2026-12-16 07:00 KST' -OutputPath $planPath -Offline -Lane tv
    $plan=Get-Content -LiteralPath $planPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $tracked=@($plan.checks | Where-Object id -Like 'tracked_*')
    Check ($tracked.Count -eq 3) 'watch and permanent entries remain scheduled with or without URLs'
    foreach($name in @('BBC iPlayer','Malformed')){
        $record=$tracked | Where-Object subject -EQ $name
        Check ($record.modes.Count -eq 1 -and $record.modes[0] -eq 'search' -and $record.source_urls.Count -eq 0) "$name is never requested as an invalid URI"
        Check ($record.required_queries.Count -eq 2 -and $record.required_queries[0].Contains("$name TV platform") -and $record.required_queries[1].Contains("$name official website")) "$name receives both the regular and official-source search"
    }
    $known=$tracked | Where-Object subject -EQ 'Known'
    Check ($known.modes -contains 'source' -and $known.modes -contains 'search' -and $known.source_urls[0] -eq 'https://example.test/news' -and $known.required_queries.Count -eq 1) 'known official website keeps both checks without a redundant lookup'
    Check (@($plan.source_snapshots | Where-Object { $_.url -in @('none','/news') }).Count -eq 0) 'snapshot queue excludes placeholders and relative URLs'
    Check (@($tracked | Where-Object subject -EQ 'BBC iPlayer')[0].window -eq '2026-12-05 07:00 KST~2026-12-16 07:00 KST') 'missing website still preserves the original catch-up window'
    Write-Host "All $script:passed discovery checks passed."
} finally {
    $resolved=[IO.Path]::GetFullPath($testRoot)
    $prefix=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\','/')+[IO.Path]::DirectorySeparatorChar
    if($resolved.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase) -and (Split-Path $resolved -Leaf) -like 'vdai-discovery-test-*') { Remove-Item -LiteralPath $resolved -Recurse -Force }
}
