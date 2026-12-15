# Concrete minimum queries. Subjects/IDs are labels, never search instructions.
function Get-RequiredDiscoveryQueries {
    param($Check)
    $id=$Check.id; $queries=@()
    $topics=@{
        hardware='smart TV OLED Mini LED projector monitor announcement'
        platform_ux_apps='TV OS home screen app developer SDK update'
        new_entrant_oem_os='smart TV new brand independent operating system OEM licensing partnership'
        advertising_commerce='CTV television shoppable advertising commerce platform'
        gaming_media_smart_home='TV cloud gaming streaming Matter smart home update'
        panel_soc_standards='TV display panel chipset HDMI HbbTV ATSC certification'
        privacy_tracking='smart TV ACR tracking data collection privacy investigation'
        microphone_network='smart TV microphone standby audio recording network scanning'
        vulnerability_remediation='smart TV vulnerability security research patch vendor response'
        memory_personalization='consumer AI assistant memory preferences personalization update'
        voice_vision_translation='AI assistant voice vision real time translation dubbing'
        image_video_creation='consumer AI image video generation editing launch'
        media_search_recommendation='AI media video music search recommendation consumer'
        agent_actions='consumer AI agent shopping smart home actions'
        on_device='consumer on-device edge AI assistant device launch'
        accessibility_family='AI accessibility family child parental controls assistant'
        shopping_home='AI shopping payments smart home assistant launch'
    }
    if($id -match '^brand_(.+)_(hardware|platform_ux_developer|security_privacy)$') {
        $brand=($Check.subject -split ' / ')[0]
        $term=@{hardware='(TV OR OLED OR "Mini LED" OR projector OR monitor)';platform_ux_developer='TV (OS OR "home screen" OR developer OR SDK OR advertising OR AI) update';security_privacy='TV (privacy OR ACR OR microphone OR vulnerability) investigation'}[$Matches[2]]
        $queries=@("$brand $term")
    } elseif($id -match '^(?:consumer_)?topic_(.+)$') {
        if(-not $topics.ContainsKey($Matches[1])) { throw "Missing topic query: $id" }
        $queries=@($topics[$Matches[1]])
    } elseif($id -match '^consumer_') {
        $provider=($Check.subject -split ' consumer capabilities')[0]
        $queries=@("$provider assistant voice memory media smart home consumer update")
        $native=@{consumer_baidu='百度 文心 助手 语音 记忆 智能家居';consumer_alibaba_qwen='阿里 通义 千问 助手 视频 购物 记忆';consumer_bytedance_doubao='字节 豆包 助手 语音 视频 智能家居';consumer_tencent='腾讯 元宝 助手 语音 视频 记忆';consumer_naver='네이버 클로바 AI 음성 개인화 스마트홈 업데이트';consumer_kakao='카카오 카나나 AI 음성 기억 개인화 업데이트'}
        if($native.ContainsKey($id)) { $queries+=@($native[$id]) }
    } elseif($id -match '^language_(.+)_(product_market|platform_service|security_privacy)$') {
        $lang=$Matches[1]; $topic=$Matches[2]
        # Product/platform discovery is separate from three privacy investigation families.
        $terms=@{
            en=@('smart TV projector monitor launch partnership','TV OS streaming AI assistant update','smart TV privacy data collection','TV microphone recording standby','TV security vulnerability research')
            'en-IN'=@('India smart TV projector launch partnership','India TV OS streaming AI assistant update','India smart TV privacy data collection','India TV microphone recording','India TV security vulnerability')
            ko=@('TV 모니터 프로젝터 신제품 출시 제휴','TV 운영체제 스트리밍 AI 서비스 업데이트','TV 개인정보 수집 ACR 조사','TV 도청 마이크 대기 녹음','TV 보안 취약점 연구')
            'zh-CN'=@('电视 显示器 投影仪 新品 发布 合作','电视 操作系统 流媒体 人工智能 助手 更新','智能电视 隐私 数据收集','电视 麦克风 监听 待机','电视 安全漏洞 研究')
            'zh-TW'=@('電視 顯示器 投影機 新品 發表 合作','電視 作業系統 串流 AI 助理 更新','智慧電視 隱私 資料蒐集','電視 麥克風 監聽','電視 安全漏洞 研究')
            ja=@('テレビ モニター プロジェクター 新製品 発表 提携','テレビ OS 動画配信 AI アシスタント 更新','テレビ 個人情報 収集','テレビ マイク 盗聴','テレビ 脆弱性 調査')
            hi=@('भारत स्मार्ट टीवी प्रोजेक्टर नया लॉन्च साझेदारी','स्मार्ट टीवी ऑपरेटिंग सिस्टम एआई सहायक अपडेट','स्मार्ट टीवी गोपनीयता डेटा संग्रह','टीवी माइक्रोफोन रिकॉर्डिंग','स्मार्ट टीवी सुरक्षा कमजोरी')
            'pt-BR'=@('Brasil smart TV projetor monitor lançamento parceria','televisão sistema operacional streaming assistente IA atualização','smart TV privacidade coleta dados','televisão microfone gravação','smart TV vulnerabilidade segurança')
            es=@('televisor proyector monitor lanzamiento alianza Latinoamérica','televisor sistema operativo streaming asistente IA actualización','televisor privacidad recopilación datos','televisor micrófono grabación','televisor vulnerabilidad seguridad')
            de=@('Fernseher Projektor Monitor Neuheit Einführung Partnerschaft','Fernseher Betriebssystem Streaming KI Assistent Update','Smart TV Datenschutz Datensammlung','Fernseher Mikrofon Aufnahme Standby','Smart TV Sicherheitslücke Untersuchung')
            fr=@('téléviseur projecteur moniteur lancement partenariat','téléviseur système exploitation streaming assistant IA mise à jour','téléviseur confidentialité collecte données','téléviseur microphone enregistrement veille','téléviseur vulnérabilité sécurité')
            it=@('televisore proiettore monitor lancio collaborazione','televisore sistema operativo streaming assistente IA aggiornamento','smart TV privacy raccolta dati','televisore microfono registrazione','smart TV vulnerabilità sicurezza')
            tr=@('televizyon projektör monitör yeni tanıtım ortaklık','televizyon işletim sistemi yapay zeka asistan güncelleme','akıllı televizyon gizlilik veri toplama','televizyon mikrofon kayıt','akıllı televizyon güvenlik açığı')
            id=@('televisi proyektor monitor peluncuran kemitraan','televisi sistem operasi streaming asisten AI pembaruan','smart TV privasi pengumpulan data','televisi mikrofon rekaman','smart TV kerentanan keamanan')
            vi=@('tivi máy chiếu màn hình ra mắt hợp tác','tivi hệ điều hành trợ lý AI cập nhật','tivi quyền riêng tư thu thập dữ liệu','tivi micro ghi âm','tivi lỗ hổng bảo mật')
            th=@('ทีวี โปรเจคเตอร์ จอมอนิเตอร์ เปิดตัว พันธมิตร','ทีวี ระบบปฏิบัติการ ผู้ช่วย AI อัปเดต','ทีวี ความเป็นส่วนตัว เก็บข้อมูล','ทีวี ไมโครโฟน บันทึกเสียง','ทีวี ช่องโหว่ ความปลอดภัย')
            ar=@('تلفزيون جهاز عرض شاشة إطلاق شراكة','تلفزيون نظام تشغيل مساعد ذكاء اصطناعي تحديث','تلفزيون خصوصية جمع بيانات','تلفزيون ميكروفون تسجيل صوت','تلفزيون ثغرة أمنية')
        }
        if(-not $terms.ContainsKey($lang)) { throw "Missing original language query: $lang" }
        $indices=switch($topic){product_market{@(0)} platform_service{@(1)} security_privacy{@(2,3,4)}}
        $queries=@($indices | ForEach-Object { $terms[$lang][$_] })
    } elseif($id -match '^regulation_(EU|US|KR|UK|CN)_(T[1-5])$') {
        $region=$Matches[1];$theme=$Matches[2]
        $english=@{T1='generative AI transparency watermark synthetic content copyright regulation';T2='recommendation algorithm profiling targeted advertising children privacy enforcement';T3='voice assistant biometric AI agent interoperability accessibility regulation';T4='on-device AI connected product cybersecurity vulnerability reporting safety regulation';T5='smart TV AI terminal standard certification conformity assessment effective date'}
        $regions=@{EU='European Commission EU';US='United States FTC FCC California Colorado Texas';UK='United Kingdom ICO DSIT';KR='대한민국';CN='中国'}
        $queries=@("$($regions[$region]) $($english[$theme])")
        if($region -eq 'CN') {
            $chinese=@{T1='中国 生成式人工智能 生成内容 内容标识 水印 著作权 规定';T2='中国 算法推荐 用户画像 定向广告 个人信息保护 未成年人 监管';T3='中国 语音助手 生物识别 人工智能体 互操作 无障碍 规定';T4='中国 端侧人工智能 网络安全 产品责任 联网产品 漏洞报告';T5='中国 智能电视 人工智能终端 智能化分级 国家标准 认证 发布 实施'}
            $queries=@($chinese[$theme])
        } elseif($region -eq 'KR') {
            $korean=@{T1='한국 생성형 AI 투명성 표시 워터마크 저작권 법 시행';T2='개인정보보호위원회 추천 알고리즘 맞춤형 광고 아동 개인정보 처분';T3='한국 음성인식 생체정보 AI 에이전트 접근성 상호운용 정책';T4='한국 온디바이스 AI 연결제품 보안 취약점 신고 안전 인증';T5='한국 AI TV 지능형 단말 표준 인증 적합성평가 시행'}
            $queries=@($korean[$theme])
        }
    } elseif($id -match '^regulation_tier2_(.+)$') {
        $regional=@{
            India=@('India MeitY artificial intelligence data protection children guidance notification')
            Brazil=@('Brasil ANPD inteligência artificial proteção dados crianças regulamentação fiscalização')
            Japan=@('日本 人工知能 個人情報 保護 子ども ガイドライン 法 改正')
            Canada=@('Canada artificial intelligence privacy children commissioner regulation enforcement')
            Australia=@('Australia OAIC eSafety artificial intelligence privacy children regulation guidance')
            Middle_East=@('UAE Saudi Arabia artificial intelligence privacy regulation guidance','الإمارات السعودية الذكاء الاصطناعي حماية البيانات قانون')
            Southeast_Asia=@('Singapore Indonesia Malaysia Thailand Vietnam Philippines AI privacy children regulation guidance')
            other_selling_markets=@('Mexico South Africa Turkey artificial intelligence privacy children law enforcement')
        }
        $queries=@($regional[$Matches[1]])
    } elseif($id -like 'media_site_*'){
        $queries=@("site:$($Check.subject) TV smart TV platform display streaming AI announcement")
        if($Check.subject -eq 'appleinsider.com'){$queries+=@('site:appleinsider.com smart TV privacy security microphone ACR')}
    } elseif($id -match '^ko_media_') { $queries=@("site:$(([uri]$Check.source_urls[0]).Host) TV 모니터 프로젝터 AI 서비스 출시 업데이트") }
    elseif($id -eq 'ko_tv_commerce') { $queries=@('TV CTV 광고 쇼핑 커머스 결제 제휴 출시') }
    elseif($id -eq 'en_tv_commerce') { $queries=@('TV CTV advertising shoppable commerce payment partnership launch') }
    elseif($id -eq 'official_samsung_ads') { $queries=@('site:samsungads.com TV advertising commerce announcement') }
    elseif($id -eq 'official_amazon_ads') { $queries=@('site:advertising.amazon.com Fire TV streaming ads commerce announcement') }
    elseif($id -match '^tracked_') {
        $queries=@("$($Check.subject) TV platform OS AI partnership update")
        if(-not @($Check.source_urls).Count){
            $queries+="$($Check.subject) official website press releases smart TV news"
        }
    }
    elseif($id -match '^event_') { $queries=@("$($Check.subject -replace 'exhibitors, local language, brand-neutral announcements','') TV display projector launch exhibitors") }
    else { throw "No concrete search query mapping: $id" }
    $span=$Check.window -split '~'
    $after=(ConvertFrom-Kst $span[0]).AddDays(-1).ToString('yyyy-MM-dd')
    $before=(ConvertFrom-Kst $span[1]).AddDays(1).ToString('yyyy-MM-dd')
    foreach($query in $queries) {
        if([string]::IsNullOrWhiteSpace($query)) { throw "Empty concrete query: $id" }
        "$query after:$after before:$before"
    }
}
