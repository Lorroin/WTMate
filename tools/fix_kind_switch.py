import sys, os
sys.stdout.reconfigure(encoding='utf-8')
root = sys.argv[1]

def patch(rel, old, new, label):
    p = os.path.join(root, rel)
    t = open(p, encoding='utf-8').read()
    if old not in t:
        print('  X ' + label)
        return
    open(p, 'w', encoding='utf-8', newline='').write(t.replace(old, new, 1))
    print('  OK ' + label)

# ResultView：类型标签
patch(os.path.join('Sources', 'Views', 'ResultView.swift'),
"""        case .audio: return "音频"
        }""",
"""        case .audio: return "音频"
        case .livePhoto: return "实况"
        }""",
'ResultView kindTag')

# ResultView：只有视频能预览播放，实况按图片处理（显示主图）
patch(os.path.join('Sources', 'Views', 'ResultView.swift'),
"""        if asset.kind == .video {""",
"""        if asset.kind == .video {""",
'ResultView 视频预览（无需改）')

# AssetPreviewView：实况的主图按图片展示
patch(os.path.join('Sources', 'Views', 'AssetPreviewView.swift'),
"""        if asset.kind == .image {""",
"""        if asset.kind == .image || asset.kind == .livePhoto {""",
'AssetPreviewView 图片分支')

# GenericParser：livePhoto 归类时按视频/图片混合处理，保持现状即可
print('  完成')
