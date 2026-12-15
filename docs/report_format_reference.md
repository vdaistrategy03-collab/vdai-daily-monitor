## Report Format Contract

All reports must use this exact section order and field naming. Keep section names stable across days.

Summary rule:

- Write `## 요약` as a short bullet list of 2-3 concise Korean summaries. Prefer shortened forms such as `라인업 공개`, `경쟁 구도 확인`, and `영향 가능` over full sentence endings such as `공개했다` or `보여준다`.
- Prioritize qualifying items and their strategic meaning. As one of the maximum three bullets, `관찰 신호:` may summarize at most one credible `기타 항목` item when it is an emerging company's first product or market entry, a first major OEM/OS/distribution partnership, or an early TV/AI standard or certification status change.
- If there are no qualifying items, write one concise bullet noting no major qualifying update and, when the exception above applies, one separate `관찰 신호:` bullet. Do not promote routine low-priority items into the summary.
- Do not include Samsung recommendations, action proposals, or phrases such as `삼성은 ... 필요가 있다` in `## 요약`; keep recommendations only in each item's `인사이트` / `제안`.
- Do not describe where there were no updates, which sources were checked, or the search process in `## 요약`; reserve that detail for `## 확인했으나 업데이트가 없었던 곳` and `## 불확실성 및 검증 공백`.

Content style rule:

- Write every `내용` field as a list block, not as one long sentence. Use `- 내용` followed by 2-4 short bullets.
- Prefer concise noun-style or headline-style endings such as `판매 시작`, `무료 업그레이드 적용`, `미국·영국 확인`, `하반기 업데이트 예고`.
- Avoid connected prose and full sentence endings such as `판매를 시작했다`, `적용하기 시작했다`, `확인됐다`, or `예고했다` unless needed for clarity.
- Keep each bullet focused on one fact: source/basis, core change, model/market scope, rollout or follow-up condition.

Insight style rule:

- Write each `인사이트` value at roughly 2-3 times the former one-sentence length: normally 2-3 substantive sentences, approximately 120-240 Korean characters per label (a guide, never a factual-content quota). Keep each label on one Markdown bullet line.
- Keep the labels exactly as `의미:`, `참고할 점:`, and `제안:` for non-Samsung items. `의미` must connect a verified change to the mechanism affecting Samsung TV and the conditions under which that implication holds. `참고할 점` must identify concrete implementation/market differences, source limitations, and the next evidence that could strengthen or overturn the interpretation. `제안` must identify a specific review/test, comparison conditions or evidence to collect, and the decision that its result would support; proposals must be presented as proposals, not existing Samsung plans.
- End each `인사이트` line with report-style nominal wording such as `가능성 있음`, `변수로 보임`, `추적 필요`, `점검 필요`, or `비교 필요`.
- Avoid full sentence endings such as `있다`, `한다`, `보인다`, `필요가 있다`, or `확인해야 한다`.
- Develop one strategic point per label without repeating the content summary or the other labels. Direct Samsung items still use only `의미`, with the same depth; `기타 항목` remains three lines and has no insight fields.
- Accuracy takes precedence over length. Do not invent numbers, dates, adoption, performance, economics, market share, customer behavior, Samsung capabilities/gaps, internal plans, or legal obligations. A qualifier such as `가능성` does not excuse an unsupported factual premise. If evidence is insufficient, state the precise limitation and write a shorter insight; record the reason in the evidence file instead of filling space.
- Separate verified facts, source-attributed claims, conditional interpretation, and proposed actions. Cite every externally verifiable premise, including historical context, using the item's source links and evidence mapping. A prior report is a discovery lead, not independent verification. Manufacturer performance claims must remain attributed and retain their test conditions; do not generalize a single country/model/beta to a global release.
- For regulation, verify the primary text, jurisdiction, legal status, effective date and scope. Distinguish consultation, guidance, investigation, enforcement and binding obligations. Do not convert a call for evidence or supervisory inquiry into a new duty or a sanction. If the fixed `진행 단계` vocabulary is broader than the actual event, explain the exact stage and absence of a confirmed sanction/obligation in `내용`.
- Before finalizing, check each factual clause against the cited source passage, then check that the inference follows from those facts and exposes material uncertainty. Remove any clause that cannot be supported. Automated validation checks traceability and consistency only; it cannot certify factual truth or absence of hallucination.

Evidence and continuity contract:

- Read `docs/report_evidence_contract.md` on every automated run. Use the wrapper's immutable published-history snapshot for deduplication and watch reconciliation; do not treat local failed-run reports as published evidence.
- Write the wrapper-designated JSON evidence file alongside the report generation work. Record item-level factual support, insight premises and limitations, prior-event comparisons and grade changes, every historical entity candidate's tracking decision, and source-specific fallback evidence. The wrapper validates this file before publishing.
- Repeated events require a concrete material delta and the prior report reference in `내용` (or `기타 항목`'s existing summary line). A new URL, added wording/specs already available, or a changed importance grade alone is not a new event. Explain any changed grade using newly verified facts; otherwise retain the grade or explicitly identify a correction.
- Reconcile the published 90-day entity inventory with every handoff, even when a valid handoff already exists. Review all candidates and record exclusions/aliases explicitly, merge newly included entities, evaluate permanent promotion, and preserve earlier permanent entries. Never silently carry the same short watch list forward.

Image rule:

- For each actual included announcement, try to add a visible `대표 이미지` immediately under the numbered item title.
- Use a source-page representative image such as `og:image` or `twitter:image` from the official source or a cited major-media source, formatted as Markdown image syntax so it renders inline. Prefer `og:image`/`twitter:image`; if those are unavailable or unsuitable, use the largest candidate from `srcset`/`data-srcset` (preferably 1200px or wider). Never use explicit thumbnail, low-resolution, or placeholder URLs such as `width-100`, `width-200`, `width-300`, `w=300`, `thumbnail`, `thumb`, or `small`; omit the representative image if no suitable high-resolution image is available.
- Do not use generic logos, icons, tracking pixels, author photos, social-share/meta cards, or unrelated stock images. If no suitable representative image is available, omit `대표 이미지`.
- Before finishing the report, recheck every `대표 이미지` with `scripts/validate_report_images.ps1` and treat warnings as blockers unless you have visually inspected the image and confirmed it is a relevant product, UI, feature, device, or content image. Replace or omit any image that returns 404/non-image content, looks like a logo/branding card, or cannot be verified.
- Do not download, transform, or store third-party images in this repository; link to the original image URL.

```md
# 일간 TV 모니터링 리포트

- 실행일: YYYY-MM-DD
- 실행 시각: YYYY-MM-DD HH:mm KST
- 실행 방식: 자동(Codex)
- 기준 시각: YYYY-MM-DD HH:mm KST
- 검색 구간: YYYY-MM-DD HH:mm KST ~ YYYY-MM-DD HH:mm KST

## 요약

- [발견된 주요 발표와 전략적 의미를 간략히 작성]
- [필요 시 두 번째 발견 내용 또는 대응 포인트 작성]

## 신규 발표 확인 사항

1. **[업체/플랫폼: 발표 제목]**
   - 대표 이미지: ![[발표 제목] 대표 이미지](이미지 URL)
   - 상태: **공식 확인** | **주요 매체 확인** | **미확인**
   - 발표 시점: YYYY-MM-DD
   - 분류: 소프트웨어 | 하드웨어 | TV 플랫폼/UX | 콘텐츠 | 커머스 | 스마트홈 | 규제/인증 | 기타
   - 내용
     - [핵심 변화: 명사형/요약형으로 작성]
     - [대상·범위: 모델, 지역, 사용자, 플랫폼 등]
     - [후속 조건: 업데이트, 일정, 검증 포인트 등]
   - 관련성: 상|중|하 (등급 근거를 문장형보다 짧은 축약형으로 작성)
   - 중요도: 상|중|하 (등급 근거를 문장형보다 짧은 축약형으로 작성)
   - 전략적 의도
     - [관련성·중요도 모두 상인 경우에만 1-3개 시나리오 작성. 그 외에는 이 필드 생략]
   - 인사이트
     - 의미: [검증된 변화→삼성 TV 경쟁 영향 경로→적용 조건을 2~3문장으로 설명]
     - 참고할 점: [비교 조건·확인 한계·판단을 바꿀 후속 증거를 2~3문장으로 설명]
     - 제안: [구체적인 검토/실험 대상·수집 자료·결과에 따른 판단을 2~3문장으로 제안]
   - 출처
     - [출처명](URL)
     - [출처명](URL)

## 간접 서비스

1. **[업체/플랫폼: 발표 제목]**
   - 대표 이미지: ![[발표 제목] 대표 이미지](이미지 URL)
   - 상태: **공식 확인** | **주요 매체 확인** | **미확인**
   - 발표 시점: YYYY-MM-DD
   - 분류: 소프트웨어 | 하드웨어 | TV 플랫폼/UX | 콘텐츠 | 커머스 | 스마트홈 | 기타
   - TV 관련 이유: [TV 화면 경험, 거실 미디어/커머스, 스마트홈 제어와의 연결성]
   - 내용
     - [핵심 변화: 명사형/요약형으로 작성]
     - [TV 확장 경로: 거실, 미디어, 스마트홈, 커머스 등]
     - [대상·범위 또는 후속 조건]
   - 관련성: 상|중|하 (등급 근거를 문장형보다 짧은 축약형으로 작성)
   - 중요도: 상|중|하 (등급 근거를 문장형보다 짧은 축약형으로 작성)
   - 전략적 의도
     - [관련성·중요도 모두 상인 경우에만 1-3개 시나리오 작성. 그 외에는 이 필드 생략]
   - 인사이트
     - 의미: [검증된 변화→삼성 TV 경쟁 영향 경로→적용 조건을 2~3문장으로 설명]
     - 참고할 점: [비교 조건·확인 한계·판단을 바꿀 후속 증거를 2~3문장으로 설명]
     - 제안: [구체적인 검토/실험 대상·수집 자료·결과에 따른 판단을 2~3문장으로 제안]
   - 출처
     - [출처명](URL)
     - [출처명](URL)

## AI 규제 동향

1. **[관할: 규제/정책명]**
   - 상태: **공식 확인** | **주요 매체 확인** | **미확인**
   - 관할: EU | 미국(연방) | 미국(주) | 한국 | 중국 | 영국 | 기타
   - 진행 단계: 입법예고 | 통과 | 시행 | 가이드라인 | 집행/제재
   - 시행/적용 시점: YYYY-MM-DD | 미정
   - 영향 범주: [콘텐츠/UI / 미디어 처리 / 에이전트/OS / 비즈니스 / 데이터/프라이버시 / 안전·보안·책임 / 접근성·아동 / 플랫폼·상호운용 중 적용 태그]
   - 내용
     - [규제 핵심: 명사형/요약형으로 작성]
     - [적용 대상·범위]
     - [시행 일정·리스크 또는 후속 확인점]
   - 관련성: 상|중|하 (등급 근거를 문장형보다 짧은 축약형으로 작성)
   - 중요도: 상|중|하 (등급 근거를 문장형보다 짧은 축약형으로 작성)
   - 인사이트
     - 의미: [확인된 법적 단계·적용 범위→TV AI 서비스 영향 경로를 2~3문장으로 설명]
     - 참고할 점: [시행/적용 조건·해석 한계·후속 공식 확인점을 2~3문장으로 설명]
     - 제안: [기능별 검토 대상·필요 자료·의무 확정 여부에 따른 대응을 2~3문장으로 제안]
   - 출처
     - [출처명](URL)
     - [출처명](URL)

## 기타 항목

1. **[업체/플랫폼: 발표 제목]**
   - 요약: 관련성 상|중|하·중요도 상|중|하 - [저우선순위 이유를 포함해 1줄로 작성]
   - 출처: [출처명](URL), [출처명](URL)

## 확인했으나 업데이트가 없었던 곳

- **[업체/플랫폼]**
  - [확인 내용]
  - 출처
     - [출처명](URL)
     - [출처명](URL)

## 불확실성 및 검증 공백

- [네트워크 이슈, 확인 한계, 다음 실행에서 재확인할 사항]
```

Format rules:

- If there are no qualifying items, write only `해당 없음` under `## 신규 발표 확인 사항`.
- If there are no qualifying indirect consumer AI, media, smart-home, commerce, or adjacent service items, write only `해당 없음` under `## 간접 서비스`.
- If there are no qualifying AI regulation items, write only `해당 없음` under `## AI 규제 동향`.
- If there are no low-priority items, write only `해당 없음` under `## 기타 항목`.
- Place every credible item with either `관련성: 하` or `중요도: 하` under `## 기타 항목`, not under the three main item sections.
- Keep `## 기타 항목` intentionally brief: each item must contain only the numbered title, a single `요약` line, and one `출처` line with links. Do not add representative images, status, date, classification, long analysis, or `인사이트` bullets there.
- Do not omit a credible emerging-company, regional-market, indirect-AI, standards/certification, or ecosystem signal merely to keep `기타 항목` short. Use the required one-line format to control length.
- Do not rename, reorder, or omit the seven required top-level sections.
- Do not add a combined source list anywhere in the report.
- Put item sources under that item only, using the `출처` field.
- Use numbered items only for actual included announcements.
- Use `- 해당 없음` for empty non-announcement sections.
- Under `확인했으나 업데이트가 없었던 곳`, list only sources and coverage buckets successfully checked in that execution. Never use a grouped brand/jurisdiction claim when one or more members were not actually checked; move material gaps to `불확실성 및 검증 공백`.
- For non-Samsung items, keep `인사이트` bullets exactly as `의미:`, `참고할 점:`, and `제안:`. Put top-item scenario analysis only in the separate `전략적 의도` field, not as an extra `인사이트` bullet.
- For direct Samsung Electronics / Samsung TV items, keep only `인사이트` / `의미:` and omit `참고할 점:` and `제안:`.

Classification guide:

- `소프트웨어`: TV/모니터/프로젝터 또는 관련 앱의 기능 업데이트, 펌웨어, 앱 기능 개선.
- `하드웨어`: TV 세트, 모니터, 프로젝터, 패널, 리모컨, 사운드바, 스트리밍 기기 등 물리 제품.
- `TV 플랫폼/UX`: TV OS, 홈 화면, 검색/추천, 계정, 앱 배포, 음성/AI 어시스턴트처럼 TV 사용 경험의 기반 계층. 모니터/프로젝터의 AI UX, 스마트 플랫폼, 게이밍 허브, 홈시네마 UX가 TV 경쟁과 연결되면 이 분류를 사용할 수 있다.
- `콘텐츠`: FAST 채널, 스트리밍 콘텐츠, 스포츠/광고 상품 등 시청 콘텐츠와 편성.
- `커머스`: TV 화면 기반 쇼핑, 광고 거래, 구독/결제, 리테일 연동.
- `스마트홈`: TV와 IoT, Matter, 홈 제어, 보안, 에너지 관리 연동.
- `규제/인증`: 에너지, 접근성, 보안, 친환경, 지역 규제 또는 제3자 인증.
- `기타`: 위 범주에 깔끔하게 들어가지 않지만 모니터링 가치가 있는 발표.
