import os, re, sys

ROOT = r"C:\Users\Administrator\Documents\deepseek-harness\default-workspace\WTMate"

DEF_RE = re.compile(
    r'^\s*(?:@\w+\s+)*(?:public |private |fileprivate |internal |final |open )*'
    r'(struct|class|enum|protocol|actor|extension)\s+([A-Za-z_][A-Za-z0-9_]*)',
    re.M)

files = []
for dirpath, _, fs in os.walk(ROOT):
    if '.git' in dirpath:
        continue
    for f in fs:
        if f.endswith('.swift'):
            files.append(os.path.join(dirpath, f))

defined = {}
for p in files:
    src = open(p, encoding='utf-8').read()
    for kind, name in DEF_RE.findall(src):
        defined.setdefault(name, []).append((kind, os.path.relpath(p, ROOT)))

print("=== 自定义类型定义 (%d) ===" % len(defined))
for name in sorted(defined):
    kinds = {k for k, _ in defined[name]}
    print(f"  {'/'.join(sorted(kinds)):<12} {name}")

# 常见系统类型白名单（用于减少误报）
SYSTEM = set("""
String Int Double Float Bool Character Data Date URL URLRequest URLResponse HTTPURLResponse URLSession
URLSessionConfiguration URLComponents UUID Array Dictionary Set Optional Result Error LocalizedError
NotificationCenter UserDefaults FileManager DispatchQueue DispatchGroup NSLock TimeInterval
JSONSerialization NSRegularExpression NSRange NSString CharacterSet IndexSet
Task MainActor Sendable AnyObject Any Void CGFloat CGPoint CGRect CGSize
Color Text Image View Button Label List Form Section Toggle NavigationStack NavigationView
TabView ScrollView VStack HStack ZStack Group Spacer Divider ProgressView AsyncImage
RoundedRectangle Capsule Circle Rectangle LinearGradient Gradient AnyShapeStyle AnyView
ObservableObject Published StateObject ObservedObject EnvironmentObject Environment State Binding
App Scene WindowGroup ToolbarItem ToolbarContent Placement LabelStyle ButtonStyle
ShapeStyle Material HierarchicalShapeStyle BackgroundStyle
FormStyle ListStyle TextField TextEditor PasteButton Link ShareLink
KeyboardType TextInputAutocapitalization ConfirmationDialog Transition Animation
UIKit UIViewController UIImage UIImageView UILabel UIButton UIFont UIColor UIApplication
UIPasteboard UIHostingController UIResponder UIView UIActivityIndicatorView UIScreen
NSLayoutConstraint NSLayoutXAxisAnchor NSLayoutYAxisAnchor NSLayoutDimension
Photos PHPhotoLibrary PHAssetChangeRequest PHAuthorizationStatus
AVFoundation AVURLAsset AVAsset AVAssetTrack AVMutableComposition AVAssetExportSession
AVMutableCompositionTrack AVFileType CMTime CMTimeRange CMTimeCompare kCMPersistentTrackID_Invalid
AVURLAssetPreferPreciseDurationAndTimingKey AVAssetExportPresetHighestQuality
UniformTypeIdentifiers UTType
Foundation NSExtensionItem NSExtensionContext NSItemProvider NSURL NSNumber NSObject
FileAttributeKey ByteCountFormatter NSDateFormatter RelativeDateTimeFormatter
CharacterSet IndexSet ComparisonResult
SwiftUI Foundation Photos UIKit AVFoundation CoreMedia
""".split())

# 收集所有大写开头的标识符用法
USE_RE = re.compile(r'\b([A-Z][A-Za-z0-9_]{1,})\b')

skipped_files = set()
used = {}
for p in files:
    src = open(p, encoding='utf-8').read()
    rel = os.path.relpath(p, ROOT)
    for m in USE_RE.finditer(src):
        name = m.group(1)
        used.setdefault(name, set()).add(rel)

unknown = {n: v for n, v in used.items() if n not in defined and n not in SYSTEM}

# 过滤掉明显的常量/枚举 case / 变量名（全大写或含下划线）
filtered = {}
for n, v in unknown.items():
    if n.isupper():
        continue
    if '_' in n and n not in ('CMTimeCompare',):
        continue
    filtered[n] = v

print("\n=== 可能未定义的大写标识符（需人工确认）===")
for n in sorted(filtered):
    print(f"  {n:<28} <- {', '.join(sorted(filtered[n]))[:120]}")
print(f"\n共 {len(filtered)} 个待确认")
