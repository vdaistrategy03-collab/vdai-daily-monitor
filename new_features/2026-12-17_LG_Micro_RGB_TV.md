# 일간 TV 모니터링 리포트

- 실행일: 2026-12-17
- 실행 시각: 2026-12-17 07:00 KST
- 실행 방식: 자동(Codex)
- 기준 시각: 2026-12-17 07:00 KST
- 검색 구간: 2026-12-16 07:00 KST ~ 2026-12-17 07:00 KST

## 요약

- LG 116형 Micro RGB TV가 공개됐으며, TV 평가 패턴과 실제 영상의 저더 처리 차이에 대한 독립 시험 결과도 나왔다.
- Google은 Gemini for Home에 간결한 음성 응답 설정과 스마트 디스플레이 시각 응답을 추가했다.
- KT는 지니TV 등을 접점으로 생활 AI 이음큐브 정식 서비스를 시작했다.

## 신규 발표 확인 사항

1. **Apple: 일부 Apple TV 4K의 eARC 오디오 미출력 보도**
   - 상태: **주요 매체 확인**
   - 발표 시점: 2026-12-16
   - 분류: TV 스트리밍 기기/오디오 연결
   - 내용
     - AppleInsider는 4세대 Apple TV 4K와 HomePod 구성에서 Apple TV 자체 소리는 재생되지만 PS5 등 다른 HDMI 입력의 소리가 eARC를 통해 나오지 않는 사례를 보도했다.
     - 매체는 문제 해결과 기기 교차 확인 뒤 하드웨어 문제로 추정했으나 Apple의 공식 결함 인정 및 발생 규모는 확인되지 않았다.
   - 관련성: 상 (TV 입력과 외부 스피커를 연결하는 eARC 사용 경험에 직접 영향)
   - 중요도: 중 (일부 기기의 오류 사례이나 발생 범위와 원인은 확정되지 않음)
   - 인사이트
     - 의미: TV와 스트리밍 기기, 무선 스피커를 연결하는 구성에서 입력별 음성 전달의 안정성이 시청 경험을 좌우한다. 매체의 사례는 외부 입력 경로를 별도 점검할 필요를 보여준다.
     - 참고할 점: 관찰은 매체가 확인한 제한된 기기에 기반하며 Apple이 하드웨어 원인을 공식 확인한 것은 아니다. 전체 제품의 결함률이나 특정 TV 책임을 추정할 수 없다.
     - 제안: TV eARC와 외부 스트리밍 기기 및 스피커 조합에서 게임 콘솔 등 입력을 전환하는 테스트를 확인할 수 있다. 기기와 펌웨어 조건을 기록하면 원인 분리에 도움이 된다.
   - 출처
     - [AppleInsider](https://appleinsider.com/articles/26/12/16/some-apple-tv-4k-models-have-an-earc-breaking-hardware-defect)

2. **LG전자: TV 평가 패턴과 실제 영상의 저더 처리 차이 조사**
   - 상태: **주요 매체 확인**
   - 발표 시점: 2026-12-16
   - 분류: TV 화질·펌웨어
   - 내용
     - RTINGS는 LG G6에서 25fps를 60Hz로 전달하는 저더 시험 패턴은 매끄럽지만 실제 영상에서는 저더가 나타났다고 밝혔다. Samsung의 시험 대상 TV에서는 실제 영상 개선도 확인했다.
     - RTINGS는 12월 1일자 LG 펌웨어 43.22.38에서 실제 영상의 저더 수정도 확인했다. LG는 코드명이 평가 결과만을 위한 기능을 뜻하지 않는다고 부인했다.
   - 관련성: 상 (경쟁 TV의 실제 화질과 평가 신뢰도에 직접 관련)
   - 중요도: 중 (시험 조건과 펌웨어에 따라 결과가 달라 일반화에 한계가 있음)
   - 인사이트
     - 의미: 동일한 평가 패턴에서 좋은 결과를 얻더라도 실제 콘텐츠에서 같은 개선이 나타나는지는 별도 검증이 필요하다. 이번 비교에서는 Samsung 시험 대상과 LG G6의 초기 동작이 달랐다.
     - 참고할 점: RTINGS의 결과는 특정 프레임 속도와 입력 조건에 관한 것이며 모든 모델이나 모든 화질 항목에 확대할 수 없다. LG는 평가 전용 기능이라는 해석을 부인했고 업데이트 후 실제 영상도 개선됐다.
     - 제안: 25fps의 60Hz 입력에서 표준 시험 패턴과 여러 실제 영상의 저더를 함께 측정하고 펌웨어 버전을 기록할 필요가 있다. 패턴 변경에 따른 성능 차이도 재현해 소비자 체감과 평가 결과의 일치 여부를 확인한다.
   - 출처
     - [Ars Technica](https://arstechnica.com/gadgets/2026/12/lg-tv-firmware-suggests-performance-tuned-for-reviews-site-not-real-life-content/)

3. **Amazon: Vega SDK 연간 메이저 변경 방침 제시**
   - 상태: **공식 확인**
   - 발표 시점: 2026-12-15
   - 분류: TV 플랫폼·개발자 생태계
   - 내용
     - Amazon은 Vega OS 2.0부터 SDK 마이너 릴리스 간 API를 안정적으로 유지하고 호환성을 깨는 변경은 연간 메이저 릴리스에 도입한다고 설명했다.
     - Vega OS 2.0과 SDK 2.0은 10월 정식 출시됐으며 Vega 기반 Fire TV 기기에서 OS 2.0이 작동한다고 밝혔다. Fire TV 앱의 베타 테스트·별도 바이너리 배포 도구도 되짚었다.
   - 관련성: 상 (경쟁 TV 플랫폼의 앱 호환성과 개발자 지원에 직접 연관)
   - 중요도: 중 (개발 일정과 이식 계획에 영향을 주는 SDK 운영 방침)
   - 인사이트
     - 의미: 마이너 버전에서 API 안정성을 약속하면 앱 개발자는 TV 플랫폼 업데이트에 맞춘 유지보수 일정을 더 예측하기 쉬워진다. 연간 메이저 변경 주기는 호환성 점검을 계획하는 기준이 될 수 있다.
     - 참고할 점: 이는 개발자 로드맵에 관한 설명이며 개별 API의 장기 지원이나 무중단 호환성을 보장한다는 뜻은 아니다. 기존 Fire OS 기기에 Vega가 배포된다는 발표도 아니다.
     - 제안: 공개 SDK의 버전별 변경 이력과 앱 인증 절차를 계속 확인하고, TV 앱 개발자에게 버전 호환성 안내가 충분한지 비교할 수 있다. 실제 개발 비용 효과는 후속 사례로 검증해야 한다.
   - 출처
     - [Amazon Developer](https://developer.amazon.com/apps-and-games/blogs/2026/12/2026-year-in-review)

4. **Yaber: VIDAA OS 탑재 L3 가정용 프로젝터 출시**
   - 상태: **주요 매체 확인**
   - 발표 시점: 2026-12-10 (이전 구간 발견 누락)
   - 분류: 가정용 스마트 프로젝터
   - 내용
     - L3는 1080p 출력, 1,200 ISO 루멘 밝기, JBL 음향 및 맞춤 VIDAA OS를 제공한다.
     - 미국 공식 사이트 판매 가격은 449달러다. TV 대비 OS 응답 속도가 6배 빠르다는 수치는 제조사 주장이다.
   - 관련성: 상 (TV 시청을 대체할 수 있는 가정용 프로젝터와 스마트 TV OS)
   - 중요도: 중 (미국 판매 제품이나 시장 성과와 속도 비교 조건은 확인되지 않았다)
   - 인사이트
     - 의미: 프로젝터에 TV용 플랫폼을 결합하면 별도 스트리밍 기기 없이 대화면 콘텐츠를 이용하는 선택지가 늘어난다. 실제 이용 경험은 앱 지원과 설치 환경에 좌우된다.
     - 참고할 점: 밝기와 OS 반응 속도는 제조사 발표에 근거하며 TV 대비 속도 시험 조건은 공개되지 않았다. 미국 가격과 다른 시장의 판매 조건도 같다고 볼 수 없다.
     - 제안: 유사 가격대 제품의 앱 지원, 밝기와 화면 보정 경험을 같은 환경에서 비교해 볼 수 있다. 소비자의 실제 사용 조건을 반영해 비교하는 것이 필요하다.
   - 출처
     - [Android Authority](https://www.androidauthority.com/yaber-l3-projector-launch-3745499/)

5. **LG전자: 116형 쿼드 컬러 Micro RGB AI TV 공개**
   - 상태: **공식 확인**
   - 발표 시점: 2026-12-16
   - 분류: 하드웨어
   - 내용
     - CES 2027을 앞두고 116형 Quad Color Micro RGB AI TV MRGB99 공개
     - 적·녹·청·청록 광원과 대응하는 4색 구조 적용
     - Alpha 11 AI Processor 27을 통한 AI 화질 최적화, 출시 가격 미확인
   - 관련성: 상 (초대형 프리미엄 TV 및 RGB 화질 기술의 직접 경쟁)
   - 중요도: 상 (116형 신제품에서 광원·색 필터·AI 처리를 통합한 주요 경쟁 발표)
   - 전략적 의도
     - 색 재현 차별화 시나리오: LG가 광원과 필터, 화질 처리를 함께 강조해 초대형 프리미엄 TV의 경쟁 요소로 활용할 가능성
   - 인사이트
     - 의미: LG가 4색 광원과 필터를 116형 TV에 결합하면서 초대형 TV의 색 표현이 경쟁 비교의 핵심이 될 가능성 있음. 실제 삼성 TV와의 차이는 동등한 조건의 제품 비교가 전제됨.
     - 참고할 점: 색 표현과 AI 처리 효과는 LG의 제품 설명에 근거하며 독립적인 비교 결과는 제시되지 않음. 가격과 판매 지역도 확인되지 않아 상용 경쟁력의 판단에는 한계가 있음.
     - 제안: 향후 실제 판매 모델을 확보하면 동일 화면 모드와 시청 환경에서 색 재현과 반사 처리를 비교할 필요가 있음. 가격과 출시 지역을 함께 확인해 프리미엄 제품 비교 범위를 결정할 수 있음.
   - 출처
     - [LG전자 뉴스룸](https://www.lg.com/global/newsroom/news/media-entertainment-solution/lg-electronics-unveils-quad-color-micro-rgb-ai-tv-featuring-worlds-first-ultra-density-rgb-color-tech-with-quad-color-enhancer/)

6. **LG Electronics: 카카오 톡톡닥터의 스마트 TV·ThinQ 연동 계획**
   - 상태: **주요 매체 확인**
   - 발표 시점: 2026-12-14
   - 분류: TV AI 서비스·스마트홈
   - 내용
     - 카카오와 LG전자는 톡톡닥터를 2027년 1월 LG ThinQ 및 스마트 TV 앱과 연동할 계획이다.
     - 3월 PC 앱을 추가하고 2분기 가전 IoT 연결 확대를 검토한다. 해당 일정은 계획이며 실제 제공 범위는 확인되지 않았다.
   - 관련성: 상 (경쟁사의 TV와 스마트홈에 소비자 AI를 연결하는 계획)
   - 중요도: 중 (국내 TV 서비스 확장 계획이나 세부 기능과 실제 출시 여부는 미확인)
   - 인사이트
     - 의미: 카카오톡에서 시작한 AI 서비스를 TV와 가전으로 연결하려는 계획으로, 거실에서 기존 생활 서비스에 접근하는 경로가 넓어질 수 있다. TV에서 실제 수행할 작업은 아직 명시되지 않았다.
     - 참고할 점: 1월은 예정 시점이며 기능과 지원 모델은 보도에서 확인되지 않는다. 카카오와 LG의 정식 출시 안내를 통해 실제 지원 범위를 확인해야 한다.
     - 제안: TV 화면의 대화 방식과 모바일에서 시작한 작업의 연속성을 비교할 수 있도록 출시 이후 서비스 흐름을 살펴볼 필요가 있다. 현 단계에서는 기능 성능이나 이용 효과를 추정할 수 없다.
   - 출처
     - [The Elec](https://www.thelec.net/news/articleView.html?idxno=16436)

## 간접 서비스

1. **Google: Gemini for Home 간결한 음성 답변과 시각 응답 확대**
   - 상태: **공식 확인**
   - 발표 시점: 2026-12-16
   - 분류: 스마트홈 AI
   - TV 관련 이유: 거실 음성 비서의 응답 길이와 화면 정보 제공 방식은 TV 주변 기기의 대화형 경험과 관련되지만 TV 적용은 확인되지 않았다.
   - 내용
     - Google Home 앱에서 Gemini for Home의 간결한 음성 응답 설정을 배포하며 가정의 스피커와 디스플레이에 적용하고 기본 설정으로 되돌릴 수 있다.
     - 스마트 디스플레이의 전체 화면 이미지, 선택 가능한 이미지 타일, 주가와 스포츠 결과 시각화는 앞으로 수주간 배포한다.
     - 이전 보도 대비 변경: 2026-07-27 보고서의 15분 대화 문맥 및 Gemini Live 기기 확대와 2026-12-15 보고서의 한국 등 조기 접근 지역 확대에 이어, 12월 16일 응답 길이 설정과 화면 기능을 추가했다. 조기 접근 조건이며 TV 지원 및 국가별 제공 시점은 미확인이다.
   - 관련성: 상 (거실 음성 및 스마트홈 제어 경험과 관련)
   - 중요도: 중 (사용자 응답 제어 및 화면 정보 확대이나 조기 접근과 순차 배포 조건)
   - 인사이트
     - 의미: 답변 길이 선택과 시각 정보의 결합은 거실에서 음성 응답을 소비하는 방식을 세분화한다. 이는 사용자에게 상황에 맞는 정보 밀도를 선택할 여지를 준다.
     - 참고할 점: 공식 설명은 스피커와 스마트 디스플레이를 대상으로 하며 TV 제공을 명시하지 않는다. 실제 국가별 배포와 한국어에서의 품질도 확인되지 않았다.
     - 제안: TV 음성 응답에서 간결한 답변과 화면 표시를 함께 시험하고 사용자가 선호하는 정보량을 확인할 수 있다. 대상 기기와 언어별 제공 여부를 후속 점검할 필요가 있다.
   - 출처
     - [9to5Google](https://9to5google.com/2026/12/16/gemini-for-home-concise/)
     - [Google Home 업데이트](https://support.google.com/googlehome/answer/15962877)

2. **Google: 한국 등 4개국에 지속 대화형 Gemini agent 제공**
   - 상태: **공식 확인**
   - 발표 시점: 2026-12-14
   - 분류: 소비자 AI 에이전트
   - TV 관련 이유: 연결된 개인 서비스와 지속 대화 기반 AI 경험은 거실 보조 서비스 설계에 참고할 수 있으나 TV 지원은 발표되지 않았다.
   - 내용
     - Google은 한국·미국·캐나다·호주에서 Gemini 앱의 Agent 탭을 통해 하나의 지속 대화로 질문과 계획, 백그라운드 작업을 처리하는 서비스를 무료로 제공한다고 발표했다.
     - 연결된 일정과 이메일의 주요 변경을 알려주고 앱과 웹에서 일상 업무를 돕는다. 모바일과 웹, 데스크톱을 대상으로 하며 TV 지원은 확인되지 않았다.
   - 이전 보도 대비 변경: 2026-12-15 보고서는 같은 12월 14일 발표 중 Gemini Live의 병렬·백그라운드 작업을 다뤘다. 이번 항목은 그때 빠진 별도 Agent 탭과 한국 포함 4개국 제공 범위를 보완한다.
   - 관련성: 중 (가정에서 쓰는 개인 AI의 서비스 연결 경험과 간접 관련)
   - 중요도: 중 (한국을 포함한 소비자 대상 무료 제공이나 TV 적용은 미발표)
   - 인사이트
     - 의미: 한 대화에서 일정과 연결된 앱의 작업을 이어가는 방식은 소비자 AI의 사용 맥락을 넓힌다. TV에 같은 기능이 제공된다는 뜻은 아니지만 거실 보조 경험을 비교할 근거가 된다.
     - 참고할 점: 초기 제공 국가는 한국을 포함한 네 곳이며 발표된 접속 환경은 모바일과 웹, 데스크톱이다. 개인 앱 접근과 능동 알림은 사용자가 허용하는 연결과 실제 제공 조건을 확인해야 한다.
     - 제안: 거실 화면에서 일정을 확인하고 다른 기기에서 이어가는 시나리오의 수요와 개인정보 동의 방식을 점검할 수 있다. 실제 TV 연동 지원이 발표되는지 추후 확인해야 한다.
   - 출처
     - [Google 공식 블로그](https://blog.google/innovation-and-ai/products/gemini-app/new-gemini-agent/)
     - [9to5Google](https://9to5google.com/2026/12/15/googles-gemini-agent-will-win-because-its-already-everywhere/)

3. **KT: 지니TV 등에서 생활 AI 이음큐브 정식 서비스**
   - 상태: **주요 매체 확인**
   - 발표 시점: 2026-12-15
   - 분류: 생활 AI 에이전트
   - TV 관련 이유: 지니TV AI 에이전트가 서비스 접점 중 하나다.
   - 내용
     - KT 컨소시엄은 생활 AI 서비스 이음큐브의 정식 서비스를 시작했다.
     - 지니TV와 100번 전화, 다음 포털, 모바일을 접점으로 활용하며 부동산·교통 등 생활 정보를 제공한다. KTX 예매와 결제는 향후 계획이다.
   - 관련성: 중 (TV를 생활 AI 진입점으로 활용)
   - 중요도: 중 (다양한 생활 접점과 서비스의 에이전트 연결)
   - 인사이트
     - 의미: 국내 IPTV가 TV를 생활 서비스 대화의 접점으로 활용하는 사례다. 다양한 기기에 같은 서비스를 연결하는 접근은 거실에서 시작한 요청을 다른 접점과 이어가는 경험을 검토할 근거가 된다.
     - 참고할 점: 기사에는 각 기능의 지니TV별 지원 범위와 실제 이용 성과가 제시되지 않았다. KTX 예매와 결제도 향후 계획으로 현재 제공 기능과 구분해야 한다.
     - 제안: TV 화면에서 지원하는 질문과 실행 단계를 확인하고 다른 기기로 이어지는 흐름을 비교해 볼 수 있다. 개인정보가 필요한 요청에서는 실제 인증과 권한 절차도 함께 살펴볼 필요가 있다.
   - 출처
     - [전자신문](https://m.etnews.com/20261215000129)

4. **Amazon: Photos 앱에 Alexa 사진 검색과 앨범 생성 도입**
   - 상태: **공식 확인**
   - 발표 시점: 2026-12-16
   - 분류: 소비자 AI 사진 서비스
   - TV 관련 이유: Amazon은 Fire TV를 사진을 표시할 수 있는 기기로 명시했다.
   - 내용
     - Prime 회원은 Photos 앱에서 원하는 사진을 설명해 검색하고 맞춤 앨범과 슬라이드쇼를 만들 수 있다.
     - 사진 표시 기기로 Fire TV가 언급됐지만 Alexa 검색과 앨범 생성의 TV 내 제공은 명시되지 않았다.
   - 관련성: 중 (TV 화면을 사진 표시 기기로 활용하는 서비스)
   - 중요도: 중 (자연어 기반 사진 탐색을 제공하나 TV 자체 기능은 미확인)
   - 인사이트
     - 의미: 사진 탐색과 앨범 생성이 쉬워지면 가정 내 대형 화면에 보여줄 콘텐츠를 찾는 과정이 간편해질 가능성이 있다. 다만 실제 TV 이용 변화는 확인되지 않았다.
     - 참고할 점: 발표는 Prime 회원의 Photos 앱 기능과 Fire TV 사진 표시를 각각 설명한다. TV에서 음성 검색이나 앨범 생성이 가능하다고 해석할 근거는 없다.
     - 제안: 사진 검색 결과를 TV로 보여주는 실제 사용자 경로와 지원 기기를 확인해 볼 수 있다. 서비스 국가와 개인정보 처리 조건도 비교가 필요하다.
   - 출처
     - [Amazon](https://www.aboutamazon.com/news/company-news/amazon-news-today-top-stories-company?hideHeaderFooter=true&iframe=true)

5. **Apple: LG 협업 Home Collection 일부 제품 판매 개시**
   - 상태: **공식 확인**
   - 발표 시점: 2026-12-16
   - 분류: 스마트홈 기기·서비스
   - TV 관련 이유: Apple TV가 속한 거실 스마트홈 생태계의 주변 기기 판매와 프라이버시 경험을 비교할 수 있다. 이번 발표는 개별 제품의 TV 직접 지원을 명시하지 않는다.
   - 내용
     - Apple은 LG 비디오 도어벨·실내외 카메라·스마트 잠금장치 등 Home Collection 일부 제품을 일부 지역의 Apple Store와 온라인에서 판매하기 시작했다.
     - LG Electronics 및 Schneider Electric과 협업한 제품은 iPhone으로 설정하며 Home 앱 데이터는 iCloud에 종단간 암호화해 저장한다고 밝혔다.
     - 10월 13일 제품군 소개 당시 12월부터 출시 예정이었으며, 이번 발표는 일부 제품의 구매 개시를 확인한다. 제품별 판매 국가는 다르다.
   - 관련성: 중 (거실 스마트홈 생태계의 기기·프라이버시 경험)
   - 중요도: 중 (협업 제품의 실제 판매 개시이나 TV 직접 연동은 미확인)
   - 인사이트
     - 의미: Apple은 파트너와 만든 스마트홈 기기를 자사 판매 채널로 연결해 홈 앱 중심의 구매와 설정 경로를 구체화했다. 이는 TV가 속한 거실 생태계의 주변 기기 확보 전략을 비교할 자료가 된다.
     - 참고할 점: 이번 공식 발표가 확인한 것은 일부 지역의 구매 가능성과 iPhone 설정이다. 해당 기기의 Apple TV 직접 연동이나 실제 이용률을 입증하지 않는다.
     - 제안: Samsung은 주요 시장별 홈 카메라와 잠금장치의 설정 과정 및 프라이버시 안내를 비교할 수 있다. TV에서 연동 기능을 평가하려면 지원 모델과 실제 제공 국가를 별도 확인해야 한다.
   - 출처
     - [Apple](https://www.apple.com/newsroom/2026/12/apple-home-collection-available-starting-today/)
     - [Apple 10월 발표](https://www.apple.com/newsroom/2026/10/introducing-apple-home-collection-a-new-lineup-of-smart-home-accessories/)

## AI 규제 동향

오전 9시 발송분에 반영할 규제 조사 결과를 확정하지 못했습니다. 미완료 범위는 다음 조사에서 이어서 확인합니다.

## 기타 항목

1. **Google: Play 서비스 TV 계정 관리 오류 수정**
   - 요약: 관련성 상·중요도 하 - Play 서비스 v26.48에서 TV를 포함한 기기의 계정 관리 오류와 시스템 안정성을 개선했으며 구체적인 오류와 적용 모델은 공개되지 않았다.
   - 출처: [9to5google.com](https://9to5google.com/2026/12/14/december-2026-google-system-updates/)

2. **Apple: iOS 27.3 정식 배포와 Siri AI 기능 개선**
   - 요약: 관련성 하·중요도 하 - Apple이 Siri AI 기능 개선과 건강 앱 개편을 포함한 iOS 27.3을 호환 iPhone에 배포했다.
   - 출처: [appleinsider.com](https://appleinsider.com/articles/26/12/14/ios-273-ships-with-more-siri-ai-and-the-health-app-revamp)

3. **Signify: Philips Hue 카메라와 초인종의 Apple TV 표시 지원**
   - 요약: 관련성 중·중요도 하 - Philips Hue Secure 카메라와 초인종이 Apple Home과 Apple TV에 표시되며 HomeKit Secure Video는 지원하지 않는다.
   - 출처: [appleinsider.com](https://appleinsider.com/articles/26/12/14/homeview-one-month-review-273-updates-more-on-smart-home-insider)

4. **Apple: iOS 27.4 개발자 베타에서 Siri AI 음성 조절 확대**
   - 요약: 관련성 하·중요도 하 - iOS 27.4 첫 개발자 베타가 Siri AI의 일부 영어 음성에 속도와 표현 조절을 추가했다.
   - 출처: [appleinsider.com](https://appleinsider.com/articles/26/12/15/new-in-ios-274-beta-1-safari-image-search-siri-ai-expressive-voice-options)

5. **LG전자: Apple Home 기기 체험에서 Apple TV 초인종 알림 확인**
   - 요약: 관련성 중·중요도 하 - LG Apple Home 초인종 체험에서 움직임 알림이 Apple TV 4K에 표시됐고 기기는 NFC로 설정을 시작한다.
   - 출처: [appleinsider.com](https://appleinsider.com/articles/26/12/15/hands-on-lgs-apple-home-collection-hardware-are-promising-starts)

6. **Google: Mac용 Gemini 컴퓨터 사용 기능 무료 확대**
   - 요약: 관련성 하·중요도 중 - Mac용 Gemini가 한국 등 4개국 성인 개인 계정에 영어 컴퓨터 사용 기능을 무료 제공하고 앱 연동을 확대했다.
   - 출처: [appleinsider.com](https://appleinsider.com/articles/26/12/15/google-gemini-for-mac-makes-computer-use-features-free-for-all), [Google 릴리스 노트](https://gemini.google/release-notes/)

7. **Apple: iPadOS 27.3에서 Apple Intelligence 기능 확대**
   - 요약: 관련성 하·중요도 중 - iPadOS 27.3에 Safari AI 다크 모드와 Apple Pencil을 통한 Siri 검색이 추가됐으며 TV 적용은 확인되지 않았다.
   - 출처: [appleinsider.com](https://appleinsider.com/articles/26/12/14/apple-intelligence-siri-ai-see-further-improvements-in-ipados-273-available-now)

8. **Apple: tvOS 27.4 개발자 베타 배포**
   - 요약: 관련성 상·중요도 하 - tvOS 27.4 개발자 베타 빌드 24K5531f가 공개됐으며 주요 변경 기능은 아직 확인되지 않았다.
   - 출처: [developer.apple.com](https://developer.apple.com/news/releases/release-20261215c/)

10. **Samsung: 영상 코딩·이미징 연구진 2027 IEEE Fellow 선정**
   - 요약: 관련성 하·중요도 하 - 삼성 연구진 두 명이 영상 코딩과 AI 이미징 기여로 2027 IEEE Fellow에 선정됐다. 신규 TV 제품 발표는 없다.
   - 출처: [news.samsung.com](https://news.samsung.com/global/samsung-researchers-named-ieee-fellows-for-contributions-to-multimedia-and-imaging-technologies)

11. **OpenAI: Dots에 외부 이메일 발송과 답장 읽기 지원**
   - 요약: 관련성 하·중요도 중 - ChatGPT의 dot이 별도 이메일로 외부인에게 메시지를 보내고 답장을 읽을 수 있다. TV 지원은 확인되지 않았다.
   - 출처: [help.openai.com](https://help.openai.com/en/articles/20001732-set-up-and-use-your-dots-email)

12. **OpenAI: ChatGPT 대화와 Work 도구 사용 통합**
   - 요약: 관련성 하·중요도 중 - ChatGPT가 같은 대화에서 질문과 Work 도구 사용을 통합하며 Plus에 순차 확대한다. TV 적용은 확인되지 않았다.
   - 출처: [help.openai.com](https://help.openai.com/en/articles/20001275-agentic-tools-in-chatgpt)

13. **Meta: 미국 AI 안경 이용자에게 Muse 베타 확대**
   - 요약: 관련성 하·중요도 중 - 미국의 지원 Meta AI 안경에 기기 간 대화를 이어갈 수 있는 Muse 초기 베타를 배포하기 시작했다.
   - 출처: [techcrunch.com](https://techcrunch.com/2026/12/16/muse-arrives-on-meta-ai-glasses-in-the-us/)

14. **YouTube: Premium 회원의 TV 앱 동영상 대기열 지원**
   - 요약: 관련성 상·중요도 하 - Premium 가입자가 TV 앱과 리모컨에서 동영상을 대기열에 추가하고 재생 순서를 관리할 수 있게 됐다.
   - 출처: [support.google.com](https://support.google.com/youtube/thread/481533711/new-youtube-premium-features-more-control-and-new-ways-to-watch-across-your-devices?hl=en-AU)

15. **AIsphere: PixVerse V7 영상 생성 모델 출시**
   - 요약: 관련성 하·중요도 중 - 최대 60초 음성·영상 생성 베타와 0.1초 타임스탬프 제어를 제공하는 영상 생성 모델을 출시했다.
   - 출처: [pandaily.com](https://pandaily.com/aisphere-pixverse-v7-video-model-60-second-audio-video-beta)

16. **OpenAI: 초지능 연구에서 인간의 이해와 감독 유지 방침**
   - 요약: 관련성 하·중요도 중 - 초지능 연구에서 인간의 이해와 재귀적 자기 개선에 대한 인간 감독을 유지하겠다는 방침을 발표했다.
   - 출처: [openai.com](https://openai.com/index/preserving-human-understanding/)

17. **Kuaishou: Kling 4.5 Preview 영상 생성 모델 공개**
   - 요약: 관련성 하·중요도 중 - 구독자에게 최대 45초 영상과 음향을 생성하는 프리뷰를 제공하며 TV 직접 지원은 미확인이다.
   - 출처: [www.aitimes.com](https://www.aitimes.com/news/articleView.html?idxno=218475)

18. **Suno: 음악 생성 모델 v6.1과 v6.1 Wild 출시**
   - 요약: 관련성 하·중요도 중 - 유료 구독자용 음악 생성 모델의 보컬과 긴 곡 품질을 개선했으며 TV 지원은 확인되지 않았다.
   - 출처: [www.aitimes.com](https://www.aitimes.com/news/articleView.html?idxno=218478)

19. **Ateme·Lenovo: 저지연 스포츠 영상 전송 협업과 AI 활용 검토**
   - 요약: 관련성 하·중요도 중 - 스포츠 영상의 저지연 전송을 모바일 화면에서 실증하고 AI 활용을 검토하나 TV 적용은 미확인이다.
   - 출처: [www.actusnews.com](https://www.actusnews.com/en/download/ateme/2026/12/08/101708-cp_ateme_lenovo_08122026_fr.pdf)

21. **Apple: 음악·앱스토어 대화형 AI 검색 개발 신호**
   - 요약: 관련성 하·중요도 중 - iOS 베타 코드에서 음악·앱 탐색용 대화형 검색의 개발 신호가 발견됐으며 출시와 TV 적용은 미확정.
   - 출처: [www.macrumors.com](https://www.macrumors.com/2026/12/15/apple-music-app-store-conversational-ai-search/)

22. **Google Cloud: 소매업체의 Gemini 쇼핑 에이전트 활용 사례 공개**
   - 요약: 관련성 하·중요도 중 - 소매 사이트에서 상품 탐색과 비교를 돕는 Gemini 쇼핑 에이전트 사례를 공개했으며 TV 채널 적용은 미확인.
   - 출처: [www.googlecloudpresscorner.com](https://www.googlecloudpresscorner.com/2026-12-15-12-Days-of-Agentic-Shopping-How-Global-Retailers-Use-Google-Clouds-Gemini-for-Customer-Experience-to-Reinvent-the-Holiday-Customer-Journey)

23. **곰앤컴퍼니: 곰플레이어+10 AI 자동 더빙 지원**
   - 요약: 관련성 하·중요도 중 - 18개 언어 AI 자동 더빙을 지원하는 PC 미디어 플레이어 업데이트로, TV 탑재는 확인되지 않음.
   - 출처: [www.gomlab.com](https://www.gomlab.com/gomplayerplus-media-player/help-center/update-note)

24. **LG Electronics: 77형 C6 OLED의 화질 평가와 현지 판매가**
   - 요약: 관련성 상·중요도 하 - 77형 C6 리뷰가 RGB Tandem 패널 화질을 평가하고 당시 영국 약 2799파운드·미국 약 2500달러 소매가를 전했다.
   - 출처: [www.whathifi.com](https://www.whathifi.com/tv-home-cinema/televisions/lg-c6-77-inch-oled77c6)

25. **Meta: Muse 에이전트 Windows 11 전용 앱 제공**
   - 요약: 관련성 하·중요도 중 - Muse가 x64·Arm64 Windows 11 전용 앱으로 확대됐으며 TV 제공은 확인되지 않았다.
   - 출처: [www.windowscentral.com](https://www.windowscentral.com/artificial-intelligence/metas-impressive-muse-ai-is-finally-available-for-windows-11-and-microsoft-should-be-paying-attention)

## 확인했으나 업데이트가 없었던 곳

해당 없음

## 불확실성 및 검증 공백

, [gemini.google](https://gemini.google/release-notes/)
- 접근 제한 — Display Daily, Reuters Technology, Roku official newsroom/developer/support, Sony Press, Sony official newsroom/developer/support, VentureBeat
- 원문 확인 미완료 — AI Times, Amazon Developer / Fire TV / Appstore, Amazon Fire TV official newsroom/developer/support, Android Central, Apple TV official newsroom/developer/support, Ars Technica, Bloomberg Technology, CNET, Cord Cutters News, EE Times, Engadget, FlatpanelsHD, Gizmochina, Google TV Android TV official newsroom/developer/support, Hisense International News, Hisense official newsroom/developer/support, ITV, MacRumors, Panasonic Newsroom Global, Panasonic official newsroom/developer/support, Pandaily, Philips TP Vision official newsroom/developer/support, Roku Blog, TCL Global News, TCL official newsroom/developer/support, TP Vision News Releases, TV Answer Man, TechCrunch, The Verge, Wired Gear, Xiaomi Newsroom, Xiaomi official newsroom/developer/support, ZDNet AI, ZDNet Smart Home, ZDNet TV, ddaily.co.kr Korean product/service news, etnews.com Korean product/service news, zdnet.co.kr Korean product/service news
- 지정 검색에서 원문 URL 미확인 — Apple TV / hardware, Apple TV / security_privacy, ByteDance Doubao consumer capabilities / home / media, Kakao consumer capabilities / home / media, Mediasmart, Naver consumer capabilities / home / media, Provider-neutral image_video_creation, Provider-neutral media_search_recommendation, Salon, Samsung Ads, Sharp / security_privacy, Tencent consumer capabilities / home / media, Tuesday Labs, aitimes.com, appleinsider.com, ar original-language product_market, ar original-language security_privacy, bloomberg.com, cnet.com, ddaily.co.kr Korean product/service news, gizmochina.com, hi original-language security_privacy, id original-language platform_service, id original-language product_market, id original-language security_privacy, it original-language platform_service, it original-language product_market, ko original-language platform_service, reuters.com, theverge.com, tvanswerman.com, venturebeat.com, xAI consumer capabilities / home / media, zdnet.co.kr Korean product/service news, zdnet.com, 인티큐브
- RSS 기간 일부 미확인 — AI Times, Ars Technica, Bloomberg Technology, Cord Cutters News, EE Times, Engadget, Gizmochina, MacRumors, Pandaily, Roku Blog, Roku Developer Blog, TV Answer Man, TechCrunch, The Verge, Wired Gear
