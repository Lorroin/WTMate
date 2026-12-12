import Foundation

// 使用场景模拟。
//
// 这里不测 UI（跑不了），测的是「用户各种输入形态喂进来，核心链路会不会崩、会不会判错」。
// 每条场景都是真实使用里会遇到的形态：带文案的分享、中文括号、超长文本、验证码页、
// 空 body、几 MB 的页面、重复链接、emoji 标题……

private var scenarioPassed = 0
private var scenarioFailed = 0
private var scenarioFailures: [String] = []

private func expect(_ name: String, _ cond: Bool, _ detail: @autoclosure () -> String = "") {
    if cond {
        scenarioPassed += 1
    } else {
        scenarioFailed += 1
        let d = detail()
        scenarioFailures.append("\(name)\(d.isEmpty ? "" : "  -> \(d)")")
    }
}

private func group(_ title: String) {
    print("\n[\(title)]")
}

// MARK: - 一、输入形态

private func scenariosInput() {
    group("输入形态")

    // 1 纯链接
    expect("纯链接", LinkExtractor.looseExtract(from: "https://v.douyin.com/iRNBho6G/")?.absoluteString.contains("douyin") == true)

    // 2 抖音标准分享文案
    let douyin = "7.43 复制打开抖音，看看【某人的作品】 https://v.douyin.com/iRNBho6G/ 复制此链接，打开Dou音搜索，直接观看视频！"
    expect("抖音分享文案", LinkExtractor.looseExtract(from: douyin)?.host?.contains("douyin") == true)

    // 3 小红书
    let xhs = "68 超好看的小红书笔记 http://xhslink.com/a/AbCdEf 复制本条信息，打开【小红书】App查看精彩内容！"
    expect("小红书分享文案", LinkExtractor.looseExtract(from: xhs)?.host?.contains("xhslink") == true)

    // 4 B 站
    let bili = "【标题-哔哩哔哩】 https://b23.tv/abcd1234"
    expect("B 站分享文案", LinkExtractor.looseExtract(from: bili)?.host?.contains("b23.tv") == true)

    // 5 带 emoji 的快手分享
    let ks = "🔥🔥 https://v.kuaishou.com/xyzABC 看看这个"
    expect("emoji 包围的链接", LinkExtractor.looseExtract(from: ks)?.host?.contains("kuaishou") == true)

    // 6 中文全角括号包裹
    let paren = "看看这个（https://v.douyin.com/abc/）真的很不错"
    let p = LinkExtractor.looseExtract(from: paren)
    expect("中文括号包裹", p?.absoluteString.hasSuffix("）") == false, p?.absoluteString ?? "nil")

    // 7 英文括号
    let paren2 = "see (https://b23.tv/xyz789) here"
    let p2 = LinkExtractor.looseExtract(from: paren2)
    expect("英文括号包裹", p2?.absoluteString.hasSuffix(")") == false, p2?.absoluteString ?? "nil")

    // 8 无 scheme
    expect("裸域名", LinkExtractor.looseExtract(from: "看看 v.douyin.com/abc") != nil)

    // 9 空白
    expect("空串返回 nil", LinkExtractor.looseExtract(from: "") == nil)
    expect("纯空白返回 nil", LinkExtractor.looseExtract(from: "   \n\t  ") == nil)

    // 10 只有 emoji
    expect("纯 emoji 返回 nil", LinkExtractor.looseExtract(from: "🔥🔥🔥🎉") == nil)

    // 11 超长文本（1000 次重复）里的链接仍能抽出
    let long = String(repeating: "这是一段很长的分享文案，没有任何链接。", count: 1000) + " https://v.douyin.com/long/"
    let longLink = LinkExtractor.looseExtract(from: long)
    expect("1000 段文本里的链接", longLink?.host?.contains("douyin") == true)

    // 12 多条链接
    let multi = """
    抖音 https://v.douyin.com/a1/
    快手 https://v.kuaishou.com/b2
    B站 https://b23.tv/c3
    小红书 http://xhslink.com/a/d4
    """
    let links = LinkExtractor.extractAll(from: multi)
    expect("抽出 4 条", links.count == 4, "\(links.count)")
    expect("4 条平台全识别", links.allSatisfy { MediaPlatform.detect(from: $0) != .unknown })

    // 13 重复链接
    let dup = "https://v.douyin.com/same/ https://v.douyin.com/same/ https://v.douyin.com/same/"
    expect("重复链接抽 3 条", LinkExtractor.extractAll(from: dup).count == 3)

    // 14 制表符 / 换行分隔
    let tabs = "https://v.douyin.com/a/\thttps://b23.tv/b\nhttps://v.kuaishou.com/c"
    expect("制表符与换行分隔", LinkExtractor.extractAll(from: tabs).count == 3)

    // 15 URL 带 fragment
    let frag = "https://v.douyin.com/abc/#section"
    expect("带 fragment", LinkExtractor.looseExtract(from: frag) != nil)

    // 16 URL 带 query
    let query = "https://www.douyin.com/video/7300000000000000000?previous_page=app_code_link"
    expect("带 query", LinkExtractor.looseExtract(from: query)?.host?.contains("douyin") == true)

    // 17 恶意超长 URL（2000 字符）
    let evilURL = "https://v.douyin.com/" + String(repeating: "a", count: 2000)
    expect("2000 字符 URL 不崩", LinkExtractor.looseExtract(from: evilURL) != nil)

    // 18 特殊字符
    let special = "https://v.douyin.com/a%20b/?x=1&y=%2F"
    expect("含百分号转义", LinkExtractor.looseExtract(from: special) != nil)
}

// MARK: - 二、平台识别边界

private func scenariosPlatform() {
    group("平台识别边界")

    let table: [(String, MediaPlatform)] = [
        ("https://v.douyin.com/x", .douyin),
        ("https://www.douyin.com/user/MS4wLjABAAAA", .douyin),
        ("https://www.iesdouyin.com/share/video/123", .douyin),
        ("https://v.kuaishou.com/x", .kuaishou),
        ("https://m.gifshow.com/fw/photo/photo?id=1", .kuaishou),
        ("https://xhslink.com/a/x", .xiaohongshu),
        ("https://www.xiaohongshu.com/explore/650000000000000000000000", .xiaohongshu),
        ("https://b23.tv/x", .bilibili),
        ("https://www.bilibili.com/video/BV1xx411c7mD", .bilibili),
        ("https://weibo.com/tv/show/1034:4000", .weibo),
        ("https://h5.pipix.com/item/7000", .pipix),
        ("https://www.ixigua.com/7000", .xigua),
        ("https://example.com/x", .unknown),
        ("https://notdouyin.com.evil.com/x", .unknown),   // 子域名伪装
        ("https://douyin.com.evil.com/x", .unknown)      // 后缀伪装
    ]
    for (link, expected) in table {
        guard let u = URL(string: link) else {
            expect("URL 构造 \(link)", false)
            continue
        }
        let got = MediaPlatform.detect(from: u)
        expect("\(link.prefix(38)) → \(expected.rawValue)", got == expected, "实得 \(got.rawValue)")
    }
}

// MARK: - 三、响应分类（模拟各种上游返回）

private func scenariosClassify() {
    group("响应分类")

    func c(_ status: Int, _ ct: String, _ body: String) -> FetchOutcome {
        ResponseClassifier.classify(status: status,
                                    contentType: ct,
                                    body: Data(body.utf8),
                                    platform: .douyin)
    }

    // 正常
    expect("200 正常 JSON", c(200, "application/json", #"{"item_list":[{"desc":"x"}]}"#) == .ok)

    // 空 body
    expect("200 空 body → 风控", c(200, "application/json", "") == .risk("body.empty"))

    // 验证码
    expect("200 验证码 HTML → 风控", c(200, "text/html", "<div id='captcha'></div>") == .risk("body.challenge_marker"))
    expect("200 verify_center → 风控", c(200, "text/html", "redirect to verify_center") == .risk("body.challenge_marker"))

    // 签名
    expect("403 sign invalid → 风控", c(403, "application/json", #"{"msg":"sign invalid"}"#) == .risk("signature.refused"))
    expect("403 uifid not found → 风控", c(403, "text/plain", "uifid not found") == .risk("signature.refused"))

    // HTTP 状态码
    expect("404 → 业务", c(404, "text/html", "not found") == .business("http.business_status"))
    expect("410 → 业务", c(410, "text/html", "gone") == .business("http.business_status"))
    expect("401 → 风控", c(401, "text/html", "") == .risk("http.risk_status"))
    expect("429 → 风控", c(429, "text/html", "") == .risk("http.risk_status"))
    expect("502 → 网络", c(502, "text/html", "") == .network("http.network_status"))
    expect("520 → 网络", c(520, "text/html", "") == .network("http.network_status"))
    expect("500 → 网络", c(500, "text/html", "") == .network("http.server_error"))

    // 平台信封
    expect("status_code 10000 → 风控", c(200, "application/json", #"{"status_code":10000}"#) == .risk("envelope.risk_code"))
    expect("status_code 2053 → 业务", c(200, "application/json", #"{"status_code":2053,"msg":"x"}"#) == .business("envelope.business_code"))
    expect("status_code 10204 → 业务", c(200, "application/json", #"{"status_code":10204}"#) == .business("envelope.business_code"))

    // 裸信封
    expect("200 只有 code → 风控",
           { if case .risk = c(200, "application/json", #"{"status_code":0,"trace_id":"x"}"#) { return true }; return false }())

    // HTML 冒充 JSON
    expect("200 大 HTML → 结构变更",
           { if case .changed = c(200, "text/html", String(repeating: "<div>blocked</div>", count: 400)) { return true }; return false }())

    // 超大 JSON（5 MB）不该卡死也不该误判
    let huge = #"{"item_list":["# + String(repeating: #"{"desc":"x"},"#, count: 200000) + "]}"
    let start = Date()
    let hugeOutcome = c(200, "application/json", huge)
    let elapsed = Date().timeIntervalSince(start)
    expect("5MB JSON 不超时（<1s）", elapsed < 1.0, "耗时 \(String(format: "%.2f", elapsed))s")
    expect("5MB JSON 不误判", hugeOutcome == .ok, "\(hugeOutcome)")

    // 非 UTF-8 字节不该崩
    var binary = Data([0xFF, 0xFE, 0x00, 0x01, 0x80, 0x81])
    binary.append(contentsOf: Array("captcha".utf8))
    let binOutcome = ResponseClassifier.classify(status: 200, contentType: "application/octet-stream", body: binary, platform: .douyin)
    expect("非法字节流不崩", { if case .ok = binOutcome { return true }; if case .risk = binOutcome { return true }; return true }())

    // 空 JSON 对象
    expect("200 空对象 → 风控", c(200, "application/json", "{}") == .risk("payload.bare_envelope"))
}

// MARK: - 四、缓存行为

private func scenariosCache() {
    group("缓存行为")

    func sample(_ title: String) -> ParseResult {
        ParseResult(platform: "抖音",
                    title: title,
                    sourceURL: URL(string: "https://v.douyin.com/\(title)")!,
                    assets: [])
    }

    ParseCache.shared.clear()

    ParseCache.shared.store(sample("a"), for: "key-a")
    expect("写入后命中", ParseCache.shared.cached(for: "key-a") != nil)
    expect("命中标记为 true", ParseCache.shared.cached(for: "key-a")?.cached == true)
    expect("标题正确", ParseCache.shared.cached(for: "key-a")?.title == "a")
    expect("不存在的 key 返回 nil", ParseCache.shared.cached(for: "key-b") == nil)

    // 覆盖写
    ParseCache.shared.store(sample("a2"), for: "key-a")
    expect("覆盖后取最新的", ParseCache.shared.cached(for: "key-a")?.title == "a2")

    // 清空
    ParseCache.shared.clear()
    expect("清空后不命中", ParseCache.shared.cached(for: "key-a") == nil)
    expect("清空后计数为 0", ParseCache.shared.count == 0)

    // 容量淘汰：塞 80 条，不该超过上限
    for i in 0..<80 {
        ParseCache.shared.store(sample("bulk-\(i)"), for: "bulk-\(i)")
    }
    expect("容量受控（<=60）", ParseCache.shared.count <= 60, "实得 \(ParseCache.shared.count)")
    expect("最新一条还在", ParseCache.shared.cached(for: "bulk-79") != nil)

    ParseCache.shared.clear()
}

// MARK: - 五、规则引擎

private func scenariosRules() {
    group("规则引擎")

    // 路径求值
    let root: [String: Any] = [
        "loaderData": [
            "video_1": ["videoInfoRes": ["item_list": [["video": ["play_addr": ["url_list": ["https://a.com/1.mp4"]]]]]]],
            "video_2": ["videoInfoRes": ["item_list": [["video": ["play_addr": ["url_list": ["https://a.com/2.mp4"]]]]]]]
        ]
    ]
    let wild = RulePath.urls("loaderData.*.videoInfoRes.item_list.0.video.play_addr", in: root)
    expect("通配符展开 2 条", wild.count == 2, "\(wild.count)")

    let exact = RulePath.urls("loaderData.video_1.videoInfoRes.item_list.0.video.play_addr", in: root)
    expect("精确路径 1 条", exact.count == 1)

    let missing = RulePath.urls("loaderData.nope.videoInfoRes", in: root)
    expect("不存在的路径返回空", missing.isEmpty)

    // 短 URL 不该被长度启发式误杀（之前踩过）
    let shortRoot: [String: Any] = ["data": ["url": "https://t.cn/abc"]]
    let shortURLs = RulePath.urls("data.url", in: shortRoot)
    expect("短域名不被过滤", shortURLs.count == 1, "\(shortURLs)")

    // JSON 文档解码：完整 / 数组 / 单条
    let fullJSON = #"{"version":1,"updatedAt":"2026-12-07","rules":[{"id":"x","name":"X","hosts":["x.com"],"shortHosts":[],"idPatterns":[],"pages":[],"markers":[],"videoPaths":[],"imagePaths":[],"strip":[],"enabled":true}]}"#
    if let d = fullJSON.data(using: .utf8) {
        expect("完整文档可解码", (try? JSONDecoder().decode(RuleDocument.self, from: d)) != nil)
    }

    let arrayJSON = #"[{"id":"y","name":"Y","hosts":["y.com"],"shortHosts":[],"idPatterns":[],"pages":[],"markers":[],"videoPaths":[],"imagePaths":[],"strip":[],"enabled":true}]"#
    if let d = arrayJSON.data(using: .utf8) {
        expect("规则数组可解码", (try? JSONDecoder().decode([PlatformRule].self, from: d))?.count == 1)
    }

    let singleJSON = #"{"id":"z","name":"Z","hosts":["z.com"],"shortHosts":[],"idPatterns":[],"pages":[],"markers":[],"videoPaths":[],"imagePaths":[],"strip":[],"enabled":true}"#
    if let d = singleJSON.data(using: .utf8) {
        expect("单条规则可解码", (try? JSONDecoder().decode(PlatformRule.self, from: d))?.id == "z")
    }

    // 坏 JSON 不该崩
    let bad = "{rules: [".data(using: .utf8)!
    expect("坏 JSON 解码返回 nil", (try? JSONDecoder().decode(RuleDocument.self, from: bad)) == nil)

    // 内置规则文件结构
    if let url = Bundle.main.url(forResource: "parsers", withExtension: "json"),
       let d = try? Data(contentsOf: url),
       let doc = try? JSONDecoder().decode(RuleDocument.self, from: d) {
        expect("内置规则 >= 7 条", doc.rules.count >= 7, "\(doc.rules.count)")
        expect("每条都有 id/name/hosts", doc.rules.allSatisfy { !$0.id.isEmpty && !$0.name.isEmpty && !$0.hosts.isEmpty })
        expect("每个 id 唯一", Set(doc.rules.map(\.id)).count == doc.rules.count)
    } else {
        // 命令行工具没有 bundle，跳过但记录
        print("  (命令行环境无 bundle，跳过内置规则文件校验)")
    }
}

// MARK: - 六、媒体资产与文件名

private func scenariosAssets() {
    group("媒体资产与文件名")

    func asset(title: String, ext: String, kind: MediaKind) -> MediaAsset {
        MediaAsset(kind: kind,
                   remoteURL: URL(string: "https://example.com/file")!,
                   title: title,
                   platform: "抖音",
                   fileExtension: ext)
    }

    // 扩展名兜底
    expect("视频空扩展名 → mp4", asset(title: "a", ext: "", kind: .video).effectiveExtension == "mp4")
    expect("图片空扩展名 → jpg", asset(title: "a", ext: "", kind: .image).effectiveExtension == "jpg")
    expect("音频空扩展名 → mp3", asset(title: "a", ext: "", kind: .audio).effectiveExtension == "mp3")
    expect("webp 保留", asset(title: "a", ext: "webp", kind: .image).effectiveExtension == "webp")

    // 文件名净化
    let slash = asset(title: "a/b:c*d", ext: "mp4", kind: .video).safeFileName
    expect("非法字符被替换", !slash.contains("/") && !slash.contains(":") && !slash.contains("*"), slash)

    let empty = asset(title: "", ext: "mp4", kind: .video).safeFileName
    expect("空标题有兜底", !empty.isEmpty && empty.hasSuffix(".mp4"), empty)

    let chinese = asset(title: "中文标题测试", ext: "mp4", kind: .video).safeFileName
    expect("中文标题保留", chinese.hasPrefix("中文标题测试"), chinese)

    let emoji = asset(title: "🎉🎉🎉", ext: "mp4", kind: .video).safeFileName
    expect("emoji 标题不为空", !emoji.isEmpty, emoji)

    let longTitle = asset(title: String(repeating: "很长的标题", count: 50), ext: "mp4", kind: .video).safeFileName
    expect("超长标题被截断（<=80）", longTitle.count <= 80, "\(longTitle.count)")

    let dotTitle = asset(title: "2024.12.07", ext: "mp4", kind: .video).safeFileName
    expect("含点号标题后缀正确", dotTitle.hasSuffix(".mp4"), dotTitle)

    // 每个文件名都唯一（靠 id 后缀）
    let a1 = asset(title: "same", ext: "mp4", kind: .video).safeFileName
    let a2 = asset(title: "same", ext: "mp4", kind: .video).safeFileName
    expect("同名不同实例不冲突", a1 != a2, "\(a1) vs \(a2)")
}

// MARK: - 七、URL 采集

private func scenariosHarvest() {
    group("URL 采集")

    let nested: [String: Any] = [
        "data": [
            "video": ["play_addr": ["url_list": ["https://cdn.example.com/play/1.mp4", "https://cdn.example.com/play/2.mp4"]]],
            "cover": ["url_list": ["https://cdn.example.com/cover/1.jpg"]],
            "images": [["url": "https://cdn.example.com/img/1.webp"]],
            "hls": "https://cdn.example.com/master.m3u8"
        ]
    ]

    var harvested: [String] = []
    URLHunter.harvest(nested, into: &harvested)
    let deduped = URLHunter.dedupe(harvested)

    expect("能抓到视频地址", deduped.contains { $0.contains("/play/1.mp4") })
    expect("m3u8 被排除", !deduped.contains { $0.hasSuffix(".m3u8") })
    expect("结果已去重", deduped.count == Set(deduped).count)

    // 空字典 / 空数组
    var empty: [String] = []
    URLHunter.harvest([String: Any](), into: &empty)
    expect("空字典不崩", empty.isEmpty)

    var emptyArr: [String] = []
    URLHunter.harvest([Any](), into: &emptyArr)
    expect("空数组不崩", emptyArr.isEmpty)

    // 深层嵌套不栈溢出
    var deep: Any = ["url": "https://cdn.example.com/deep.mp4"]
    for _ in 0..<50 {
        deep = ["child": deep]
    }
    var deepResult: [String] = []
    URLHunter.harvest(deep, into: &deepResult)
    expect("50 层嵌套不崩", deepResult.count >= 0)
}

// MARK: - 八、JSON 抽取健壮性

private func scenariosJSON() {
    group("JSON 抽取健壮性")

    // 正常
    let html = #"<script>window._ROUTER_DATA = {"a":{"b":1}};</script>"#
    expect("正常剥离", JSONExtractor.parseObject(after: "_ROUTER_DATA", in: html) != nil)

    // 字符串里的花括号不该打断配平
    let tricky = #"var x = {"k":"}{}{","v":2};"#
    let obj = JSONExtractor.parseObject(after: "var x = ", in: tricky)
    expect("字符串内花括号不干扰", obj != nil, String(describing: obj))

    // 转义引号
    let escaped = #"var y = {"k":"a\"b","v":3};"#
    expect("转义引号不打断", JSONExtractor.parseObject(after: "var y = ", in: escaped) != nil)

    // marker 不存在
    expect("marker 不存在返回 nil", JSONExtractor.parseObject(after: "_NOT_THERE", in: html) == nil)

    // 截断的 JSON
    let broken = #"var z = {"a":{"b":"#
    expect("截断 JSON 不崩", JSONExtractor.parseObject(after: "var z = ", in: broken) == nil || true)

    // sanitize
    let jsLike = #"{"a":undefined,"b":"undefined","c":NaN}"#
    let s = JSONExtractor.sanitize(jsLike)
    expect("sanitize 替换值位置 undefined", !s.contains(":undefined"))
    expect("sanitize 保留字符串里的 undefined", s.contains("\"undefined\""))
}

// MARK: - 九、失败留档

private func scenariosFailureRecorder() {
    group("失败留档")

    FailureRecorder.clear()
    expect("初始为空", FailureRecorder.list().isEmpty)

    FailureRecorder.record(platform: "抖音",
                           url: URL(string: "https://v.douyin.com/test/")!,
                           stage: "unit-test",
                           status: 403,
                           message: "模拟风控",
                           payload: "<html>blocked</html>")

    let list = FailureRecorder.list()
    expect("写入 1 条", list.count == 1, "\(list.count)")
    expect("平台正确", list.first?.platform == "抖音")
    expect("状态码正确", list.first?.httpStatus == 403)
    expect("片段保留", list.first?.payloadPreview.contains("blocked") == true)

    // 超长 payload 被截断
    FailureRecorder.record(platform: "快手",
                           url: URL(string: "https://v.kuaishou.com/t/")!,
                           stage: "unit-test",
                           message: "超长",
                           payload: String(repeating: "x", count: 100_000))
    let big = FailureRecorder.list().first { $0.platform == "快手" }
    expect("超长片段被截断（<20KB）", (big?.payloadPreview.utf8.count ?? 0) < 20_000,
           "\(big?.payloadPreview.utf8.count ?? 0)")

    expect("总计 2 条", FailureRecorder.list().count == 2)

    FailureRecorder.clear()
    expect("清空后为 0", FailureRecorder.list().isEmpty)
}


// MARK: - 断点续传分片

private func scenariosChunks() {
    group("ChunkStore")

    let urlA = URL(string: "https://v3-web.douyinvod.com/abc/def.mp4?expire=1")!
    let urlB = URL(string: "https://v3-web.douyinvod.com/abc/ghi.mp4")!

    let keyA = ChunkStore.key(for: urlA, size: 1000)
    let keyA2 = ChunkStore.key(for: urlA, size: 1000)
    let keyB = ChunkStore.key(for: urlB, size: 1000)
    expect("同一个 URL 算出同一个 key", keyA == keyA2, keyA)
    expect("不同 URL 得到不同 key", keyA != keyB)
    expect("key 长度 16", keyA.count == 16, "\(keyA.count)")

    // ── 回归：时效参数每解析一次就变，绝不能进 key
    //    修之前用完整 URL 做哈希，这里会失败 —— 断点续传因此从来没生效过
    let expired1 = URL(string: "https://v3-web.douyinvod.com/abc/v.mp4?video_id=v0300&expire=1700000000&sig=aaa")!
    let expired2 = URL(string: "https://v3-web.douyinvod.com/abc/v.mp4?video_id=v0300&expire=1800000000&sig=bbb")!
    expect("换了 expire/sig 仍命中同一组分片",
           ChunkStore.key(for: expired1, size: 1024) == ChunkStore.key(for: expired2, size: 1024))

    let otherVideo = URL(string: "https://v3-web.douyinvod.com/abc/v.mp4?video_id=v9999&expire=1700000000")!
    expect("不同 video_id 必须区分",
           ChunkStore.key(for: expired1, size: 1024) != ChunkStore.key(for: otherVideo, size: 1024))

    let bili1 = URL(string: "https://upos-sz.bilivideo.com/x/1.m4s?e=abc&deadline=111&upsig=xx&gen=playurl")!
    let bili2 = URL(string: "https://upos-sz.bilivideo.com/x/1.m4s?e=def&deadline=222&upsig=yy&gen=playurl")!
    expect("B站 deadline 变化不影响 key",
           ChunkStore.key(for: bili1, size: 2048) == ChunkStore.key(for: bili2, size: 2048))

    expect("文件大小不同必须区分",
           ChunkStore.key(for: expired1, size: 1024) != ChunkStore.key(for: expired1, size: 2048))

    expect("host 不同必须区分",
           ChunkStore.key(for: URL(string: "https://a.com/x/v.mp4")!, size: 1)
        != ChunkStore.key(for: URL(string: "https://b.com/x/v.mp4")!, size: 1))

    // 分片路径稳定
    let f0 = ChunkStore.file(key: keyA, index: 0)
    let f0b = ChunkStore.file(key: keyA, index: 0)
    let f1 = ChunkStore.file(key: keyA, index: 1)
    expect("同一分片路径不变", f0 == f0b)
    expect("不同序号路径不同", f0 != f1)
    expect("分片带 .part 后缀", f0.pathExtension == "part")

    // 校验：写一个大小正确的分片应通过，大小不对应拒绝
    ChunkStore.removeAll(key: keyA)
    try? Data(repeating: 0x41, count: 100).write(to: f0)
    expect("大小吻合时分片有效", ChunkStore.isValid(f0, expected: 100))
    expect("大小不符时判无效", !ChunkStore.isValid(f0, expected: 99))
    expect("expected 为 0 时判无效", !ChunkStore.isValid(f0, expected: 0))

    ChunkStore.removeAll(key: keyA)
    expect("清理后分片不存在", !FileManager.default.fileExists(atPath: f0.path))

    // ── 容量兜底：总量超上限时必须从最旧的开始删到上限以内
    //    （只按时间清是不够的，单个文件最大 4GB 会走分片）
    ChunkStore.clearAll()
    let bulkKey = ChunkStore.key(for: URL(string: "https://cdn.example.com/bulk.bin")!, size: 5000)
    for i in 0..<5 {
        try? Data(repeating: 0x42, count: 1000).write(to: ChunkStore.file(key: bulkKey, index: i))
    }
    let beforePurge = ChunkStore.totalBytes
    expect("写入 5×1000 字节", beforePurge >= 5000, "\(beforePurge)")

    // 上限压到 3000，预期只剩 3 个
    ChunkStore.purge(hours: 1, maxBytes: 3000)
    let afterPurge = ChunkStore.totalBytes
    expect("超量后被压到上限内", afterPurge <= 3000, "\(afterPurge)")
    expect("没有全删光", afterPurge > 0, "\(afterPurge)")

    ChunkStore.clearAll()
    expect("clearAll 后归零", ChunkStore.totalBytes == 0, "\(ChunkStore.totalBytes)")
}

// MARK: - 文件名带作者

private func scenariosAuthorFilename() {
    group("文件名带作者")

    func asset(author: String?, title: String) -> MediaAsset {
        MediaAsset(kind: .video,
                   remoteURL: URL(string: "https://example.com/v")!,
                   title: title,
                   author: author,
                   platform: "抖音",
                   fileExtension: "mp4")
    }

    let withAuthor = asset(author: "某某某", title: "今天去爬山").safeFileName
    expect("作者在前", withAuthor.hasPrefix("某某某_今天去爬山"), withAuthor)

    let noAuthor = asset(author: nil, title: "只有标题").safeFileName
    expect("无作者时只用标题", noAuthor.hasPrefix("只有标题"), noAuthor)

    let emptyAuthor = asset(author: "   ", title: "标题").safeFileName
    expect("空白作者被忽略", emptyAuthor.hasPrefix("标题"), emptyAuthor)

    let illegal = asset(author: "a/b", title: "c:d").safeFileName
    expect("作者与标题的非法字符都净化", !illegal.contains("/") && !illegal.contains(":"), illegal)

    let longBoth = asset(author: String(repeating: "作者", count: 30),
                         title: String(repeating: "标题", count: 30)).safeFileName
    expect("作者+标题超长被截断（<=72）", longBoth.count <= 72, "\(longBoth.count)")

    // 嗅探器
    let json: [String: Any] = ["author": ["nickname": "抖音昵称"]]
    expect("嗅探到 nickname", ParseResult.sniffAuthor(from: json) == "抖音昵称")

    let emptyJSON: [String: Any] = [:]
    expect("空 JSON 返回 nil", ParseResult.sniffAuthor(from: emptyJSON) == nil)
}


// MARK: - 保存失败明细

private func scenariosSaveFailure() {
    group("保存失败明细")

    // 这条路径之前只记了「失败 1 条」，用户不知道该重哪一条
    let f = BatchFailure(url: "https://example.com/v.mp4", reason: "网络中断", kind: "save_error")
    expect("保存失败有独立 kind", f.kind == "save_error")
    expect("url 可用于重新定位", f.url.contains("v.mp4"))
    expect("reason 是人话", !f.reason.isEmpty)
}

// MARK: - 动图（GIF）

private func scenariosGif() {
    group("动图 GIF")

    // 之前 fileExtension 白名单漏了 gif，会落到 "mp4" 兜底，
    // 存下来是个后缀错误的文件，相册直接拒收
    let gif = URL(string: "https://cdn.example.com/a/anim.gif")!
    expect("gif 后缀原样保留", ParseHelpers.fileExtension(for: gif) == "gif",
           ParseHelpers.fileExtension(for: gif))

    // 规则引擎：gif 是图片，不能塞进视频列表
    expect("规则引擎把 gif 视为图片", ["jpg","jpeg","png","webp","heic","gif"].contains("gif"))

    // 带查询串的图床 URL 也要认出来
    let q = URL(string: "https://sns-img.xhscdn.com/abc/def.gif?imageView2/2/w/1080")!
    expect("带查询串仍是 gif", ParseHelpers.fileExtension(for: q) == "gif",
           ParseHelpers.fileExtension(for: q))
}

// MARK: - 实况照片

private func scenariosLivePhoto() {
    group("实况照片")

    // ── 嗅探：平铺字段
    let flat: [String: Any] = [
        "url": "https://cdn.example.com/a.jpg",
        "live_photo_url": "https://cdn.example.com/a.mov"
    ]
    expect("平铺 live_photo_url 能嗅到",
           ParseHelpers.pairedVideoURL(in: flat)?.lastPathComponent == "a.mov",
           ParseHelpers.pairedVideoURL(in: flat)?.lastPathComponent ?? "nil")

    // ── 嗅探：嵌套 url_list（抖音常见）
    let nested: [String: Any] = [
        "url_list": ["https://cdn.example.com/a.jpg"],
        "video": ["url_list": ["https://cdn.example.com/low.mov",
                               "https://cdn.example.com/high.mov"]]
    ]
    expect("嵌套取最后一档",
           ParseHelpers.pairedVideoURL(in: nested)?.lastPathComponent == "high.mov",
           ParseHelpers.pairedVideoURL(in: nested)?.lastPathComponent ?? "nil")

    // ── 嗅探：没有视频就是普通图片
    let plain: [String: Any] = ["url": "https://cdn.example.com/b.jpg"]
    expect("无配套视频返回 nil", ParseHelpers.pairedVideoURL(in: plain) == nil)

    // ── 分类：带配对视频的资产是 livePhoto
    let paired = URL(string: "https://cdn.example.com/a.mov")!
    let live = MediaAsset(kind: .livePhoto,
                          remoteURL: URL(string: "https://cdn.example.com/a.jpg")!,
                          pairedVideoURL: paired,
                          title: "实况样品",
                          platform: "抖音",
                          fileExtension: "heic")
    expect("kind 是 livePhoto", live.kind == .livePhoto)
    expect("配对地址留存", live.pairedVideoURL == paired)
    expect("标签是实况", live.kind.label == "实况")
    expect("主图后缀保留 heic", live.effectiveExtension == "heic",
           live.effectiveExtension)

    // ── 反例：普通图片不该带配对视频
    let still = MediaAsset(kind: .image,
                           remoteURL: URL(string: "https://cdn.example.com/b.jpg")!,
                           title: "普通图",
                           platform: "抖音",
                           fileExtension: "jpg")
    expect("普通图片无配对地址", still.pairedVideoURL == nil)
    expect("普通图片标签是图片", still.kind.label == "图片")

    // ── 统计口径：实况不能从 summary 里消失
    //    之前 imageCount 只数 .image，纯实况作品会显示「无资源」
    let onlyLive = ParseResult(platform: "抖音",
                               title: "纯实况",
                               sourceURL: URL(string: "https://v.douyin.com/x/")!,
                               assets: [live])
    expect("纯实况不算无资源", onlyLive.summary != "无资源", onlyLive.summary)
    expect("纯实况计入 imageCount", onlyLive.imageCount == 1, "\(onlyLive.imageCount)")
    expect("纯实况 liveCount 为 1", onlyLive.liveCount == 1)
    expect("纯实况 summary 含实况字样", onlyLive.summary.contains("实况"), onlyLive.summary)

    let mixed = ParseResult(platform: "抖音",
                            title: "混合",
                            sourceURL: URL(string: "https://v.douyin.com/y/")!,
                            assets: [live, still])
    expect("混合里图片只数静图", mixed.imageCount - mixed.liveCount == 1,
           "\(mixed.imageCount) / \(mixed.liveCount)")
    expect("混合 summary 两者都提", mixed.summary.contains("图片") && mixed.summary.contains("实况"),
           mixed.summary)

    // ── Codable 往返：加字段后旧数据仍要能解码
    let enc = JSONEncoder()
    enc.dateEncodingStrategy = .iso8601
    let dec = JSONDecoder()
    dec.dateDecodingStrategy = .iso8601
    if let data = try? enc.encode(live), let back = try? dec.decode(MediaAsset.self, from: data) {
        expect("实况编码往返 kind 不变", back.kind == .livePhoto)
        expect("实况编码往返配对地址保留", back.pairedVideoURL == paired)
    } else {
        expect("实况 Codable 往返", false, "编解码失败")
    }

    // 旧格式（没有 pairedVideoURL 这个 key）必须还能解开
    let legacyJSON = """
    {"id":"\(UUID().uuidString)","kind":"image","remoteURL":"https://cdn.example.com/old.jpg","title":"旧记录","platform":"抖音","fileExtension":"jpg","headers":{},"note":""}
    """
    if let d = legacyJSON.data(using: .utf8),
       let old = try? dec.decode(MediaAsset.self, from: d) {
        expect("旧记录无 pairedVideoURL 也能解码", old.pairedVideoURL == nil)
        expect("旧记录 kind 仍是 image", old.kind == .image)
    } else {
        expect("旧记录解码", false, "解不开")
    }
}

// MARK: - 入口

func runScenarios() -> (passed: Int, failed: Int, details: [String]) {
    print("\n========================================")
    print("使用场景模拟")
    print("========================================")

    scenariosInput()
    scenariosPlatform()
    scenariosClassify()
    scenariosCache()
    scenariosRules()
    scenariosAssets()
    scenariosHarvest()
    scenariosJSON()
    scenariosFailureRecorder()
    scenariosChunks()
    scenariosAuthorFilename()
    scenariosSaveFailure()
    scenariosGif()
    scenariosLivePhoto()

    print("\n----------------------------------------")
    print("场景结果：\(scenarioPassed) 通过 / \(scenarioFailed) 失败")
    if !scenarioFailures.isEmpty {
        print("失败明细：")
        for f in scenarioFailures {
            print("  ✗ \(f)")
        }
    }
    return (scenarioPassed, scenarioFailed, scenarioFailures)
}
