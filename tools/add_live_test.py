import sys, os
sys.stdout.reconfigure(encoding='utf-8')
root = sys.argv[1]
p = os.path.join(root, 'SmokeTest', 'Scenarios.swift')
t = open(p, encoding='utf-8').read()

if 'scenariosLivePhoto' in t:
    print('  已存在')
    sys.exit(0)

block = '''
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
}

'''

t = t.replace('// MARK: - 入口', block + '// MARK: - 入口', 1)
t = t.replace('    scenariosGif()', '    scenariosGif()\n    scenariosLivePhoto()', 1)
open(p, 'w', encoding='utf-8', newline='').write(t)
print('  已加实况测试')
print('  scenariosLivePhoto 出现 %d 次' % t.count('scenariosLivePhoto'))
