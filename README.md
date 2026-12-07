# WTMate · 无痕下载

> 当前版本 **1.6.5** · iOS 16.0+ · iPhone / iPad

一个纯原生 SwiftUI 写的 iOS 无水印下载器。粘贴抖音 / 快手 / 小红书 / 哔哩哔哩 / 微博 / 皮皮虾 / 西瓜视频的分享链接，解析出**原始无水印资源**，一键存进相册。

- 下载的视频 / 图片直接写入系统相册（`PHPhotoLibrary`），不压缩、不转码、不打水印
- 抖音图集、BGM，快手图集，小红书图文全部支持
- B 站高清走 DASH 分离流，下载后在设备本地用 `AVMutableComposition` + **Passthrough 无损封装**合并音轨
- 带分享扩展：在抖音里点「分享 → 无痕下载」，直接跳转解析
- 无广告、无登录、无后端，所有解析在你的手机上完成

### 功能一览

| 能力 | 说明 |
|---|---|
| **多选批量保存** | 每行左侧勾选框，默认全选；「保存所选（N）」只存勾中的 |
| **解析后直接预览** | 点缩略图全屏播放，视频带 `Referer` 播原始直链，不用先存再看 |
| **一次贴多条链接** | 输入框贴多行，逐条解析、按资源地址去重、合并成一个结果 |
| **失败明细到条** | 批量里哪条挂了、什么原因（内容/风控/改版/网络），分开列，可单条重试 |
| **错误带下一步** | 不是干巴巴一句「失败」，而是「等 3–5 分钟再试」/「去改规则」/「换条链接」 |
| **解析结果缓存** | 同一链接 30 分钟内不重复打上游，结果卡片标「缓存」 |
| **规则可导入** | 设置里贴 JSON / 选文件 / 拉 URL，加新平台不用发版 |
| **后台下载** | 切到后台继续下，回来文件已在 |
| **原画质** | 取最高码率档 + Passthrough 合并 + 原文件直写相册，全程零重编码 |

### 质量保障

三层，全部跑在 CI 上（GitHub Actions，macos-15）：

| 层 | 内容 | 数量 |
|---|---|---|
| **单元断言** | 链接抽取、平台识别、JSON 剥离、去水印、正则缓存 | 52 项 |
| **场景模拟** | 输入形态、响应分类、缓存、规则、文件名、URL 采集、失败留档 | 106 项 |
| **模拟器 UI** | 真实 iOS 运行时启动、输入、切 Tab、开设置页，每步截图 | 4 用例 |

```
smoke (logic only)   success   158 项断言
simulator (UI smoke) success   4 用例 / 0 失败
build                success   → WTMate-unsigned.ipa
```

### v1.1 修掉的底层问题

| 严重度 | 问题 | 修法 |
|---|---|---|
| 致命 | `HTTPClient` 手动设了 `Accept-Encoding`，URLSession 因此关闭自动解压 | 移除该头，交还系统协商。否则所有 JSON 接口会拿到 gzip 二进制，全平台解析全挂 |
| 致命 | B 站合并用 `AVAssetExportPresetHighestQuality` | 换成 `AVAssetExportPresetPassthrough`，零重编码 |
| 严重 | B 站先试 html5 720P，DASH 永远不触发 | 顺序倒过来：DASH 最高画质优先，html5 仅兜底 |
| 严重 | 跨域 302 丢 `Referer`，B 站 CDN 403 | 每个下载任务挂 `RedirectHeaderDelegate`，重定向时补头 |
| 严重 | 抖音 `bit_rate` 取第一个，可能拿到最低码率 | 按 `bit_rate` 降序取最高档 |
| 严重 | 小红书取 `stream.h264[0]`，是最低清晰度 | 按 `height` → `bitrate` 降序 |
| 中 | 图床 URL 无后缀，图片被存成 `.mp4` 导致相册拒收 | 下载后按 `Content-Type` 校正扩展名，并按 `kind` 兜底 |
| 中 | 图片 fallback 走 `creationRequestForAsset(from:)`（JPEG 有损） | 改成 PNG 无损写入 |
| 中 | `batchProgress` 是元组，`!= nil` 无法编译 | 加 `isBatchSaving` 包装 |
| 中 | `entitlements` 写死 App Group，自签名必失败 | 清空 entitlements，分享扩展改剪贴板双通道 |
| 轻 | 下载全串行、无分片、音视频串行 | 分片并发 + `async let` 并行 + `TaskGroup` 批量并发 |

---

## 一、先拿到 IPA（三种方式，任选一种）

### 方式 A：GitHub Actions 云端编译（**Windows 也能出包，推荐**）

仓库里已经放好 `.github/workflows/build-ipa.yml`。

```bash
# 1. 在 GitHub 新建一个空仓库
# 2. 把本目录推上去
cd WTMate
git init
git add .
git commit -m "init"
git branch -M main
git remote add origin https://github.com/<你的用户名>/<仓库名>.git
git push -u origin main
```

推送后自动开始编译（约 5–8 分钟）：

1. 打开仓库 → **Actions** → `build-ipa`
2. 等绿灯，进入这次运行
3. 页面底部 **Artifacts** → 下载 `WTMate-ipa`
4. 解压得到 `WTMate-unsigned.ipa`

也可以手动触发：Actions → build-ipa → **Run workflow**。

> 无签名 IPA 的用途：TrollStore 直接安装；或交给 Sideloadly / AltStore / 爱思助手做自签。

### 方式 B：macOS 本地一键打包

需要 macOS + Xcode 15 以上：

```bash
brew install xcodegen
chmod +x build.sh
./build.sh                    # 产出 build/WTMate-unsigned.ipa
```

`build.sh` 只做无签名产出，不管签名。要手动签名跑 `./sign.sh`（见「二、装到 iPhone」）。

### 方式 C：Xcode 手动编译

```bash
brew install xcodegen
xcodegen generate
open WTMate.xcodeproj
```

选择你的真机 → Signing & Capabilities 里选自己的 Team（免费 Apple ID 也行，Bundle ID 改成唯一值）→ `Product → Archive` → `Distribute App → Development`。

---

## 二、把 IPA 装到 iPhone

| 方式 | 需要什么 | 有效期 | 说明 |
|---|---|---|---|
| **TrollStore 2** | 设备在 iOS 14.0–16.6.1 或 17.0 | 永久 | 最省事。把 ipa 传到手机（AirDrop / 文件），用 TrollStore 打开即可安装，无需签名、无需账号 |
| **Sideloadly** | Windows / macOS + 数据线 + 任意 Apple ID | 7 天（免费账号） | 拖入 ipa，填 Apple ID，Start。到期重签一次 |
| **AltStore / SideStore** | 同上 | 7 天 | 需要装 AltServer，可自动续签 |
| **企业签名** | 找签名服务商 | 按服务商 | 把 ipa 交给对方即可 |
| **自己签（codesign）** | macOS + p12 证书 + mobileprovision | 按证书 | `./sign.sh "证书名" xxx.mobileprovision`，见下 |

### 用爱思助手 / Sideloadly 这类工具

能签。唯一要注意的是**分享扩展的 Bundle ID 前缀**：

这类工具用 Apple ID 自签时，会自动给主 App 的 Bundle ID 加随机后缀（`com.lcs.wtmate` → `com.xxx.wtmate_ab12c`）。而 iOS 要求 `PlugIns/ShareExtension.appex` 的 Bundle ID **必须是主 App ID 加 `.share`**。工具要是只改主 App 没同步改 appex，会直接报：

```
The app extension "ShareExtension" has an invalid bundle identifier
```

装上了也可能主 App 正常、分享扩展一点就闪退。

**两个解法：**

1. **直接出精简版 IPA**（最省事，推荐）

   ```bash
   ./build.sh minimal
   ```

   产物只有一个 bundle `Payload/WTMate.app`，没有任何扩展，任何自签工具都不会出问题。代价只是分享面板里点不到「无痕下载」，App 内粘贴解析、批量保存全部照旧。

   GitHub Actions 上也能选：Run workflow 时 `variant` 选 `minimal`。

2. **完整版 + 事后核对**

   签完用爱思的「IPA 文件浏览」打开产物，看：

   ```
   Payload/WTMate.app/Info.plist                  → CFBundleIdentifier
   Payload/WTMate.app/PlugIns/ShareExtension.appex/Info.plist → CFBundleIdentifier
   ```

   后者必须正好是前者加 `.share`。不对就手动改回 `主AppID.share` 再重签一次。

另外 Apple ID 自签是 **7 天有效期**，到期要用同一台电脑重签一次，这是 Apple 的限制，跟工程无关。

### 完整版：确认分享扩展真的生效

`./build.sh` 打包时已经做了一遍结构自检，四项全部通过才会产出 ipa：

```
    main  com.lcs.wtmate  1.1.0 (2)
    appex com.lcs.wtmate.share  1.1.0 (2)
    principal ShareExtension.ShareViewController
    结构校验通过
```

这四项分别是：appex 存在、Bundle ID 是 `主AppID.share`、版本号与主 App 一致、`NSExtensionPrincipalClass` 指向正确的类。任何一项不对，脚本直接 `exit 1`，不会给你一个"装上去才发现分享面板没入口"的包。

装到手机后再走一遍：

1. **设置 → 通用 → 键盘与输入 → 分享面板**（或任意 App 分享菜单滑到底点「更多」），在列表里把「无痕下载」打开
2. 打开抖音，任意作品 → 分享 → 那一排图标里应该出现「无痕下载」
3. 点它 → 弹出卡片「已拿到分享内容」+ 链路预览
4. 点「打开无痕下载」→ 跳到主 App，自动开始解析

如果第 2 步看不到，看第 3 步的卡片有没有出来：

- 卡片能出来但主 App 没反应 → 剪贴板通道被系统拦截了，手动粘一下即可
- 卡片里显示「没有读到链接」→ `NSExtensionActivationRule` 没匹配上，检查 `ShareExtension/Info.plist`

### 自己手动签名

`sign.sh` 只做机械活，证书和 profile 都是你自己的：

```bash
chmod +x sign.sh              # zip 解压后没有执行位，先给一下

# 不带参数：列出钥匙串里所有可用的签名身份
./sign.sh

# 正式签
./sign.sh "iPhone Distribution: Your Company Co., Ltd." ~/WTMate.mobileprovision
# 产物：build/WTMate-signed.ipa
```

它按正确顺序做掉三件事：

1. **解包** `build/WTMate-unsigned.ipa`
2. **由内到外签**：`framework/dylib` → `PlugIns/ShareExtension.appex` → `WTMate.app`
3. **从 mobileprovision 提取 Entitlements** 一并带上，再 `--verify --deep --strict` 校验、重新打包

两个关键点已写死在脚本里：

- **绝不用 `--deep` 去签**。`--deep` 只在校验时用；拿去签会把内层签名覆盖掉，装上去主 App 能开、分享扩展一点就崩。
- **`--timestamp=none`**。自签请求 Apple 时间戳服务器一定失败，脚本已关掉。

签完 `codesign -d --entitlements :- Payload/WTMate.app` 会打印实际生效的权限，可以顺手对一眼。
| **自建证书 + 重签名** | p12 证书 + mobileprovision | 按证书 | `codesign -f -s "证书名" --entitlements ent.plist Payload/WTMate.app` |

> iOS 16 及以上用 Sideloadly 自签，首次运行需要在 **设置 → 隐私与安全性 → 开发者模式** 里打开开关并重启。
>
> TrollStore 安装的 App，`App Group` 可能不生效，所以分享扩展额外用剪贴板通道传递链接（代码里已做双通道）。

---

## 三、怎么用

### 单条

1. 在抖音点「分享 → 复制链接」
2. 打开 WTMate，点输入框里的 **粘贴**（或直接切回 App，会自动读剪贴板）
3. 点 **开始解析**
4. 点缩略图可以**先预览**；结果页逐条点右侧下载按钮，或点 **保存所选**
5. 视频 / 图片进相册；音频和原始文件另存在「文件 → 我的 iPhone → WTMate → Downloads」

**从分享面板直接进来**：在任意 App 的分享菜单里找到「无痕下载」（没有就滑到底点「更多」打开），选中后 App 会自动解析。

### 一次贴多条

输入框支持多行，一次贴几条链接：

```
7.43 复制打开抖音 https://v.douyin.com/abc123/
【视频】https://b23.tv/xyz789
68 小红书 http://xhslink.com/a/QwErTy
```

点解析后逐条跑，进度显示「解析 2/3…」，最后合并成一个结果。某条失败不影响其他条，失败的会单独列出来。

### 失败了怎么办

错误卡片分两段：**问题** + **下一步**。

| 提示 | 含义 | 该做什么 |
|---|---|---|
| 内容不存在或已删除 | 作品没了 / 私密 | 换一条链接 |
| 被平台风控拦截 | 请求太频繁 | 等 3–5 分钟，别连续点 |
| 页面结构已变更 | 平台改版 | 去「设置 → 解析规则」更新，或配聚合接口 |
| 网络请求失败 | 没连上 | 检查网络，或切 Wi-Fi |

批量时失败的链接会带分类徽章（内容 / 风控 / 改版 / 网络）和完整 URL，能单条「重试这条」并回现有结果。

### 多选

每行左侧有个勾选圈，解析完默认全选。取消不想要的，点底部「保存所选（N）」。

---

## 四、解析原理（接口失效时看这里）

所有解析都在 `Sources/Parsers/` 下，一个平台一个文件，改起来互不影响。

### 抖音 `DouyinParser.swift`

| 步骤 | 说明 |
|---|---|
| 短链展开 | `v.douyin.com/xxx` → 跟随 302 → `iesdouyin.com/share/video/{aweme_id}/` |
| 主路径 | 分享页 HTML 里的 `window._ROUTER_DATA`，取 `loaderData["video_(id)/page"].videoInfoRes.item_list[0]` |
| 备用 | `https://www.iesdouyin.com/web/api/v2/aweme/iteminfo/?item_ids={id}` |
| 去水印 | `play_addr.url_list[0]` 把 `playwm` 替换成 `play`；`download_addr` 是带水印的，代码里刻意不取 |
| 图集 | `item.images[].url_list` 取最后一档（最大尺寸） |
| BGM | `item.music.play_url.url_list[0]` |

### 快手 `KuaishouParser.swift`

`v.kuaishou.com/xxx` → 302 → `kuaishou.com/short-video/{photoId}` → 请求 `m.gifshow.com/fw/photo/photo?id={photoId}`（带移动 UA + 假 `did` cookie）→ 解析 `window.INIT_STATE` 里的：

- 无水印主地址：`mainMvUrls[].url` / `srcNoMark`
- 多清晰度：`manifest.adaptationSet[].representation[]`，按 `height` 取最高
- 图集：`atlas.cdnList[].url`

### 小红书 `XiaohongshuParser.swift`

`xhslink.com/xxx` → 302 → `xiaohongshu.com/explore/{noteId}?xsec_token=...` → 解析页面里的 `window.__INITIAL_STATE__`：

- 视频：`note.video.media.stream.h264[0].masterUrl`，失败回退 `consumer.originVideoKey` 拼 `sns-video-bd.xhscdn.com`
- 图片：`note.imageList[].infoList[].url` 里取最长的那一档
- **关键**：`xsec_token` 必须从重定向后的 URL 里保留，丢了会被风控挡回登录页

### 哔哩哔哩 `BilibiliParser.swift`

`b23.tv/xxx` → 302 → 取 `BV` 号 → `x/web-interface/view` 拿 `cid` / `pages`，然后**优先走 DASH 拿最高画质**：

1. `qn=127&fnval=4048` 请求 DASH。返回的 `dash.video` 里含当前账号权限内的**全部档位**，按 `id`（画质代码）降序排 → 同画质优先 `codecid=7`（AVC，iPhone 全机型都能硬解）→ 再按 `bandwidth` 降序。`dash.audio` 优先 AAC、再按码率排序。
2. 视频流与音频流**并行下载**，然后用 `AVMutableComposition` + `AVAssetExportPresetPassthrough` **无损封装**（不重编码，码率画面与源完全一致）。
3. DASH 拿不到时才回退 `platform=html5&qn=64`（720P、服务端已合并音轨），note 里会标「720P 兜底」。

> B 站 CDN 强校验 `Referer: https://www.bilibili.com`。URLSession 跨域 302 默认会丢自定义头，下载器给每个任务挂了 `RedirectHeaderDelegate`，重定向时把 `Referer`/`Cookie` 补回去，否则必 403。
>
> 未登录状态下 B 站最高给 1080P；带上自己账号的 `SESSDATA` cookie 才能解锁 4K/8K/HDR。想解锁就把 cookie 塞进 `BilibiliParser.apiHeaders`。

### 微博 `WeiboParser.swift`

`t.cn` 展开 → `weibo.com/tv/show/{fid}` → 正则抓 `stream_url_hd` → `stream_url`；兜底走 `weibo.com/ajax/statuses/show?id={mid}`。

### 皮皮虾 `PipixParser.swift`

`h5.pipix.com/s/xxx` → 302 → `h5.pipix.com/bds/webapi/item/detail/?item_id={id}&source=share`，取 `data.item.video.url_list[0]`。

### 西瓜视频 `XiguaParser.swift`

页面里的 `window._SSR_HYDRATED_DATA` → `data.videoResource.{normal,dash}.video_list.{video_1...}.main_url`（**base64 编码，需要解码**）。

### 通用兜底 `GenericParser.swift`

在「设置」里填一个聚合解析接口即可，支持两种形式：

```
https://api.example.com/parse?url={url}      # {url} 会被替换成 URL 编码后的分享链接
https://api.example.com/parse                # 自动追加 ?url=
```

能自动识别这些返回结构：

```json
{"code":200,"data":{"url":"https://...mp4","title":"...","images":["..."]}}
{"url":"https://...mp4"}
{"data":"https://...mp4"}
```

以及任意嵌套 JSON —— `URLHunter` 会递归扫描所有 key，优先带 `nomark / origin / master / main / play` 语义的字段，跳过 `cover / thumbnail / water` 语义的字段。**接口字段改名了也大概率还能抓到。**

---

## 五、怎么支持一个新平台（不用发版）

只要目标站点把视频地址写在分享页的 HTML/JSON 里，就能用规则接入。

### 1. 在 App 内直接加

**设置 → 解析规则 → 导入规则**，三种方式：

| 方式 | 用法 |
|---|---|
| 粘贴 JSON | 把规则贴进输入框，点「合并导入」或「覆盖导入」 |
| 从文件导入 | 「从文件导入 .json」，选「文件」App 里的规则文件 |
| 从 URL 拉取 | 填一个返回规则的地址，整份替换 |

接受三种写法，导入即生效：

```jsonc
// ① 完整文档
{ "version": 1, "updatedAt": "2026-12-07", "rules": [ {...}, {...} ] }

// ② 规则数组
[ {...}, {...} ]

// ③ 单条规则
{ "id": "...", "name": "...", ... }
```

### 2. 规则怎么写

设置页里有可复制的模板。最小可用版本：

```json
{
  "id": "example",
  "name": "示例平台",
  "hosts": ["example.com"],
  "shortHosts": ["s.example.com"],
  "idPatterns": ["/video/(\\d{6,})"],
  "userAgent": "iphone",
  "referer": "https://example.com/",
  "pages": ["https://example.com/video/{id}"],
  "markers": ["__INITIAL_STATE__"],
  "videoPaths": ["data.video.playAddr"],
  "imagePaths": ["data.images"],
  "strip": [["\\u002F", "/"]],
  "enabled": true
}
```

| 字段 | 含义 |
|---|---|
| `hosts` | 完整域名后缀。`example.com` 会同时匹配 `www.example.com` |
| `shortHosts` | 需要先跟随 302 展开的短链域名 |
| `idPatterns` | 从链接里抽作品 ID 的正则，第一个捕获组 |
| `pages` | 候选页面，`{id}` 会被替换。按顺序尝试，第一个成功的就用 |
| `markers` | 页面里 JSON 的起始标记，如 `window.__INITIAL_STATE__` |
| `videoPaths` | 从 JSON 里取视频地址的路径。`*` 表示任意键或数组展开，`0` 表示下标 |
| `imagePaths` | 同上，取图片数组 |
| `strip` | 字符串替换，如 `["playwm", "play"]` 去水印 |
| `userAgent` | `iphone` / `android` / `douyin` / `kuaishou` / `xhs`，或直接写完整 UA |

`videoPaths` 命中后如果结果为空，引擎会自动降级成「整份 JSON 递归扫媒体链接」，所以路径写得糙一点也常常能出结果。

### 3. 怎么找路径

1. 用 Safari 打开分享页，长按「查看源代码」或存成文件
2. 搜 `.mp4`、`playAddr`、`masterUrl` 之类的关键词
3. 从 JSON 根部数到那个字段，中间用点连起来，数组用数字，不确定的键用 `*`

改完直接生效。不改代码、不重新签名、不重装。

### 4. 出问题怎么看

**设置 → 失败样本** 里存着每次失败的链接、阶段、HTTP 状态和页面前 16KB。展开就能看到当时拿到的到底是空 JSON、登录页还是报错页，照着改 `markers` 或 `videoPaths` 就行。

---

## 六、画质与下载速度（实现细节）

### 画质：全程零重编码

| 环节 | 做法 | 为什么无损 |
|---|---|---|
| 取流 | 每个平台都按码率/分辨率**降序**挑最高档（抖音 `bit_rate` 数组、小红书 `stream.h264` 按 `height`+`bitrate`、快手 `manifest` 按 `height`、B 站 DASH 按 `id`） | 拿到的是源站原始清晰度，不是二次转码产物 |
| 下载 | `URLSession.download` 拿到字节流后**原样落盘**，不经过任何解码 | 文件字节与 CDN 上的一致 |
| B 站合并 | `AVMutableComposition` 只做轨道搬运 + `AVAssetExportPresetPassthrough` 封装 | Passthrough = 不重编码。若改用 `HighestQuality`，整段视频会被重新压缩一次 |
| 视频入相册 | `PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL:)` | 把文件原样交给相册，不转码 |
| 图片入相册 | 首选 `PHAssetCreationRequest.addResource(.photo, fileURL:)` | 原文件直写。只有系统拒收（如某些 WebP）才解码转 **PNG**（无损），绝不用会二次压缩的 JPEG 路径 |
| 扩展名 | 下载完按响应 `Content-Type` 校正后缀 | 小红书图床 URL 常无后缀，存错后缀会导致相册拒收 |

**校验方法**：保存后到相册查看视频详情，码率/分辨率应与你在网页端看到的源文件一致；B 站视频可在「文件 → WTMate → Downloads」里用 `ffprobe` 对比 `bit_rate`。

### 速度：三层并发

| 层 | 做法 | 效果 |
|---|---|---|
| 单文件分片 | 先 `HEAD` 探测体积与 `Accept-Ranges`，>6MB 且支持分段时切成最多 **6 片并发 Range 下载**，最后流式拼接（1MB 缓冲，不占内存） | 单文件带宽利用从 1 条连接提升到 6 条 |
| 音视频并行 | B 站 DASH 的视频流与音频流用 `async let` 同时下载 | 合并耗时减半 |
| 批量保存 | 「全部保存」用 `TaskGroup` 保持 **3 个并发**任务 | 图集 18 张图不再排队串行 |
| 连接池 | `httpMaximumConnectionsPerHost = 8` | 分片真正并发，不被默认的 6 卡住 |
| 降级 | 分片任一环失败 → 自动清理半成品、退回单连接重下 | 不会因为服务器不支持 Range 就失败 |

> `HEAD` 探测失败（部分 CDN 返回 405）或 `Accept-Ranges` 缺失时，直接走单连接，不冒险分段。

---

平台接口大概每季度改一次。定位方法：

1. 打开 `Sources/Parsers/<平台>Parser.swift`
2. 找到 `parse()`，把 `HTTPClient.shared.get(...)` 的响应 `resp.text` 打印出来（`print(resp.text.prefix(3000))`）
3. 在返回的 HTML / JSON 里搜 `.mp4`、`masterUrl`、`video` 之类的关键词
4. 把新的 JSON 路径写进 `JSONExtractor.dig(...)`，或把新正则加进数组

调试时可以在 Xcode 里打断点看 `HTTPClient` 返回的 `finalURL`，确认短链展开到哪一步。

不想改代码的话，直接在设置的「聚合解析接口」里填一个现成的第三方接口，`GenericParser` 会自动接管所有失败的解析。

---

## 七、接口挂了怎么修

平台接口大概每季度改一次。定位方法：

1. 打开 `Sources/Parsers/<平台>Parser.swift`
2. 找到 `parse()`，把 `HTTPClient.shared.get(...)` 的响应 `resp.text` 打印出来（`print(resp.text.prefix(3000))`）
3. 在返回的 HTML / JSON 里搜 `.mp4`、`masterUrl`、`video` 之类的关键词
4. 把新的 JSON 路径写进 `JSONExtractor.dig(...)`，或把新正则加进数组

调试时可以在 Xcode 里打断点看 `HTTPClient` 返回的 `finalURL`，确认短链展开到哪一步。

不想改代码的话，直接在设置的「聚合解析接口」里填一个现成的第三方接口，`GenericParser` 会自动接管所有失败的解析。

---

## 八、目录结构

```
WTMate/
├── project.yml                      # 完整工程（主 App + 分享扩展 + UI 测试）
├── project-minimal.yml              # 精简工程（只有主 App，自签零风险）
├── build.sh                         # 出无签名 ipa（./build.sh [minimal]）
├── sign.sh                          # 手动签名（你自己签）
├── .github/workflows/build-ipa.yml  # 云端：逻辑测试 + 模拟器 UI 测试 + 打包
├── Shared/                          # 主 App 与分享扩展共用的纯 Foundation 代码
│   ├── MediaAsset.swift             # 资源模型 / 解析结果 / 错误四分法
│   ├── ParserUtils.swift            # 正则（带缓存）、JSON 抽取、URL 猎取
│   └── Platform.swift               # 平台枚举、域名识别、App Group 通道
├── Sources/
│   ├── Info.plist                   # 权限、URL Scheme、ATS、文件共享
│   ├── WTMate.entitlements          # 刻意留空（签名零依赖）
│   ├── WTMateApp.swift              # 入口 + AppDelegate（后台下载事件）+ 主题
│   ├── Core/
│   │   ├── HTTPClient.swift         # URLSession 封装、UA、短链展开
│   │   ├── MediaParser.swift        # 解析器协议 + 调度（内置 → 规则 → 聚合）
│   │   ├── RuleEngine.swift         # 规则引擎（JSON 驱动，可导入/热更新）
│   │   ├── ResponseClassifier.swift # 14 条规则链，四分类判定
│   │   ├── ParseCache.swift         # 解析结果缓存（30 分钟 TTL）
│   │   ├── RateLimiter.swift        # 按域名令牌桶（只限解析，不碰下载）
│   │   ├── FailureRecorder.swift    # 失败现场留档（页面片段前 16KB）
│   │   ├── MediaDownloader.swift    # 分片并发 + 重定向保头 + 无损合并
│   │   ├── ProgressDownloader.swift # 后台 URLSession + 真实进度回调
│   │   ├── SaveService.swift        # 写相册（原文件直写，零重编码）
│   │   ├── HistoryStore.swift       # 历史记录（后台队列落盘）
│   │   ├── AppSettings.swift        # 设置项
│   │   └── AppState.swift           # 全局 ViewModel
│   ├── Parsers/                     # 7 个平台解析器
│   ├── Views/                       # SwiftUI 界面
│   │   ├── HomeView.swift           # 输入 + 解析 + 错误卡片（带下一步）
│   │   ├── ResultView.swift         # 结果列表 + 多选 + 进度环
│   │   ├── AssetPreviewView.swift   # 全屏预览（视频带 Referer）
│   │   ├── BatchFailureList.swift   # 批量失败明细 + 单条重试
│   │   ├── HistoryView.swift        # 历史（点开重新解析，不复用过期直链）
│   │   ├── SettingsView.swift       # 设置
│   │   ├── RulesView.swift          # 规则查看 + 导入 + 删除 + 模板
│   │   └── FailureSamplesView.swift # 失败样本浏览 + 导出
│   └── Resources/                   # Assets.xcassets + parsers.json
├── ShareExtension/                  # 分享扩展
├── SmokeTest/                       # CI 用：命令行逻辑测试
│   ├── main.swift                   # 52 项单元断言
│   └── Scenarios.swift              # 106 项使用场景模拟
└── UITests/                         # CI 用：模拟器 UI 冒烟测试
    └── SmokeUITests.swift           # 启动 / 输入 / 切 Tab / 开设置
```

---

## 九、常见问题

**Q：解析成功但下载 403？**
A：CDN 校验 `Referer`。检查该平台 parser 里 `MediaAsset.headers` 是否带了正确的 `Referer` 和 `User-Agent`。抖音用 `UA.douyinApp`，B 站用 `https://www.bilibili.com`。跨域 302 的头补全由 `RedirectHeaderDelegate` 负责，别再手动丢掉它。

**Q：B 站下下来没有声音？**
A：DASH 流的音轨合并失败了。`AudioVideoMerger` 用的是 `AVAssetExportPresetPassthrough`（无损、不转码），若源是 AV1 编码（`codecid=13`）passthrough 可能不支持 —— 正常情况下排序会优先选 AVC（`codecid=7`），只有源站只提供 AV1 时才可能碰到。换成 AVC 源或改用第三方工具合并即可，错误信息里会给出保留下来的两个源文件路径。

**Q：画质会不会被压？**
A：不会。整条链路零重编码：取流按码率降序挑最高档 → 原样落盘 → B 站 DASH 用 passthrough 封装 → 相册写入走 `addResource(fileURL:)` / `creationRequestForAssetFromVideo`。唯一的例外是系统拒收某种图片容器（如个别 WebP），此时转成 **PNG**（仍然无损），不会走 JPEG。

**Q：想确认真的没被压？**
A：iPhone 相册里点开视频 → 上滑看「信息」，或在电脑上 `ffprobe -v error -show_entries format=bit_rate,size -of default=nw=1 文件名.mp4`，与网页端源文件的码率对比。

**Q：抖音提示「作品被限制访问」？**
A：私密作品、已删除作品、直播间拿不到。换「聚合解析接口」兜底。

**Q：相册里没有？**
A：检查 设置 → 隐私与安全性 → 照片 → WTMate 是否允许「添加照片」。另外文件一定在 `文件 App → WTMate → Downloads` 里有一份。

**Q：TrollStore 装了但分享扩展收不到链接？**
A：`entitlements` 里已经没有 App Group，两种安装方式都不依赖它。分享扩展会同时写剪贴板和 App Group（有就用），主 App 双通道读取。从分享面板点「无痕下载」后回到 App，会自动接管剪贴板里的链接。

**Q：我自己签名，要改哪些地方？**
A：两处。

一是 Bundle ID，改 `project.yml` 里这一行就行：

```yaml
APP_BUNDLE_ID: com.yourname.wtmate
```

扩展的 Bundle ID 会自动变成 `$(APP_BUNDLE_ID).share`，不用分别改。

二是签名本身，跑：

```bash
./sign.sh "Your Certificate Name" ~/YourProfile.mobileprovision
```

`entitlements` 已经是空的，不需要在开发者后台创建任何 App Group / Capability。
如果 Xcode 里报「Failed to register bundle identifier」，说明这个 ID 被别人占了，换一个前缀即可。

**Q：能不能不要分享扩展，只装主 App？**
A：可以。删掉 `project.yml` 里 `WTMate` target 下的 `dependencies` 段，再删 `ShareExtension` 整个 target。主 App 的粘贴解析完全不受影响。

---

## 十、边界

- 只读取**公开分享链接**里本来就存在的媒体地址，不碰登录态、付费内容、私密作品
- 不内置任何第三方服务器，解析全部在本机完成，不收集任何数据
- 下载内容的授权情况由使用者自行确认

---

## 十一、更新日志

| 版本 | 主要变化 |
|---|---|
| **1.6.5** | 修 UI 测试定位（`TextField(axis:)` 在无障碍树里是 `textFields`），CI 加模拟器 UI 冒烟 |
| 1.6.4 | CI 加 iOS Simulator 测试 job；修 YAML 被 Python 内联脚本截断 |
| 1.6.3 | 使用场景模拟套件（106 项），覆盖输入形态 / 分类 / 缓存 / 规则 / 文件名 |
| 1.6.2 | 审查修复：预览页监听器泄漏、历史记录主线程写盘、分类器大 body 性能、文件名边界 |
| 1.6.1 | 批量失败明细到条（分类徽章 + 单条重试） |
| 1.6.0 | 重试按钮、**历史记录重新解析**（修「点开必 403」）、批量链接、保存后清理开关、震动反馈、权限引导 |
| 1.5.1 | 删掉已下载索引与平台健康看板（命中率低、非日常所需） |
| 1.5.0 | 加过这两个功能 |
| 1.4.0 | **错误四分法**（内容 / 风控 / 改版 / 网络）+ 14 条规则链分类器 + 解析缓存 + 域名令牌桶 |
| 1.3.2 | App 内规则导入（粘贴 / 文件 / URL）、逐条删除、模板 |
| 1.3.1 | 移除微信视频号（流加密，纯本地拿不到可用直链） |
| 1.3.0 | 多选批量保存、解析后预览、后台下载、规则引擎、失败样本、CI 冒烟测试 |
| 1.2.0 | 下载进度环、错误提示人话化、正则编译缓存 |
| 1.1.0 | 第一批底层修复（见开头表格） |

---

MIT License. 仅供学习 iOS 网络请求、SwiftUI 与 AVFoundation 用法。
