# 일간 TV 모니터링 실행

AGENTS.md의 핵심 정책을 따른다. wrapper가 제공한 work packet의 phase와 task만 이번 호출에서 처리한다. 한 번에 전체 리포트를 끝내려 자료를 전부 읽지 않는다. 완료 근거는 같은 evidence에 누적하고 다음 호출에 이어진다.

한글이 포함된 코드를 Windows PowerShell에서 Python 표준입력으로 보내지 않는다. UTF-8로 임시 스크립트를 파일에 직접 저장한 뒤 실행한다. JSON과 보고서를 UTF-8로 다시 읽어 한글 보존과 필수 배열을 확인한다.

1. packet을 읽고 docs/research_runtime.md의 해당 단계 안내를 따른다. 큰 원본은 scripts/read_monitor_context.ps1로 ID/검색어/페이지를 지정한다.
2. research: 할당된 점검·RSS·이월 후보를 실제 검색/원문 확인하고 근거를 수시 저장한다. 추가로 발견한 신호는 보존한다. packet 밖의 미완료 수가 많아도 현재 작업을 완료한다. 마지막에 CHECKPOINT와 처리한 ID/남은 장애만 짧게 쓴다. 보고서·최종 handoff는 아직 만들지 않는다.
3. compose: 조사 근거를 바탕으로 지정된 초안 폴더의 일자 리포트와 동일한 latest.md를 작성한다. docs/report_format_reference.md와 docs/report_evidence_contract.md를 분할 조회한다. 신규 사건/등급/인사이트·entity_review·fallback·followup을 대조하고 docs/discovery_search_matrix.md의 인계 형식 부분만 읽어 최종 handoff를 작성한다.
4. repair: packet의 validation_error와 관련 항목만 읽고 실제 누락 작업/형식/근거를 고친다. 이미 확인한 근거를 지우거나 검증기를 바꾸지 않는다. 현재 초안·evidence·누적 trace가 이전 호출의 작업을 보존한다.
5. compose/repair의 최종 응답에는 정확한 COVERAGE_HANDOFF_V1~END_COVERAGE_HANDOFF를 출력한다. 미완료이면 성공 상태를 만들지 않는다. wrapper가 검증 실패를 확인하고 제한 내에서 수정 작업을 다시 요청한다.

원격 게시·git 작업, 현재 실행과 무관한 파일·지침·스크립트·원본 snapshot 수정 금지. 이전 run 로그를 조회할 필요는 없다. 이전 게시 이력과 handoff는 고정 history에 있다. 현재 실행 근거 JSON을 읽어 필요한 배열만 갱신하고 임시 파일→Move-Item으로 원자적으로 저장한다. 파일 전체를 콘솔에 출력하지 않는다.
