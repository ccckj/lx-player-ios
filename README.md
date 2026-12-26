# LX 播放器（洛雪音源 iOS 播放器）

SwiftUI 原生 iOS 音乐播放器，Apple Music 风格界面（纯白/纯黑背景、红色强调、
大标题分组列表、毛玻璃 Tab 与迷你播放条），通过导入**洛雪音源（LX Music 自定义源）**
`.js` 脚本解析播放直链。**工程不内置任何音源脚本**，脚本由使用者自行导入。

- iOS 17+，SwiftUI，零第三方依赖（JavaScriptCore / AVFoundation / MediaPlayer 均为系统框架）
- Bundle ID：`com.bin.lxplayer`

## 功能

| 模块 | 内容 |
| --- | --- |
| 音源引擎 | JavaScriptCore 沙盒运行洛雪脚本，注入 `globalThis.lx`（`EVENT_NAMES`/`on`/`send`/`request`/`utils`/`currentScriptInfo`），`lx.request` 桥接 URLSession，`utils` 含 md5 / randomBytes / aesEncrypt / rsaEncrypt / buffer / zlib，另有 Buffer、setTimeout、atob/btoa、fetch、URLSearchParams 兼容层 |
| 音源管理 | 文件导入 .js、HTTPS 链接导入（导入时真实初始化验证）、多音源启停/拖动排序/删除、测试解析（初始化 + 样本歌曲真实取链）、持久化到沙盒 |
| 搜索 | 网易云 wy / QQ tx / 酷我 kw / 酷狗 kg / 咪咕 mg 五大平台公开接口，统一 Song 模型，平台专属标识（kg hash、tx strMediaMid、mg copyrightId 等）齐全，分页加载、搜索历史 |
| 播放 | AVPlayer 流式播放、队列、列表/单曲循环、随机、倍速、定时关闭、进度拖动、后台音频、锁屏 Now Playing 与远程控制、解析/播放失败自动换音源+降音质重试 |
| 歌词 | 五平台歌词接口（网易云/QQ 含翻译合并），LRC 解析，播放页滚动高亮、点歌词跳转 |
| 曲库 | 我喜欢、自建歌单、最近播放、下载到沙盒离线播放（带进度），Codable + JSON 持久化 |
| 发现 | 网易云推荐歌单、排行榜（热歌/飙升/新歌/原创）、分类入口、最近播放；无音源时有引导横幅 |

## 打开工程

### 方式一（推荐）：直接打开 xcodeproj

1. 双击 `LXPlayer.xcodeproj`（Xcode 15+，建议最新版）。
2. 选中 LXPlayer target → Signing & Capabilities → Team 选你的 Apple ID（免费账号即可），
   Bundle Identifier 如与他人冲突改成你自己的（如 `com.你的名字.lxplayer`）。
3. iPhone 用数据线连接 Mac（或同一 Wi-Fi 无线调试），顶部设备选你的 iPhone，⌘R 运行。
4. 首次运行 iPhone 可能提示「不受信任的开发者」：设置 → 通用 → VPN 与设备管理 → 信任你的开发者身份；
   如提示开发者模式：设置 → 隐私与安全性 → 开发者模式 → 打开并重启。

### 方式二：新建工程拖入源码（xcodeproj 打不开时）

1. Xcode 新建 iOS App 工程（Interface: SwiftUI，Language: Swift，Minimum Deployments: iOS 17）。
2. 删除模板生成的 `ContentView.swift` 和 App 入口文件。
3. 把本目录 `LXPlayer/` 下的 `App / Models / Engine / Search / Player / Views` 文件夹拖入工程
   （勾选 Copy items if needed、Add to target）。
4. 用 `LXPlayer/Resources/Info.plist` 替换模板 Info.plist（或在 target 设置里把
   Info.plist File 指向它），并把 `Assets.xcassets` 拖入替换模板的。
5. 按方式一第 2–4 步签名运行。

## 签名与侧载说明

- **免费 Apple ID**：签名有效期 **7 天**，到期 App 打不开，重新用 Xcode ⌘R 装一次即可
  （数据保留，不要先卸载）。免费账号同时最多装 3 个自签 App。
- **付费开发者账号**（$99/年）：签名有效期 1 年，可用 TestFlight 分发。
- 本 App 因音源脚本机制**无法上架 App Store**，定位为自用侧载。

## 导入音源

1. 打开 App → 我的 → 音源管理。
2. 「从文件导入 .js」：在文件 App 中选脚本；或「从链接导入」：粘贴 HTTPS 直链
   （GitHub 用 Raw 地址，不是预览页）。
3. 导入时会真实运行脚本验证初始化，成功后显示支持平台与音质；可点「测试解析」
   用最近播放的歌曲真实取一次链验证。
4. 多个音源按列表顺序依次尝试，解析或播放失败自动换下一个并降音质；拖动可调整优先级。

脚本格式与洛雪桌面/移动版一致：头部 `/** @name … @version … @author … */` 注释，
`lx.on('request', handler)` 返回 Promise<直链>，`lx.send('inited', { sources: {...} })`
声明平台（wy/tx/kw/kg/mg）与音质（128k/320k/flac/flac24bit）。

## 已知限制

- **脚本兼容范围**：实现了洛雪协议的全部宿主 API，但个别脚本若依赖 Node 专有模块、
  DOM、WebSocket、或桌面版特有行为，可能初始化或取链失败；失败信息会在导入/测试时给出。
  `lx.env` 报告为 `mobile`，与洛雪手机版一致。
- **搜索/歌词接口**是各平台 web 端公开接口，可能随平台调整失效；失效时对应平台报错，
  可切换其他平台，不影响已导入音源取链与本地下载播放。
- **音质**取决于曲目与脚本共同支持的档位；脚本返回什么直链就播什么，App 不校验
  直链实际音质与歌曲是否匹配（与洛雪宿主行为一致）。
- **ATS**：Info.plist 开了 `NSAllowsArbitraryLoads`，因为音源直链域名不可预知且可能为 http，
  无法逐个写例外。脚本导入链接仍强制 HTTPS。请只导入你信任的脚本——脚本虽在沙盒中，
  仍可通过 `lx.request` 访问任意网络地址。
- 咪咕搜索时长字段接口不返回，列表中显示 `--:--`，播放后以实际时长为准。
- 未做：账号登录、评论、MV、桌面小组件、CarPlay、歌单导入导出（洛雪歌单文件）。

## 目录结构

```
LXPlayer.xcodeproj/          # 可直接打开的工程（手写 pbxproj）
Package.swift                # 同一份源码的 SwiftPM 库声明（仅索引/浏览用）
LXPlayer/
  App/                       # 入口，组装各 Store
  Models/                    # Platform / Quality / Song / Playlist / 音源元数据
  Engine/                    # LXSourceEngine（JS 沙盒）、LXCrypto（utils）、SourceStore（导入/调度）
  Search/                    # HTTPClient、五平台搜索、歌词
  Player/                    # PlayerManager、LibraryStore、DownloadManager
  Views/                     # 发现/搜索/歌单/我的/音源管理/播放页/队列
  Resources/                 # Info.plist、Assets.xcassets（图标/强调色）
```

构建：GitHub Actions 自动编译未签名 IPA（push 到 main 触发），产物在 Actions 运行页的 Artifacts 下载。
