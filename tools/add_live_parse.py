import sys, os
sys.stdout.reconfigure(encoding='utf-8')
root = sys.argv[1]

# ── 1. 在 ParseHelpers 里加实况嗅探
p = os.path.join(root, 'Shared', 'ParserUtils.swift')
t = open(p, encoding='utf-8').read()

helper = '''
    /// 从图集条目里挖出"配套短视频"地址 —— 有它才是实况照片，没有就是普通图片。
    ///
    /// 各平台字段名不统一（抖音叫 video、小红书叫 live_photo），
    /// 这里按「精确键 → 常见嵌套」两级找，不做泛化扫描：
    /// 图集条目里常有封面视频、预加载片段，扫太宽会把普通图片误判成实况。
    static func pairedVideoURL(in node: [String: Any]) -> URL? {
        let scalarKeys = [
            "live_photo", "livePhoto", "live_photo_url", "livePhotoUrl",
            "video_url", "videoUrl", "video", "play_url", "playUrl"
        ]
        for key in scalarKeys {
            if let s = node[key] as? String, s.hasPrefix("http"),
               let u = URL(string: s.htmlDecoded) {
                return u
            }
        }

        // 嵌套结构：{ "video": { "url_list": [...] } } 或 { "play_addr": { "url": "..." } }
        let nestedKeys = ["video", "live_photo", "livePhoto", "play_addr", "playAddr", "play_url", "playUrl"]
        for key in nestedKeys {
            guard let d = node[key] as? [String: Any] else { continue }
            if let list = d["url_list"] as? [String], let last = list.last,
               let u = URL(string: last.htmlDecoded) {
                return u
            }
            for inner in ["url", "uri", "src", "playUrl", "play_url"] {
                if let s = d[inner] as? String, s.hasPrefix("http"),
                   let u = URL(string: s.htmlDecoded) {
                    return u
                }
            }
        }
        return nil
    }
'''

marker = '    /// 文件名用的扩展名推断'
if 'pairedVideoURL(in node' in t:
    print('  pairedVideoURL 已存在')
elif marker in t:
    t = t.replace(marker, helper + '\n' + marker, 1)
    open(p, 'w', encoding='utf-8', newline='').write(t)
    print('  OK ParseHelpers.pairedVideoURL')
else:
    print('  X 未找到 ParseHelpers 插入点')

# ── 2. 抖音图集
p = os.path.join(root, 'Sources', 'Parsers', 'DouyinParser.swift')
t = open(p, encoding='utf-8').read()
old = '''            guard let s = urlStr, let mediaURL = URL(string: s.htmlDecoded) else { continue }
            assets.append(MediaAsset(kind: .image,
                                     remoteURL: mediaURL,
                                     coverURL: mediaURL,
                                     title: "\\(title)_\\(idx + 1)",
                                     platform: platform.displayName,
                                     fileExtension: ParseHelpers.fileExtension(for: mediaURL),
                                     headers: headers,
                                     note: "第 \\(idx + 1) 张"))'''
new = '''            guard let s = urlStr, let mediaURL = URL(string: s.htmlDecoded) else { continue }
            // 条目里带配套短视频就是实况照片
            let paired = ParseHelpers.pairedVideoURL(in: img)
            assets.append(MediaAsset(kind: paired != nil ? .livePhoto : .image,
                                     remoteURL: mediaURL,
                                     pairedVideoURL: paired,
                                     coverURL: mediaURL,
                                     title: "\\(title)_\\(idx + 1)",
                                     platform: platform.displayName,
                                     fileExtension: ParseHelpers.fileExtension(for: mediaURL),
                                     headers: headers,
                                     note: paired != nil ? "第 \\(idx + 1) 张 · 实况" : "第 \\(idx + 1) 张"))'''
if old in t:
    open(p, 'w', encoding='utf-8', newline='').write(t.replace(old, new, 1))
    print('  OK Douyin 图集实况')
else:
    print('  X Douyin 未匹配')

# ── 3. 小红书图集
p = os.path.join(root, 'Sources', 'Parsers', 'XiaohongshuParser.swift')
t = open(p, encoding='utf-8').read()
old = '''            guard let s = urlStr, let u = URL(string: s.htmlDecoded) else { continue }
            assets.append(MediaAsset(kind: .image,
                                     remoteURL: u,
                                     coverURL: u,
                                     title: "\\(title)_\\(idx + 1)",
                                     platform: platform.displayName,
                                     fileExtension: ParseHelpers.fileExtension(for: u),
                                     headers: h,
                                     note: "第 \\(idx + 1) 张"))'''
new = '''            guard let s = urlStr, let u = URL(string: s.htmlDecoded) else { continue }
            let paired = ParseHelpers.pairedVideoURL(in: img)
            assets.append(MediaAsset(kind: paired != nil ? .livePhoto : .image,
                                     remoteURL: u,
                                     pairedVideoURL: paired,
                                     coverURL: u,
                                     title: "\\(title)_\\(idx + 1)",
                                     platform: platform.displayName,
                                     fileExtension: ParseHelpers.fileExtension(for: u),
                                     headers: h,
                                     note: paired != nil ? "第 \\(idx + 1) 张 · 实况" : "第 \\(idx + 1) 张"))'''
if old in t:
    open(p, 'w', encoding='utf-8', newline='').write(t.replace(old, new, 1))
    print('  OK Xiaohongshu 图集实况')
else:
    print('  X Xiaohongshu 未匹配')
