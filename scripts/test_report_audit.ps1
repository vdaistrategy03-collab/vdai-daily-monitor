# Offline regression tests. No Codex invocation, web request, or remote publication.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'report_audit_common.ps1')
$testRoot = Join-Path ([IO.Path]::GetTempPath()) ('vdai-audit-test-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $testRoot | Out-Null
$script:passed = 0
function Check { param([bool]$Condition,[string]$Name) if (-not $Condition) { throw "FAIL: $Name" }; $script:passed++; Write-Host "PASS: $Name" }
function Write-Json { param($Value,[string]$Path) $Value | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $Path -Encoding UTF8 }
try {
    Check (Test-QuotaFailure "ERROR: You've hit your usage limit. Try again later.") 'quota exhaustion recognized'
    Check (-not (Test-QuotaFailure 'ERROR: HTTP 429 too many requests')) 'transient rate limit is not account quota exhaustion'
    Check (-not (Test-PublishedRunLog 'Finished with exit code 0 Coverage handoff validation passed Report format validation passed Publish completed.')) 'unstructured prose cannot assert publication'
    $successLog = "[2026-10-12 08:10:50 +09:00] Finished with exit code 0.`nCoverage handoff validation passed.`nReport format validation passed.`n[2026-10-12 08:11:04 +09:00] Publish completed."
    Check (Test-PublishedRunLog $successLog) 'wrapper publication markers recognized'
    Check (-not (Test-PublishedRunLog ("evidence_contract=1`n"+$successLog))) 'new runs require evidence validation for success recognition'
    Check (Test-PublishedRunLog ("evidence_contract=1`nReport evidence validation passed.`n"+$successLog)) 'new evidence-validated publication recognized'
    Check ((ConvertTo-CanonicalSourceUrl 'https://example.test/news/?utm_source=x&version=2#part') -eq 'https://example.test/news?version=2') 'canonical URL drops tracking but preserves material query'

    # Exercise the production controller with a quota-producing process stub.
    . (Join-Path $PSScriptRoot 'monitor_execution.ps1')
    $script:invocations=0
    $exitCode=Invoke-MonitorWorkLoop -GetProgress { [pscustomobject]@{pending_count=1} } -RunPass { $script:invocations++; return 75 } -Validate { throw 'must not validate' } -Log {param($message)}
    Check ($exitCode -eq 75 -and $script:invocations -eq 1) 'quota stops repeated attempts immediately'
    $runEnd='2026-10-12 08:04 KST'
    $window='2026-10-08 07:00 KST~2026-10-12 08:04 KST'
    $reportPath=Join-Path $testRoot 'report.md'
    $historyPath=Join-Path $testRoot 'history.json'
    $evidencePath=Join-Path $testRoot 'evidence.json'
    $handoffPath=Join-Path $testRoot 'handoff.txt'
    $report=@'
# 일간 TV 모니터링 리포트
## 신규 발표 확인 사항
1. **Example: 테스트 플랫폼 업데이트**
   - 내용
     - 테스트 모델 지원 추가
   - 관련성: 상 (테스트)
   - 중요도: 중 (테스트)
   - 인사이트
     - 의미: 한정된 테스트 모델의 기능 추가로 사용성 비교 필요
     - 참고할 점: 출시 국가와 지원 버전의 추가 확인 필요
     - 제안: 동일 조건의 모델별 비교를 통해 적용 범위 점검 필요
   - 출처
     - [테스트 공식 문서](https://example.test/news)
'@
    $report | Set-Content -LiteralPath $reportPath -Encoding UTF8
    $handoff=@"
COVERAGE_HANDOFF_V1
run_end_kst=$runEnd
bucket.priority_official=PASS;attempt_window=$window;last_completed_end_kst=$runEnd
failed_sources=https://example.test/feed|HTTP_403|2026-09-01 07:00 KST
emerging_watch=Example|watch|2026-10-12|2026-10-12|$runEnd|https://example.test/news|en;Prior|permanent|2026-08-01|2026-09-01|$runEnd|https://example.test/prior|en
END_COVERAGE_HANDOFF
"@
    $handoff | Set-Content -LiteralPath $handoffPath -Encoding UTF8
    $history=@{schema_version=1;published_commit=('a'*40);run_end_kst=$runEnd;items=@();entity_candidates=@(@{candidate='Prior';reports=@('new_features/2026-09-01.md');titles=@('Prior: 이전 발표')});previous_handoff=$handoff}
    $insights=@('의미','참고할 점','제안') | ForEach-Object { @{label=$_;source_urls=@('https://example.test/news');basis='테스트 원문의 모델 지원 범위에서 조건부 비교 과제를 도출';limitation='모델 외 범위는 확인되지 않음';short_reason='테스트 원문이 한정된 모델 지원만 제공하여 확장 해석 보류'} }
    $evidence=@{
        schema_version=1;published_commit=('a'*40);run_end_kst=$runEnd
        items=@(@{section='신규 발표 확인 사항';title='Example: 테스트 플랫폼 업데이트';novelty='new';prior_refs=@();delta='테스트 모델 최초 지원';grade_change_reason='';sources=@(@{url='https://example.test/news';locator='지원 모델 표';facts=@('테스트 모델 지원 추가')});insights=@($insights)})
        entity_review=@(@{candidate='Example';entity='Example';decision='watch';reason='첫 제품 지원 발표'},@{candidate='Prior';entity='Prior';decision='permanent';reason='기존 permanent 유지'})
        coverage=@(@{bucket='priority_official';window=$window;query_or_url='https://example.test/news';result_urls=@('https://example.test/news');result='지원 모델 표 확인'})
        fallbacks=@(@{source_url='https://example.test/feed';retry_start_kst='2026-09-01 07:00 KST';window_end_kst=$runEnd;query_or_url='site:example.test';result_urls=@('https://example.test/news');result='피드 실패 지속, 공식 색인으로 보존된 구간 확인';resolved=$false})
    }
    $commerceCoverage = @('official_samsung_ads','official_amazon_ads') | ForEach-Object {
        @{bucket='priority_official';window=$window;check_id=$_;checked_at_kst=$runEnd;query_or_url='site:example.test TV commerce';result_urls=@('https://example.test/news');result='fixture search completed'}
    }
    $evidence.discovery_candidates=@()
    $evidence.coverage+=@($commerceCoverage)
    function Validate-Fixture {
        Write-Json $history $historyPath
        Write-Json $evidence $evidencePath
        & (Join-Path $PSScriptRoot 'validate_report_evidence.ps1') -Path $evidencePath -HistoryPath $historyPath -ReportPath $reportPath -HandoffPath $handoffPath -ExpectedRunEndKst $runEnd
    }
    function Reject-Fixture { param([string]$Expected,[string]$Name) $caught=''; try { Validate-Fixture } catch {$caught=$_.Exception.Message}; Check ($caught -match $Expected) "$Name [$caught]" }
    Validate-Fixture
    Check $true 'valid evidence with explicit short-insight exception passes'
    $savedCoverage = $evidence.coverage
    $evidence.coverage=@($evidence.coverage | Where-Object { $_['check_id'] -ne 'official_amazon_ads' })
    Reject-Fixture 'Missing mandatory discovery check' 'generic completed bucket cannot replace partner checks'
    $evidence.coverage=$savedCoverage
    $evidence.discovery_candidates=@(@{url='https://example.test/article';title='fixture';published_at='2026-10-11';event_date='2026-03-27';decision='exclude';reason='old announcement';basis_urls=@()})
    Reject-Fixture 'needs inspected basis URLs' 'excluded article requires original evidence'
    $evidence.discovery_candidates[0].basis_urls=@('https://example.test/original')
    Validate-Fixture
    Check $true 'documented old announcement exclusion passes'
    $koHandoff=$handoff.Replace('failed_sources=',"bucket.lang_ko=PASS;attempt_window=$window;last_completed_end_kst=$runEnd`nfailed_sources=")
    $koHandoff | Set-Content -LiteralPath $handoffPath -Encoding UTF8
    $savedCoverage=$evidence.coverage
    $evidence.coverage+=@{bucket='lang_ko';window=$window;query_or_url='Korean regulators';result_urls=@('https://www.pipc.go.kr/');result='no regulatory update'}
    Reject-Fixture 'Missing mandatory discovery check: ko_media_etnews' 'regulator-only Korean completion rejected'
    foreach ($id in @('ko_media_etnews','ko_media_zdnet','ko_media_ddaily','ko_tv_commerce')) {
        $evidence.coverage+=@{bucket='lang_ko';window=$window;check_id=$id;checked_at_kst=$runEnd;query_or_url='fixture Korean media query';result_urls=@('https://example.test/news');result='fixture only'}
    }
    Validate-Fixture
    Check $true 'all Korean media and commerce check records accepted'
    $evidence.coverage=$savedCoverage
    $handoff | Set-Content -LiteralPath $handoffPath -Encoding UTF8
    $evidence.discovery_candidates=@()
    $evidence.entity_review+=@{candidate='Example';entity='Partner';decision='watch';reason='복합 제목의 두 번째 업체도 추적'}
    Reject-Fixture 'Entity missing from handoff' 'each entity in a compound candidate requires tracking'
    ($handoff -replace '\|en;Prior','|en;Partner|watch|2026-10-12|2026-10-12|2026-10-12 08:04 KST|https://example.test/partner|en;Prior') | Set-Content -LiteralPath $handoffPath -Encoding UTF8
    Validate-Fixture
    Check $true 'compound candidate can map to multiple tracked entities'
    $handoff | Set-Content -LiteralPath $handoffPath -Encoding UTF8
    $evidence.entity_review=@($evidence.entity_review | Where-Object entity -ne 'Partner')
    $evidence.items[0].insights[0].short_reason=''
    Reject-Fixture 'is short' 'short insight without evidence limitation rejected'
    $evidence.items[0].insights[0].Remove('short_reason')
    Reject-Fixture 'short_reason is missing' 'missing optional reason yields the same actionable error'
    $bracketed=Get-ReportItems -Text "## 기타 항목`n`n1. **[영국: AI 정책]**`n"
    Check ($bracketed.entity_candidate -ceq '영국' -and $bracketed.title -ceq '[영국: AI 정책]') 'bracketed entity retains original title'
    $evidence.items[0].insights[0].short_reason='추가 원문 근거 부재'
    $evidence.entity_review=@($evidence.entity_review | Where-Object candidate -ne 'Prior')
    Reject-Fixture 'candidate not reconciled' 'lost historical entity rejected'
    $evidence.entity_review+=@{candidate='Prior';entity='Prior';decision='permanent';reason='유지'}
    $evidence.fallbacks[0].retry_start_kst='2026-10-01 07:00 KST'
    Reject-Fixture 'shortened' 'fallback retry window gap rejected'
    $evidence.fallbacks[0].retry_start_kst='2026-09-01 07:00 KST'
    $evidence.fallbacks[0].resolved=$true
    Reject-Fixture 'still marked failed' 'fallback success cannot masquerade as source recovery'
    $evidence.fallbacks[0].resolved=$false
    $evidence.coverage=@()
    Reject-Fixture 'No query/source evidence' 'completed bucket without search evidence rejected'
    $evidence.coverage=@(@{bucket='priority_official';window=$window;query_or_url='https://example.test/news';result_urls=@('https://example.test/news');result='지원 모델 표 확인'})
    $evidence.coverage+=@($commerceCoverage)
    $history.items=@(@{report='new_features/2026-10-01.md';section='신규 발표 확인 사항';title='Example: 이전 제목';relevance='상';importance='하';urls=@('https://example.test/news?utm_source=rss')})
    Reject-Fixture 'Unreviewed prior' 'canonical URL duplicate without prior comparison rejected'
    $evidence.items[0].prior_refs=@(@{report='new_features/2026-10-01.md';title='Example: 이전 제목'})
    $evidence.items[0].novelty='follow_up'
    Reject-Fixture 'material delta' 'follow-up without visible report delta rejected'
    ($report -replace '테스트 모델 지원 추가','테스트 모델 지원 추가; 이전 보도 대비 변경: 2026-10-01 이후 새 모델 추가') | Set-Content -LiteralPath $reportPath -Encoding UTF8
    Reject-Fixture 'grade change reason' 'unexplained grade change rejected'
    $evidence.items[0].grade_change_reason='새 지원 범위에 따른 테스트 등급 변경'
    ($report -replace '테스트 모델 지원 추가','테스트 모델 지원 추가; 이전 보도 대비 변경: 2026-10-01 이후 새 모델 추가; 등급 변경 이유: 지원 대상 확대') | Set-Content -LiteralPath $reportPath -Encoding UTF8
    Validate-Fixture
    Check $true 'documented follow-up and grade change pass'
    ($handoff -replace ';Prior\|permanent[^\r\n]+','') | Set-Content -LiteralPath $handoffPath -Encoding UTF8
    $evidence.entity_review=@($evidence.entity_review | ForEach-Object { if ($_.candidate -eq 'Prior') { $_.decision='priority' }; $_ })
    Reject-Fixture 'Prior permanent entity lost' 'permanent tier cannot silently disappear'

    # Git snapshot must include committed history and exclude a local unpublished draft.
    $fixtureRepo=Join-Path $testRoot 'repo'
    New-Item -ItemType Directory -Path (Join-Path $fixtureRepo 'new_features') -Force | Out-Null
    & git -C $fixtureRepo init -q
    if ($LASTEXITCODE -ne 0) { throw 'Fixture git init failed.' }
    $report | Set-Content -LiteralPath (Join-Path $fixtureRepo 'new_features/2026-10-01.md') -Encoding UTF8
    & git -C $fixtureRepo add .
    & git -C $fixtureRepo -c user.name=Audit -c user.email=audit@example.invalid commit -qm fixture
    if ($LASTEXITCODE -ne 0) { throw 'Fixture commit failed.' }
    ($report -replace 'Example:','Unpublished:') | Set-Content -LiteralPath (Join-Path $fixtureRepo 'new_features/2026-10-02.md') -Encoding UTF8
    $snapshotPath=Join-Path $testRoot 'snapshot.json'
    & (Join-Path $PSScriptRoot 'build_report_history.ps1') -RepoRoot $fixtureRepo -Revision HEAD -RunEndKst $runEnd -OutputPath $snapshotPath
    $snapshot=Get-Content -LiteralPath $snapshotPath -Raw -Encoding UTF8 | ConvertFrom-Json
    Check (@($snapshot.reports).Count -eq 1 -and @($snapshot.entity_candidates).Count -eq 1 -and $snapshot.entity_candidates[0].candidate -eq 'Example') 'UTF-8 snapshot excludes unpublished local artifacts'
    $emptyImageReport=Join-Path $testRoot 'no-images.md'
    'No image entries.' | Set-Content -LiteralPath $emptyImageReport -Encoding UTF8
    & (Join-Path $PSScriptRoot 'validate_report_images.ps1') -Path $emptyImageReport -TreatWarningsAsErrors
    Check $true 'single report image validation accepts absent AdditionalPath'
    $statusLogDir=Join-Path $testRoot 'status'
    New-Item -ItemType Directory -Path $statusLogDir | Out-Null
    Write-MonitorState -LogDir $statusLogDir -ReportDate '2026-10-12' -Status 'quota_blocked' -Detail '테스트 사용량 한도' -RunLog 'fixture.log' -RetryAfterUtc '2026-10-12T12:00:00Z'
    $state=Get-Content -LiteralPath (Join-Path $statusLogDir 'monitor_status.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    Check ($state.status -eq 'quota_blocked' -and (Test-Path -LiteralPath (Join-Path $statusLogDir 'alerts.jsonl'))) 'quota status and local alert persisted'
    $successLog | Set-Content -LiteralPath (Join-Path $statusLogDir 'run_2026-10-12_08-00-00.log') -Encoding UTF8
    $null=& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'get_report_status.ps1') -LogDir $statusLogDir -ReportDate '2026-10-12' -Json
    Check ($LASTEXITCODE -eq 0) 'status command recognizes a published run'
    $null=& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'get_report_status.ps1') -LogDir $statusLogDir -ReportDate '2026-10-11' -Json
    Check ($LASTEXITCODE -eq 1) 'missing execution date returns non-success status'
    Write-Host "All $script:passed offline checks passed."
} finally {
    $resolved=[IO.Path]::GetFullPath($testRoot)
    $prefix=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\','/')+[IO.Path]::DirectorySeparatorChar
    if ($resolved.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase) -and (Split-Path $resolved -Leaf) -like 'vdai-audit-test-*') {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
