# 단계별 조사 실행 계약

## 문맥 읽기

현재 work packet은 수행할 일의 일부이다. 매 호출은 새 문맥이지만 evidence와 초안, 누적 execution trace는 같은 실행 전체에 공유된다. packet 밖의 작업을 미완료로 선언하고 끝내지 말고 **이번 packet**을 수행한다. 3~5개 처리마다 저장한다. 검증 오류가 있으면 해당 근거를 수정하고 기존 완료 항목은 보존한다.

도구 예시(경로는 packet의 실제 값 사용):

```powershell
scripts/read_monitor_context.ps1 -Kind sources -Path <discovery> -Id <원문URL>
scripts/read_monitor_context.ps1 -Kind source_text -Path <text_path> -Query '2026' -Limit 5
scripts/read_monitor_context.ps1 -Kind source_text -Path <text_path> -Offset 0 -Chars 6000
scripts/read_monitor_context.ps1 -Kind entries -Path <discovery> -Id <entry_id>
scripts/read_monitor_context.ps1 -Kind pending -Path <discovery> -Id <후보URL>
scripts/read_monitor_context.ps1 -Kind history -Path <history> -Query '업체 또는 제품'
scripts/read_monitor_context.ps1 -Kind evidence -Path <evidence> -Id coverage -Query <plan_id>
scripts/read_monitor_context.ps1 -Kind document -Path docs/report_evidence_contract.md -Query 'JSON 근거'
```

페이지의 next_offset/총개수를 따라 모두 검토한다. clipped/oversized 문구는 추가 읽기가 필요하다는 뜻이다. RSS summary가 잘리면 메모리에서 해당 ID의 summary만 추출해 부분 출력하거나 원문을 확인한다. 잘린 부분은 읽었다고 주장하지 않는다. JSON 전체를 출력하지 않고 파싱/필터/갱신하는 것은 허용된다.

## research 단계: task.kind별 처리

- check/search: required_queries **각 문자열 그대로** 웹 검색한다. 결과를 읽고 의미 있는 후보를 원문 검증한다. subject는 검색문이 아니다. 최소 검색을 완료한 후 필요한 추가 검색을 한다. 같은 실제 검색이 여러 점검에 해당하면 각각의 범위/결과를 설명해 근거를 공유할 수 있다.
- check/source: sources에서 해당 URL metadata를 읽는다. 성공 snapshot의 text_path를 날짜·문서 상태·변경 구절 중심으로 읽고 필요 범위까지 확장한다. 주간 full 원문은 부분 발췌만으로 완료하지 않는다. 같은 URL/동일 조사 창에 대한 이전 **이번 실행** source_review는 재사용 가능하다. 모든 URL마다 개별 검토가 필요하다.
- snapshot failed/not_run: 실제 공식 대체 페이지/PDF 원문을 확인하고 site 검색도 수행한다. source_review.fallback_query에 검색문을 그대로 기록하고 status=fallback_success로 쓴다. 원본 실패를 복구됐다고 쓰지 않는다. 날짜/버전/시행일과 출처 한계를 대조한다.
- check/state: 현재 날짜와 history.previous_handoff의 event_calendar를 비교한다. 실제 확인한 저장 상태/공식 URL로 결과를 기록한다.
- entry: 지정 ID의 제목·요약·분류·발행/수정일·canonical URL을 전부 검토해 feed_triage에 한 번 판정한다. candidate는 원문 확인 후 후보 장부에 남긴다. 기사 범위 제외는 구체적 사유, 중복은 이미 판정된 canonical URL의 원항목 ID를 기록한다. 다른 URL의 사건 중복은 원발표 사실 대조가 필요하다.
- candidate: 과거 unverified URL을 이번에 재확인한다. include/exclude/unverified와 근거·TV 경로를 기록한다. 접근 불가면 unverified 유지, 수행한 조회와 장애를 구체적으로 남긴다. 오래됐다는 이유만으로 삭제하지 않는다.
- feed_fallback: 해당 feed_id의 실패/오래됨/기간 누락을 보완하는 실제 site/공식 검색을 한다. 요구 기간 전체를 검토한 근거와 query를 남긴다.
- followup: 입력 followups에서 지정 id의 예정일/사건을 확인한다. pending/resolved/cancelled를 근거로 기록하고 도래한 사건은 후보 장부에서 재확인한다.

## research 근거 JSON

wrapper는 schema_version=1, run_end_kst, published_commit, discovery_input_sha256과 빈 배열 items/entity_review/coverage/fallbacks/feed_triage/discovery_candidates/followups를 초기화한다. 기존 파일은 덮어 초기화하지 않는다. 읽고 해당 행을 추가/교체한 뒤 임시 파일로 저장→Move-Item한다. ID/URL로 중복 삽입을 막는다.

coverage 행:

```json
{"plan_id":"packet id","check_id":"기존 7개 check는 같은 id, 나머지는 생략 가능","bucket":"packet bucket","mode":"search 또는 source 또는 state","status":"success 또는 no_update 또는 fallback_success","checked_at_kst":"실제 조회 YYYY-MM-DD HH:mm KST","window":"packet window","search_window":"실제로 확인한 시작~끝 (packet보다 좁히지 않음)","query_or_url":"실제 검색문 하나 또는 URL","result_urls":["실제 검토 URL"],"result":"확인 날짜·변경 사실·범위·TV 판단 또는 해당 기간 업데이트 없음의 근거"}
```

source 행에는 source_reviews 배열 추가: 각 URL마다 `{url, excerpt, assessment}`. excerpt는 실제 수집 본문에 존재하는 20자 이상 짧은 구절, assessment는 해당 URL 고유의 날짜·상태·검토 결과. 실패 snapshot이면 fallback_query도 필수. query/행/평가를 대량 생성해 실제 검토를 대신하지 않는다. feed fallback 행에는 feed_id와 mode=search도 넣어 실제 검색 추적에 연결한다. source_reviews의 동일 URL 재사용은 허용하나 다른 URL에 같은 평가를 복제하지 않는다.

feed_triage: `{entry_ids:[id], decision:candidate|out_of_scope|pure_promotion|duplicate_entry, reason, candidate_urls:[], duplicate_of:""}`. out_of_scope/pure_promotion을 여러 ID로 묶으면 각 ID별 entry_reviews:[{entry_id,reason}] 필수. 명백한 TV/모니터/프로젝터 신호는 제외하더라도 원문 확인한 candidate 장부 필요.

discovery_candidates: `{url,title,published_at,event_date,decision:include|exclude|unverified,reason,basis_urls:[],tv_path,verification:official|major_media|corroborated|unverified,verification_urls:[],reason_code:new|follow_up|missed|no_material_change|out_of_scope|pure_promotion|unsupported|pending_verification,compared_facts}`. include는 검증 URL과 new/follow_up/missed 필요. no_material_change는 다른 원발표 URL과 구체적인 신구 사실 비교 필요. pending_verification은 unverified여야 한다. 포함 후보에는 다음 작성 단계용 확인 사실·출처 위치·권장 등급을 추가 메모로 남겨 원문을 다시 찾는 낭비를 줄인다.

fallbacks: `{source_url,retry_start_kst,window_end_kst,query_or_url,result_urls:[],result,resolved:false}`. 실패 handoff URL은 retry 시작 보존. 대체 확인 성공과 원본 복구를 구분한다.

followups: `{id,url,event,due_kst,status:pending|resolved|cancelled,reason}`. 새로운 예정 사건도 추가한다. 이전 pending 삭제 금지.

## compose/repair 단계

필수 연구가 끝나면 포함 후보를 중심으로 작성한다. report_format_reference의 필드/예외, report_evidence_contract의 items/insights/entity_review를 필요한 섹션씩 읽고 준수한다. 모든 기록을 대화에 출력할 필요는 없다. history entities는 전체를 페이지로 검토한다. 포함 item은 novelty/prior_refs/delta/grade_change_reason/sources/insights 필요. 비Samsung 상/상은 추가 맥락 조사, Samsung은 의미만, AI 규제는 법적 단계·영향 범주 확인.

items가 전부 비면 하드웨어·플랫폼/소비자 서비스·규제의 다른 검색문으로 독립 재확인하고 plan_id audit_hardware/audit_platform_services/audit_regulation, mode search를 기록한다. 직전 성공 실행도 빈 보고서면 input.window_start_kst보다 4일 앞선 시작부터 재검색한다. 분량을 위해 소식을 만들지 않는다.

matrix의 인계 형식과 모든 stable bucket을 확인하고 실제 완료 상태/기간과 일치하는 handoff를 최종 응답에 쓴다. 실패/NOT_DUE의 마지막 성공 시각·permanent·미래 사건을 보존한다. wrapper가 인계·형식·이미지·근거·trace 검증을 수행한다. repair는 정확한 오류만 수정하되 허위 완료 문구·가짜 trace·무검증 일괄 판정은 금지한다.

## Research reuse and exact query records

Write one coverage row per exact executed query. Never join queries with ` | `.
The wrapper repairs joined rows only if every individual query exists in the live trace; final validators remain mandatory.
A packet may contain `prior_research_reference`: use read_monitor_context with selected IDs/terms to inspect earlier factual research. It is NOT published history, watch seed, current coverage, or permission to skip a required query. Revalidate new facts and the current time window. Unchanged RSS editorial exclusions may be reused by exact content fingerprint with provenance. Candidates and duplicate/publication decisions must be reviewed against the current published history.
PDF source snapshots contain extracted full text when every page was readable. Page completeness does not imply that the model has reviewed the text: read all necessary ranges, especially weekly full reviews. Scanned/empty pages remain fallback work.
