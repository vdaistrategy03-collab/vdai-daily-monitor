# 탐지·판정·검증 파이프라인

이 문서는 상세 참조이다. 자동 실행은 AGENTS.md와 research_runtime.md의 요약을 먼저 읽고 현재 단계에 필요한 절만 분할 조회한다. 관련 없는 기사와 출처 불명확한 내용을 걸러내되, 발견 누락을 보고서의 중요도 판단과 분리한다. 최신 wrapper의 discovery_<timestamp>.json과 이 계약을 함께 사용한다. 기존 AGENTS.md의 등급·섹션·출처·중복 기준을 유지한다.

## 1. 실행기가 만드는 조사 입력

scripts/build_discovery_inputs.ps1은 최신 게시 이력, docs/monitor_sources.md의 공식·매체·규제 소스, 검색 매트릭스, 규제 카탈로그로 당일 checks를 생성한다. 13개 브랜드별 하드웨어·플랫폼·보안과 공식 경로, 업체명 없는 주제, 소비자 AI 제공자·역량, 현지어, 관할별 T1~T5, 표준기관, 개별 규제 카탈로그, 예정 행사, 추적 업체를 다룬다. 계획은 최소 범위이며 신규 업체/소스 발견을 제한하지 않는다. 소스 명단은 docs/monitor_sources.md와 카탈로그에서 관리한다.

매체/RSS와 공식/검색은 상호 보완 경로다. RSS만 보거나 일반 검색만 보고 완료하지 않는다. 검색 시 출시 동사를 일률적인 필수 조건으로 두지 않는다. 가격·실제 개시·지원 국가·기능·파트너·개발자 의무·조사보도도 발견한다. 전문매체, 공식 지원/개발자/광고 사업부, 파트너 채널을 각각 확인한다.

- window_start_kst는 권위 구간 시작과 직전 72시간 중 이른 시각이다. checks의 window는 실패·주간/월간 이월로 더 길 수 있다. 모든 지정 범위를 확인하고 handoff의 해당 bucket 범위도 그 전체를 포함시킨다. search_window는 실제 조회 범위이며 coverage.window는 기존 handoff와 일치시킨다.
- 피드는 실행기가 병렬 GET해 원문·SHA256·조회 시각·실패 사유를 보존한다. 날짜를 파싱한 모든 entry에서 대상 구간을 고르고 제목·요약·분류·발행/수정 시각·링크를 넘긴다. 제목 언어/키워드나 First N으로 선별하지 않는다. 날짜 미상 entry도 남긴다.
- failed/stale/partial/not_run 및 retention_gap(피드 최과거 글이 조사 시작보다 최신)은 source/site 검색으로 보완한다. HTTP 성공은 구간 전체 확인을 뜻하지 않는다. 수집에 실패한 피드는 과거 실패 코드를 복사하지 말고 이번 결과를 사용한다.
- 입력과 raw 파일은 읽기 전용이다. wrapper는 입력 해시와 raw 파일 해시를 게시 전에 검사한다. 실패 실행도 수집 원본은 남지만, watch·미확인 후보의 상태는 성공 게시된 실행에서만 이월한다.

## 2. 분량을 줄이기 전에 후보를 보존

RSS의 모든 대상 entry를 읽고 feed_triage에 정확히 한 번 판정한다. 명백히 TV/인접 화면/소비자 AI/규제와 무관한 항목만 out_of_scope, 순수 할인·캠페인만 pure_promotion으로 묶을 수 있다. 해당 이유를 적용할 수 있는 id만 열거한다. 신생 업체·미약한 거실 연결·행사 형식·작은 시장은 발견 제외 사유가 아니다. 관련성 판단이 애매하면 candidate로 보존한다.

candidate는 원문을 확인하고 discovery_candidates에서 include/exclude/unverified로 최종 판단한다. 직접 웹/현지어/공식 검색에서 얻은 후보도 동일 장부에 추가한다. 빈 보고서를 만들기 위해 candidate를 out_of_scope로 바꾸거나, 의미가 달라진 후속 발표를 같은 제품명만으로 중복 처리하지 않는다.

- 기사 발행시각과 실제 사건일을 분리한다. 오래된 발표 재소개는 no_material_change와 원발표 URL·구체적 비교 사실을 남긴다. 기존 보고서에 없었다고 모두 새 소식은 아니다. 새 지역/가격/배송/기능/시행/파트너가 확인되면 follow_up 또는 missed로 평가한다.
- 공식 원문, 신뢰할 만한 주요 매체, 또는 서로 독립된 전문/지역 매체의 교차 확인을 사용한다. 같은 보도자료 전재 두 곳을 독립 검증으로 세지 않는다. 검색 요약만으로 포함하지 않는다. unverified는 보도 사실로 승격하지 않는다. 기존 규칙이 허용하는 신뢰도 높은 미확인 보도는 원보도 자체의 확인과 주장/미확인 사실 구분을 유지한다.
- 저등급이지만 신뢰 가능한 관련 신호는 기타 항목으로 유지한다. 수록 개수 목표를 만들거나 출처/관련성 기준을 완화하지 않는다.

## 3. 근거 JSON 추가 스키마

기존 항목/인사이트/후보 필드를 유지하고 아래를 추가한다. 자유 서술은 한국어로 작성한다.

- discovery_input_sha256: wrapper 입력 파일의 SHA256 문자열.
- coverage의 각 계획 조회 행: plan_id(checks.id), bucket, mode(search/source/state), status(success/no_update/fallback_success), checked_at_kst, search_window, query_or_url, result_urls, result 및 기존 window. modes가 여러 개면 각 실제 검색/조회별 별도 행을 쓴다. 한 문장으로 모든 브랜드/관할 완료를 대신하지 않는다. 기존 7개 check_id 점검은 같은 값을 check_id에도 기록한다.
- feed fallback 행: feed_id, status=fallback_success, search_window, 실제 query_or_url/result_urls/result 및 bucket/window. 독립 계획 점검과 같은 조회면 같은 행에 plan_id도 기록 가능하다.
- feed_triage: [{entry_ids:[입력 entry.id],decision:candidate/out_of_scope/pure_promotion/duplicate_entry,reason:구체적 사유,candidate_urls:[장부 URL],duplicate_of:중복 원항목 id}]. 사용하지 않는 candidate_urls는 [], duplicate_of는 빈 문자열. duplicate_entry는 canonical URL이 같은 원항목이 실제 판정된 경우에만 허용한다. 사건 단위 중복은 후보 장부에서 원발표와 비교한다.
- discovery_candidates 각 행에 tv_path(삼성 TV/인접 화면/소비자 서비스 연결 또는 범위 제외 근거), verification(official/major_media/corroborated/unverified), verification_urls(검증 출처 배열), reason_code(new/follow_up/missed/no_material_change/out_of_scope/pure_promotion/unsupported/pending_verification), compared_facts(중복 비교 사실, 해당 없으면 빈 문자열)를 추가한다. 포함 항목은 items의 출처와 연결한다.
- followups: [{id:안정적 사건 식별자,url:원발표 URL,event:확인할 가격/개시/규제 시행 등,due_kst:YYYY-MM-DD HH:mm KST,status:pending/resolved/cancelled,reason:상태 근거}]. 새 발표에 미래 출시/롤아웃/시행/가격 공개일이 있으면 생성한다. 이전 pending은 삭제하지 말고 이월하거나 근거를 남겨 종료한다. 예정일이 지나면 URL을 후보 장부에서 다시 확인한다.

2026-12-10 00:00 KST 이후 기준 시각으로 새로 생성하는 입력은 과거 unverified 후보를 pending_candidates로 자동 이월하지 않는다. 과거 미확인 여부만으로 오늘의 필수 작업이나 게시 차단 조건을 만들지 않는다. 직전 게시 이후 조사 구간과 72시간 발견 중첩에서 다시 발견된 기사는 현재 후보로 검토하고, 과거 사건과 비교하여 새 사실이 있는지 판정한다. 게시 이력의 watch 및 예정 출시·시행 followups는 기존 규칙을 유지한다. 과거 근거 파일은 보존한다.

이미 생성된 입력과 2026-12-09까지의 기준 시각으로 실행하는 재시도에는 기존 계약을 유지한다. 이 입력의 pending_candidates는 모두 이번 장부에 있어야 하며, 범위 제외나 종료에는 근거를 남긴다. 실행 중인 입력을 비우거나 수정해서는 안 된다.

## 4. 뉴스가 없는 날과 장기 공백

items가 비어 있으면 기존 검색을 복사하지 않은 두 번째 탐지를 수행한다. 다른 검색문/출처 경로로 하드웨어, 플랫폼·소비자 서비스, 규제를 재검색하고 각각 audit_hardware, audit_platform_services, audit_regulation을 coverage.plan_id로 기록한다(mode=search, status=success/no_update). 실제 검색문·결과·시각·search_window가 필요하다.

직전 성공 실행도 모든 항목이 없었다면 재검색 시작은 input.window_start_kst보다 4일 앞선 시각으로 넓힌다(정상 72시간 입력이면 총 7일). 이전보다 긴 장애 복구 구간을 축소하지 않는다. 여전히 적격 소식이 없으면 그대로 '해당 없음'을 쓴다. 검사 통과를 위해 소식을 억지로 추가하지 않는다.

## 5. 검증과 한계

wrapper는 수집 원본 변조, 계획별 기록 누락, 대상 entry 미판정/중복 판정, 후보의 조용한 소실, 근거 없는 중복 제외, 미확인 기사 포함, 실패 피드 대체 경로 누락, 미확인/예정 사건 이월 누락, 빈 보고서 추가 확인 누락을 차단한다. 검사 통과는 사실 정확성·검색 완전성을 보장하지 않는다. 특히 검색 결과의 의미 판단과 source 신뢰도는 실제 원문 대조가 필요하다. 수집 결과가 적다는 이유로 과거 로그의 완료 문구나 실패 사유를 재사용하지 않는다.

현재 이 파이프라인은 운영 중인 Windows scripts/run_daily_report.ps1에 연결돼 있다. legacy run_daily_report.sh는 같은 수집/근거 검증을 갖추지 않았으므로 운영 경로로 사용하지 않는다.

## 실제 검색 실행 기록

wrapper는 Codex --json의 events_<timestamp>_attempt_N.jsonl을 직접 저장한다. mode=search인 coverage 행의 query_or_url에는 요약 설명 대신 실제 도구에 전달한 검색문 하나를 정확히 기록한다. 여러 검색문을 수행했다면 행도 나눈다. 완료된 web_search 또는 웹 검색 MCP 이벤트에 해당 검색문이 없으면 최종 게시 검증이 실패한다. 일반 파일 읽기, 이전 로그 인용, '검색 완료'라는 최종 문구는 검색 실행으로 인정하지 않는다. CLI가 제공하는 내장 웹 검색을 기본으로 사용한다.

자동 실행 중에는 trace가 아직 완성되지 않으므로 TracePath 없는 검사는 preflight이며 게시 성공 표시를 출력하지 않는다. wrapper의 최종 검증만 실제 trace를 함께 사용한다. 구조화 로그 형식이 바뀌거나 웹 도구를 사용할 수 없으면 성공을 가장하지 않고 실패로 기록한다. 한 번의 검색 호출에 여러 질의가 들어가도 실제 질의 문자열이 로그에 남아야 한다.

형식 근거: [Codex 비대화형 모드의 JSONL 이벤트](https://learn.chatgpt.com/docs/non-interactive-mode#make-output-machine-readable). 로컬 CLI exec --help에서도 --json 지원을 확인했다.

## 최초 적용과 조사 효율

### 실행 중 근거 연결

- schema_version=2 입력의 `source_snapshots`는 wrapper가 공식 URL을 직접 조회한 읽기 전용 사본이다. `status=success`의 `text_path` 본문을 검토한다. HTML·본문 SHA256은 최종 검증에서 다시 확인한다. HTTP 성공만으로 업데이트 없음이라 판단하지 않는다.
- 모든 source-mode coverage 행에 `source_reviews: [{url: 계획의 원문 URL, excerpt: 수집 본문에 실제 존재하는 짧은 구절(20자 이상), assessment: 관찰한 날짜·문서상태·발표와 TV 관련성 판단}]`를 작성한다. check.source_urls가 여러 개면 각 URL마다 정확히 한 개의 review가 필요하다. 같은 URL의 원문 검토는 여러 점검에서 재사용할 수 있으나 각 점검의 결과 판단은 구분한다.
- snapshot이 failed/not_run이면 실제 공식 사이트 검색 또는 공식 대체 경로 확인 후 같은 review에 `fallback_query`를 추가하고 coverage 행은 `fallback_success`로 기록한다(원본 복구 또는 no_update로 기록하지 않음). 해당 검색문도 실제 도구 추적에 있어야 하며, excerpt와 assessment에는 대체 근거와 원본 접근 한계를 기록한다. PDF 원문은 브라우저/PDF 도구로 내용·버전·시행일을 확인한다. 실패 페이지의 제목만 가져와 점검 완료로 기록하지 않는다.

- wrapper가 제공하는 `events_*_attempt_N.jsonl`은 실행 중에도 완성된 이벤트마다 저장된다. 읽기 전용이며 수정하거나 가짜 이벤트를 추가하지 않는다.
- 각 버킷 조사 후 `scripts/get_discovery_progress.ps1 -InputPath <discovery> -EvidencePath <evidence> -TracePath <events>`로 누락된 계획과 실제 실행 검색어를 확인한다. `query_or_url`에는 계획의 subject나 요약이 아닌 도구 입력의 검색어를 정확히 기록한다.
- 계획의 `required_queries`는 주제·현지어·기간을 포함한 실행 가능한 최소 검색어다. 모두 실제 검색하고 각각 coverage에 기록한다. `subject`, `CN T1`, `Brand-neutral privacy_tracking` 같은 내부 라벨을 검색하지 않는다. 결과가 부족하면 검색어를 나누거나 확장해 추가 검색하되 최소 검색도 누락하지 않는다. 원문에서 실제 발표일이 권위 구간에 드는지 별도 확인한다.
- 검색 결과를 읽은 뒤 해당 점검의 결과·검토 URL을 기록한다. 모든 계획을 순회하며 동일한 `no_update` 결과를 자동 생성하는 행위는 금지한다. 검색 호출의 존재도 해당 관할·언어·기간에 대한 의미 검토를 대신하지 않는다.
- RSS 제외 사유는 각 항목의 제목·요약·분류를 설명해야 한다. 서로 무관한 수백 건을 하나의 포괄적 이유로 제외하지 않는다. `out_of_scope` 또는 `pure_promotion`을 2건 이상 묶으면 `entry_reviews: [{entry_id: 입력ID, reason: 해당 기사의 구체적 제외 사유}]`를 모든 ID에 정확히 하나씩 기록해야 한다. 미확인 후보는 장부에 남긴다.
- 날짜 판정 후 TV·모니터·프로젝터·TV OS 등이 제목에 명시된 명백한 화면 신호를 `out_of_scope`로 제외할 때도 원문을 확인한 candidate 장부가 필요하다. 이 보존 검사는 영문·한국어·중국어·일본어의 명백한 누락을 막는 최소 방어이며, 해당 단어가 없는 신호를 버리는 필터나 허용 목록이 아니다. 모든 제목·요약·분류의 의미 검토는 계속 필수다.
- 보고서 작성 전 모든 필수 검색·원문 점검을 끝내고, 작성 후 `validate_discovery_evidence.ps1`을 **실제 TracePath와 함께** 실행한다. 실패하면 실제 조사를 보완한다. 완료 문구만 바꾸거나 검증기를 수정해서 통과시키지 않는다.
- 신규 출시·시행·공식 원문 미확보·점진 배포 등 후속 확인이 필요한 사건은 `followups`에 재확인 날짜와 이유를 남긴다. catch-up 범위는 본문·coverage·handoff에서 동일하게 표시한다.

### 초안과 게시본

- 자동 실행은 wrapper의 `logs/cron/drafts/<실행시각>/new_features`에만 일자 파일과 latest.md를 작성한다. 저장소 최상위 `new_features`는 검증·게시된 사본이며 자동 작성 중 수정하지 않는다.
- wrapper가 원격 게시 이력을 새로 가져온 뒤 로컬의 다른 파일을 `logs/cron/drafts/reconcile_<실행시각>/unpublished`에 해시·manifest와 함께 보존하고 게시본을 복원한다. 실패 초안이나 중복 파일은 삭제하지 않는다.
- 모든 검증과 원격 게시가 성공한 뒤에만 새 일자 파일과 latest.md를 게시본 디렉터리에 복사한다. 실패 시 이전 게시본이 유지된다.
- `run_daily_report.ps1 -PrepareOnly`는 이력·입력·초안 폴더 준비만 수행한다. `-NoPublish`는 조사·검증까지 수행하고 검증된 초안을 남긴다. 두 경우 모두 게시 성공으로 기록하지 않는다.

강화된 discovery_contract 검증을 통과한 이전 게시 실행이 없으면 bootstrap=true로 계획을 생성하고 최소 직전 14일을 보충 탐지한다. 기존 watch/행사 상태는 보존하되 과거의 자기보고식 완료만으로 예정 스윕을 생략하지 않는다. 권위 보고 구간은 바꾸지 않으며, 과거 후보는 실제 누락/새 후속 변화만 보고한다. 강화된 검증 후 성공 게시되면 다음 실행부터 정상 72시간 중첩과 주기별 계획으로 복귀한다.

PowerShell 파일 읽기는 반드시 -Encoding UTF8을 지정한다. 이전 거대 run 로그를 통째로 반복해서 읽지 말고 고정 history의 previous_handoff와 지정 previous_evidence를 사용한다. 계획은 bucket별, RSS entry는 소스별로 나눠 처리하되 개수/영문 키워드로 먼저 자르지 않는다. 원본 전체를 대화에 반복 출력하지 않고 필요한 필드와 원문을 순차 검토한다. 검증 실패는 미수행 작업을 완료한 뒤 해결하며 근거 문구만 추가하지 않는다.

서로 다른 3개 이상 URL에 동일한 원문 평가나 비홍보 후보 제외 사유를 복제하면 검증이 실패한다. 원문의 첫 구절을 복사하는 것만으로 개별 사실 검토를 대신할 수 없다. 검색엔진 홈 주소만 있는 `result_urls`도 인정하지 않는다. `pending_verification`은 반드시 `decision: unverified`로 남기며 제외 확정으로 바꾸지 않는다. 이 검사는 반복 기록을 차단하는 최소 방어이며 의미상 정확성을 보증하지 않는다. 필수 검토가 미완료이면 실패 상태와 초안을 보존하고 게시·완료 시각 갱신을 중단한다.

## 작은 작업 묶음과 복구 (2026-12-08)

- 자동 주입 AGENTS는 16KB 이내 핵심 정책이며, 상세 정책 원문은 monitor_policy_reference.md에 보존한다. 검색 매트릭스·규제 카탈로그는 준비 단계에서 전수 해석해 checks에 반영한다. 모델은 현재 packet 및 필요한 상세 절을 조회한다. 후보·출처·언어·기간을 축소하지 않는다.
- 매 호출은 기본 16개 task를 처리하고 evidence를 저장한다. 다음 호출은 새 문맥에서 같은 근거·초안과 다음 packet을 이어받는다. packet의 phase는 research/compose/repair이며 research의 CHECKPOINT는 게시 완료가 아니다.
- get_discovery_progress는 기본 요약+8건, read_monitor_context는 기본 8건/6,000자만 반환한다. 전체 진행표는 -OutputPath 파일로 저장한다. next_offset·총수·잘림 표시를 따라 나머지를 검토한다. 복수 문서/전체 JSON/전체 로그를 출력하지 않는다.
- 과거 사건은 history의 해당 업체·사건 필드만, 과거 성공 판정은 wrapper의 Get-RunControlText가 JSONL 본문을 제외한 제어 행만 읽는다. 모델은 과거 로그 대신 history.previous_handoff를 쓴다.
- 원본 도구 이벤트는 events_<실행>_attempt_N.jsonl, wrapper가 직접 복사한 외부 검색 이벤트 누적본은 events_<실행>_all.jsonl이다. 누적본은 완료된 web_search/MCP 이벤트만 포함해 중첩 로그·도구 출력 재읽기를 방지한다. 모든 단계의 실제 검색 검증에는 누적본을 사용한다. 둘 다 모델 수정 금지.
- Codex exit 0 뒤에도 최종 인계/보고서/이미지/근거/발견 검증을 통과해야 성공이다. 오류는 다음 repair packet에 전달한다. 3회 연속 진행 없음, 사용량 한도, 시간 한도에서는 실패 상태와 근거를 보존한다.
- 같은 KST 날짜의 재시도는 -ResumeRun <원실행 stamp>로 고정 기준 시각·게시 commit·입력 hash를 검증한 뒤 같은 자료에서 계속한다. packet 번호/누적 trace를 덮어쓰지 않는다. NoPublish는 재개해도 유지한다. 날짜/게시 기준이 바뀌면 새 실행이 필요하다. 이전 실패 근거를 새 날짜의 게시 이력으로 승격하지 않는다.
- 입력 생성/검증 자식 프로세스는 종료 코드·시간 초과·stdout/stderr 파일을 각각 기록한다. 준비 실패는 2회 시도하고 정확한 단계·오류 위치를 남긴다.
