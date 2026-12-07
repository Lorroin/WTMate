import Foundation

// 冒烟测试：只跑纯逻辑，不联网。
//
// 这一层的价值是——改代码后能立刻知道「链接识别 / ID 提取 / JSON 抽取 /
// 递归找地址 / 规则路径求值」有没有被改坏。
// 联网解析交给 App 实测，CI 里不做断言（平台链接会过期，断言必红）。

var failures = 0
var passed = 0

func check(_ name: String, _ cond: Bool, detail: @autoclosure () -> String = "") {
    if cond {
        passed += 1
        print("  ok    \(name)")
    } else {
        failures += 1
        let d = detail()
        print("  FAIL  \(name)\(d.isEmpty ? "" : "  -> \(d)")")
    }
}

func section(_ title: String) {
    print("\n[\(title)]")
}

// MARK: - 链接识别

section("LinkExtractor")

let douyinShare = "7.43 复制打开抖音，看看【某某】的作品 https://v.douyin.com/iRNBho6G/ 复制此链接，打开Dou音搜索"
check("从抖音文案抽链接", LinkExtractor.looseExtract(from: douyinShare)?.absoluteString.contains("v.douyin.com") == true,
      detail: String(describing: LinkExtractor.looseExtract(from: douyinShare)))

let xhsShare = "68 小红书的笔记太绝了 http://xhslink.com/a/AbCdEf 复制本条信息"
check("从小红书文案抽链接", LinkExtractor.looseExtract(from: xhsShare)?.absoluteString.contains("xhslink.com") == true)

let biliShare = "【某某的视频-哔哩哔哩】 https://b23.tv/abcd1234"
check("从 B 站文案抽链接", LinkExtractor.looseExtract(from: biliShare)?.absoluteString.contains("b23.tv") == true)

check("裸域名也能识别", LinkExtractor.looseExtract(from: "看看这个 v.douyin.com/abc") != nil)
check("无链接返回 nil", LinkExtractor.looseExtract(from: "今天天气不错") == nil)

// MARK: - 平台识别

section("MediaPlatform.detect")

let cases: [(String, MediaPlatform)] = [
    ("https://v.douyin.com/iRNBho6G/", .douyin),
    ("https://www.douyin.com/video/7300000000000000000", .douyin),
    ("https://v.kuaishou.com/abcd", .kuaishou),
    ("https://www.kuaishou.com/short-video/3xabc", .kuaishou),
    ("http://xhslink.com/a/xyz", .xiaohongshu),
    ("https://www.xiaohongshu.com/explore/650000000000000000000000", .xiaohongshu),
    ("https://b23.tv/abcd1234", .bilibili),
    ("https://www.bilibili.com/video/BV1xx411c7mD", .bilibili),
    ("https://weibo.com/tv/show/1034:4000000000000000", .weibo),
    ("https://h5.pipix.com/item/7000000000000000000", .pipix),
    ("https://www.ixigua.com/7000000000000000000", .xigua),
    ("https://example.com/foo.mp4", .unknown)
]
for (link, expected) in cases {
    guard let u = URL(string: link) else {
        check("URL 构造 \(link)", false)
        continue
    }
    let got = MediaPlatform.detect(from: u)
    check("\(got.displayName)  <- \(link.prefix(46))", got == expected, detail: "期望 \(expected) 实得 \(got)")
}

// MARK: - ID 提取（用与 parser 相同的内置正则）

section("ID 提取")

let bv = "https://www.bilibili.com/video/BV1xx411c7mD?p=2".firstMatch(#"([Bb][Vv][0-9A-Za-z]{10})"#)
check("BV 号", bv == "BV1xx411c7mD", detail: String(describing: bv))

let xhsID = "https://www.xiaohongshu.com/explore/650000000000000000000001?xsec_token=x".firstMatch(#"/explore/([0-9a-f]{20,32})"#)
check("小红书 noteId", xhsID == "650000000000000000000001", detail: String(describing: xhsID))

let dyID = "https://www.douyin.com/video/7300000000000000001".firstMatch(#"/video/(\d{15,25})"#)
check("抖音 awemeId", dyID == "7300000000000000001", detail: String(describing: dyID))

let ksID = "https://www.kuaishou.com/short-video/3xabcdefg".firstMatch(#"/short-video/([A-Za-z0-9_-]{6,})"#)
check("快手 photoId", ksID == "3xabcdefg", detail: String(describing: ksID))

// MARK: - JSON 抽取

section("JSONExtractor")

let html = #"<script>window._ROUTER_DATA = {"loaderData":{"video_(1)/page":{"videoInfoRes":{"item_list":[{"desc":"hi","video":{"play_addr":{"url_list":["https://aweme.snssdk.com/aweme/v1/playwm/?video_id=v1"]}}}]}}}};</script>"#

let obj = JSONExtractor.parseObject(after: "_ROUTER_DATA", in: html)
check("从 HTML 里剥出 JSON", obj != nil)

if let obj {
    let list = JSONExtractor.dig(obj, ["loaderData", "video_(1)/page", "videoInfoRes", "item_list"]) as? [[String: Any]]
    check("dig 按路径取值", list?.count == 1)

    var harvested: [String] = []
    if let item = list?.first { URLHunter.harvest(item, into: &harvested) }
    check("URLHunter 抓到地址", harvested.contains { $0.contains("snssdk") }, detail: "\(harvested)")

    if let raw = harvested.first {
        let cleaned = ParseHelpers.stripDouyinWatermark(raw)
        check("playwm → play 去水印", cleaned.contains("/play/") && !cleaned.contains("playwm"), detail: cleaned)
    }
}

let jsLike = #"{"a":undefined,"b":NaN,"c":"undefined"}"#
let sanitized = JSONExtractor.sanitize(jsLike)
check("sanitize 只替换值位置的 undefined", !sanitized.contains(":undefined") && sanitized.contains("\"undefined\""))

// MARK: - 规则路径

section("RulePath")

let sample: [String: Any] = [
    "loaderData": [
        "video_1": ["videoInfoRes": ["item_list": [["video": ["play_addr": ["url_list": ["https://a.com/1.mp4"]]]]]]],
        "video_2": ["videoInfoRes": ["item_list": [["video": ["play_addr": ["url_list": ["https://a.com/2.mp4"]]]]]]]
    ]
]

let hit = RulePath.urls("loaderData.*.videoInfoRes.item_list.0.video.play_addr", in: sample)
check("通配符展开两个分支", hit.count == 2, detail: "\(hit)")

let single = RulePath.urls("loaderData.video_1.videoInfoRes.item_list.0.video.play_addr", in: sample)
check("精确路径只取一条", single.count == 1 && single[0].contains("1.mp4"), detail: "\(single)")

// MARK: - 正则缓存

section("RegexCache")

var consistent = true
for _ in 0..<5 {
    if "abc123".firstMatch(#"([a-z]+)(\d+)"#) != "abc" { consistent = false }
}
check("多次调用结果一致（缓存命中）", consistent)


// MARK: - 响应分类

section("ResponseClassifier")

func classify(_ status: Int, _ ct: String, _ body: String) -> FetchOutcome {
    ResponseClassifier.classify(status: status,
                                contentType: ct,
                                body: Data(body.utf8),
                                platform: .douyin)
}

check("404 → 业务错误", classify(404, "text/html", "not found") == .business("http.business_status"),
      detail: "\(classify(404, "text/html", "not found"))")

check("403 → 风控", classify(403, "text/html", "") == .risk("http.risk_status"),
      detail: "\(classify(403, "text/html", ""))")

check("429 → 风控", classify(429, "text/html", "") == .risk("http.risk_status"))

check("502 → 网络", classify(502, "text/html", "") == .network("http.network_status"))

check("验证码页 → 风控", classify(200, "text/html", "<script>window.captcha=1</script>") == .risk("body.challenge_marker"))

check("签名失效 → 风控", classify(403, "application/json", #"{"msg":"sign invalid"}"#) == .risk("signature.refused"))

check("正常 JSON → ok", classify(200, "application/json", #"{"item_list":[{"desc":"x"}]}"#) == .ok,
      detail: "\(classify(200, "application/json", #"{"item_list":[{"desc":"x"}]}"#))")

check("HTTP200 但空 body → 风控",
      { if case .risk = classify(200, "application/json", "") { return true }; return false }())

check("HTML 冒充 JSON → 结构变更",
      { if case .changed = classify(200, "text/html", String(repeating: "<div>x</div>", count: 300)) { return true }; return false }())

section("ParseError 建议")

check("风控给出等待建议", ParseError.blocked("x").suggestion?.contains("等") == true)
check("业务错误不可重试", ParseError.notFound("x").isRetryable == false)
check("结构变更不可重试", ParseError.upstreamChanged("x").isRetryable == false)
check("网络错误可重试", ParseError.network("x").isRetryable == true)
check("分类名稳定", ParseError.blocked("x").kind == "risk_control")

section("ParseCache")

let cacheSample = ParseResult(platform: "抖音",
                              title: "t",
                              sourceURL: URL(string: "https://example.com/a")!,
                              assets: [])
ParseCache.shared.store(cacheSample, for: "unit-test-key")
check("写入后可命中", ParseCache.shared.cached(for: "unit-test-key") != nil)
check("命中标记 cached=true", ParseCache.shared.cached(for: "unit-test-key")?.cached == true)
check("未写入的 key 返回 nil", ParseCache.shared.cached(for: "nope") == nil)
ParseCache.shared.clear()
check("清空后不再命中", ParseCache.shared.cached(for: "unit-test-key") == nil)



// MARK: - 多链接批量

section("LinkExtractor.extractAll")

let multiText = """
7.43 复制打开抖音 https://v.douyin.com/abc123/ 看看
【视频】https://b23.tv/xyz789
68 小红书 http://xhslink.com/a/QwErTy 复制本条
"""
let multiLinks = LinkExtractor.extractAll(from: multiText)
check("一次抽出 3 条", multiLinks.count == 3, detail: "\(multiLinks.count)")
check("保持原文顺序", multiLinks.first?.absoluteString.contains("douyin") == true)
check("三条都能识别平台", multiLinks.allSatisfy { MediaPlatform.detect(from: $0) != .unknown })

let singleText = "只有一条 https://v.douyin.com/solo/"
check("单条也走 extractAll", LinkExtractor.extractAll(from: singleText).count == 1)

check("无链接返回空数组", LinkExtractor.extractAll(from: "今天天气不错").isEmpty)
// MARK: - 收尾

print("\n----------------------------------------")
print("单元断言：\(passed) 通过 / \(failures) 失败")

// 跑一遍使用场景模拟（输入形态 / 分类 / 缓存 / 规则 / 文件名 / 采集 / JSON / 留档）
let scenario = runScenarios()

let totalFailed = failures + scenario.failed
print("\n========================================")
print("合计：\(passed + scenario.passed) 通过 / \(totalFailed) 失败")
print("========================================")

if totalFailed == 0 {
    exit(0)
} else {
    exit(1)
}
