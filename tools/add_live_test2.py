import sys, os
sys.stdout.reconfigure(encoding='utf-8')
root = sys.argv[1]
p = os.path.join(root, 'SmokeTest', 'Scenarios.swift')
t = open(p, encoding='utf-8').read()

if '实况 Codable 往返' in t:
    print('  已存在')
    sys.exit(0)

# 在 scenariosLivePhoto 末尾追加 Codable + 统计断言
old = '''    expect("普通图片无配对地址", still.pairedVideoURL == nil)
    expect("普通图片标签是图片", still.kind.label == "图片")
}'''

new = '''    expect("普通图片无配对地址", still.pairedVideoURL == nil)
    expect("普通图片标签是图片", still.kind.label == "图片")

    // ── 统计口径：实况不能从 summary 里消失
    //    之前 imageCount 只数 .image，纯实况作品会显示「无资源」
    let onlyLive = ParseResult(platform: "抖音",
                               title: "纯实况",
                               sourceURL: URL(string: "https://v.douyin.com/x/")!,
                               assets: [live])
    expect("纯实况不算无资源", onlyLive.summary != "无资源", onlyLive.summary)
    expect("纯实况计入 imageCount", onlyLive.imageCount == 1, "\\(onlyLive.imageCount)")
    expect("纯实况 liveCount 为 1", onlyLive.liveCount == 1)
    expect("纯实况 summary 含实况字样", onlyLive.summary.contains("实况"), onlyLive.summary)

    let mixed = ParseResult(platform: "抖音",
                            title: "混合",
                            sourceURL: URL(string: "https://v.douyin.com/y/")!,
                            assets: [live, still])
    expect("混合里图片只数静图", mixed.imageCount - mixed.liveCount == 1,
           "\\(mixed.imageCount) / \\(mixed.liveCount)")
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
    {"id":"\\(UUID().uuidString)","kind":"image","remoteURL":"https://cdn.example.com/old.jpg","title":"旧记录","platform":"抖音","fileExtension":"jpg","headers":{},"note":""}
    """
    if let d = legacyJSON.data(using: .utf8),
       let old = try? dec.decode(MediaAsset.self, from: d) {
        expect("旧记录无 pairedVideoURL 也能解码", old.pairedVideoURL == nil)
        expect("旧记录 kind 仍是 image", old.kind == .image)
    } else {
        expect("旧记录解码", false, "解不开")
    }
}'''

if old in t:
    t = t.replace(old, new, 1)
    open(p, 'w', encoding='utf-8', newline='').write(t)
    print('  已加实况 Codable + 统计断言')
else:
    print('  X 未匹配到插入点')
