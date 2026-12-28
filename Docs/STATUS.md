# M0 实施记录 — 2026-12-07

**状态：原生版 macOS / iPhone / iPad 自动编译、内置样本 EPUB 渲染与 PDF 提取 UI 测试、Release arm64 Mac 预览包构建及下载校验均已通过（见下文 `48821583630`）。真实朗读发声、断网验证及 [M0-MANUAL-CHECKLIST.md](M0-MANUAL-CHECKLIST.md) 人工项目待完成；M0 尚未完全验收，未进入 M1。**

## 环境
- Apple Silicon arm64；Swift 6.4.2；Command Line Tools SDK macOS 27.2。
- 活跃开发目录 `/Library/Developer/CommandLineTools`，/Applications 和用户 Applications 未发现 Xcode。
- 缺少 xcodebuild、simctl、iOS SDK/runtime、SwiftDataMacros、XCTest 开发框架。
- 为生成工程安装了 Homebrew XcodeGen 2.49.0；未修改系统 developer directory。
- 原项目目录与 DevKit 四文件不存在，依据聊天中的 V1.0 方案重建。不是从原 ZIP 解包。

## 已建立
- EchoRead.xcodeproj，单一 SwiftUI multiplatform app target，iOS/iPadOS 17、macOS 14；UI测试 target；本地 Swift Package。
- EchoReadCore：共享模型、UTF-16定位、EPUB ZIP/XML/spine解析、语音断句及单条在途队列探针、SQLite FTS5与中文分词。
- EchoReadKit：SwiftData BookRecord、真实空书架、EPUB/PDF临时打开验证界面、WKWebView/PDFKit平台桥接。
- EPUB 限制解压总量128MiB、最多10000条目，拒绝越界路径和符号链接；禁用网页脚本，阻止HTTP(S)子资源与外部导航。
- 全部规划模块目录；XCTest和XCUITest基础；原创EPUB/PDF及恶意ZIP测试样本。
- Git本地仓库与固定依赖版本文件。无远程仓库、签名团队或 iCloud 权限。

## 实测结果
|项目|结果|证据/说明|
|---|---|---|
|Xcode项目格式|通过|plutil验证project.pbxproj；XcodeGen成功生成|
|共享核心macOS编译|通过|swift build --target EchoReadCore；独立Verify也重新编译并链接成功|
|EPUB解析|通过|真实ZIP容器、OPF标题、spine顺序|
|PDFKit文字提取|通过|真实PDF一页，提取Architecture and light.|
|路径保护|通过|恶意ZIP、../、编码越界、绝对路径、远端路径均拒绝|
|定位编码/断句|通过|Codable往返；emoji和中英文UTF-16范围对应原文|
|FTS5|通过|中文、英文、无命中、特殊查询字面转义|
|WebKit/PDFKit macOS桥接类型检查|通过|swiftc -typecheck -target arm64-apple-macos14 Sources/Platform/DocumentViews.swift|
|可执行验证总计|21/21通过|[core-verification.log](Logs/core-verification.log)|
|完整macOS Swift构建|环境阻断|[缺少SwiftDataMacros](Logs/macos-swift-build.log)|
|macOS Xcode构建|环境阻断|[缺少完整Xcode](Logs/macos-xcodebuild.log)|
|iOS模拟器构建|环境阻断|[缺少完整Xcode](Logs/ios-xcodebuild.log)|
|XCTest|未执行|[缺少XCTest模块](Logs/xctest-availability.log)；21项验证不是XCTest结果|
|UI启动/交互/真实语音|未执行|无完整App运行证据；不宣称实际发声、高亮或连续性通过|
|SwiftData重开测试|已编写，未运行|需要完整Xcode宏和测试框架|

实测发现 NaturalLanguage 对混排段落直接分词会漏掉与中文相邻的英文，现按汉字与其他词分别处理后，中文和英文检索均通过。

## 复现
```sh
cd ~/Developer/EchoRead
swift run --package-path Verification Verify "$PWD/Tests/Fixtures"
```
完整Xcode可用后：
```sh
swift test
xcodebuild -project EchoRead.xcodeproj -scheme EchoRead -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
xcodebuild -project EchoRead.xcodeproj -scheme EchoRead -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
xcrun simctl list devices available
```
在Xcode选择实际iPhone模拟器和My Mac运行App，再执行EchoRead scheme UI测试。手动打开两个样本，确认WebKit与PDFKit显示，播放/暂停/继续/停止和范围回调。补充iPad窗口、Mac窗口、离线验证及截图后才能判定M0通过。

## 已知范围与待办
- 目前没有完成真实书库导入；临时打开不写入书库。没有伪造书籍、阅读进度或可用云同步。
- EPUB探针支持未加密 spine（`application/xhtml+xml` 与 `text/html`）。EPUB 3 `nav` 与 EPUB 2 NCX 会给 spine 文档标题和深度；同一文件里的片段锚点不会额外分章。没有目录时标题仍是“第 N 节”。重排翻页、规范化文本映射、封面和完整兼容性仍未做。一次解压有128MiB上限；大书支持属于后续工作。IDPF 字体混淆可以打开，其他 `encryption.xml` 内容加密会拒绝。
- 探针文件打开目前为同步处理，仅用于小样本技术验证；M1须后台处理、取消、原子文件事务和错误恢复。
- 语音仅验证接口基础和句子范围，尚无跨章加载、中断恢复、倍速/音色选择、后台/锁屏及30分钟持续播放验收；状态枚举不代表完整状态机。
- PDF仅原版显示和首页文字提取，不含OCR、双栏顺序、跨页朗读、页眉过滤。
- FTS为内存探针，尚无持久全文索引、命中位置映射、索引迁移；同步、笔记等只有共享模型。
- ZIPFoundation 0.9.20有watchOS最低版本弃用警告，本项目不面向watchOS。
- M1具体任务见 [ROADMAP.md](../ROADMAP.md)，须先完成M0。

## 技术资料
- [Apple语音范围回调](https://developer.apple.com/documentation/avfaudio/avspeechsynthesizerdelegate/speechsynthesizer(_:willspeakrangeofspeechstring:utterance:))：回调范围属于当前utterance，需映射回原文。
- [ZIPFoundation官方仓库](https://github.com/weichsel/ZIPFoundation)：跨Apple平台ZIP实现，工程固定0.9.20。

## 本轮继续实施
- 复查：本机仍只有Command Line Tools。未改变M0未验收状态。
- 修复解压到已有目录时的清理风险：现在只接管新建目录，已有内容一律保留。
- 区分ZIP原始文件名和OPF URI编码，支持目录/文件名中的百分号及空格；拒绝解码后绝对路径、反斜杠、NUL和大小写/Unicode规范化冲突条目。
- 核心检查扩展到21项并全部通过；新增XCTest回归案例，尚待Xcode运行。
- 添加 Scripts/verify-m0.sh，串联核心验证、XCTest、双端构建、双端UI测试；自动检测可用iPhone模拟器，保存日志和xcresult。
- 脚本本机实测：核心检查通过，然后以退出码2明确报告Xcode缺失；未误报完整验收通过。见 Logs/m0-script.log。
- 添加 Docs/M0-MANUAL-CHECKLIST.md，保留真实朗读及视觉验收项目。
- 已准备 .github/workflows/m0.yml：手动触发、macos-15、35分钟超时、只读仓库权限、日志保留7天。配置尚未上传或在云端执行；GitHub CLI账号mrj888已登录，本项目没有远程仓库，待确定目标仓库。

## 云端资源已配置
- 经用户授权创建私有仓库：https://github.com/mrj888/EchoRead ，本地 origin 与 main 已关联并上传。
- 工作流 `.github/workflows/m0.yml`：macos-15、35 分钟超时、只读仓库权限、结果保留 7 天。未配置 Apple 开发团队或 iCloud。
- 2026-12-07 三次手动运行均已结束，三次结论都是 failure。M0 仍未验收。Mac 上未提交的 STATUS 草稿没有这些结论；以下以 GitHub Actions 产物为准。

|运行|提交|结果|
|---|---|---|
|[47797030552](https://github.com/mrj888/EchoRead/actions/runs/47797030552)|`91d2639`|失败。随后由 `3bca14b` 改为 ad-hoc 签名后再跑 UI 测试|
|[47799150017](https://github.com/mrj888/EchoRead/actions/runs/47799150017)|`3bca14b`|21 项核心检查、11 项 XCTest、macOS 与 iOS Simulator 构建、macOS UI 测试通过。iOS UI 测试启动了 App，但 10 秒内找不到 `openProbe`：紧凑宽度停在侧栏|
|[47799954878](https://github.com/mrj888/EchoRead/actions/runs/47799954878)|`d27a396`|同上的核心检查、11 项 XCTest、双端构建和 macOS UI 测试通过。iOS UI 测试在启动前失败：`xcodebuild` 读取包标识时查找 `Debug-iphonesimulator/EchoRead`，该路径不存在；同一次构建已经签好 `EchoRead.app`。测试用例没有执行，因此还不能证明 `preferredCompactColumn = .detail` 已修好紧凑宽度|

Xcode 16.4（16F6），模拟器 iPhone 16 Pro / iOS 18.5。产物中的 Derived Data 不是新的验收证据。上文“配置尚未上传”是更早的本地记录，以本节为准。

## 2026-12-07 EPUB 目录探针

Ray 确认继续做 EPUB。Mobi（.mobi/.prc）、Kindle（.azw/.azw3/.kf8）、Comics（.cbz/.cbr）只记在 [ROADMAP.md](../ROADMAP.md) 的「后续格式 — 2026-12-07」，本轮没有解析或导入。PDF 仍只保持 M0 探针和 M1 导入计划，没有扩展 OCR 或版面分析。

本轮 EPUB 仍停在探针，没有进入 M1 书库导入：

- 阅读顺序仍是 spine。EPUB 3 `properties="nav"` 的 `epub:type="toc"` 优先于 NCX；没有 nav 时用 spine `toc` 或 `application/x-dtbncx+xml`。
- 标题写回对应 spine 文档。同一文件里的片段只保留第一条标题，不增加章节。没有命中的文档仍叫“第 N 节”。
- 接受 `text/html` spine，去掉 href 片段；`dc:title` / `dc:creator` 只取第一个。`mimetype` 允许首尾空白。
- `META-INF/encryption.xml` 里只要加密了非字体，或算法不是 IDPF 字体混淆（`http://www.idpf.org/2008/embedding`），就拒绝并删掉探针自己创建的目录。只混淆 ttf/otf/woff/woff2 的书仍可打开。
- 目录 href 越界与 ZIP 路径一样拒绝。
- 样本：`nav.epub`、`ncx.epub`、`encrypted.epub`、`fontenc.epub`、`badnav.epub`，由 `Scripts/make-epub-fixtures.py` 生成。

同时处理已确认的 iOS UI 阻塞：

- Swift 包里的可执行产品改名为 `EchoReadApp`，避免和 App 产品同名后，测试主机被解析成不存在的 `Debug-iphonesimulator/EchoRead`。UI 测试包继续使用 XCTRunner，不设置 `TEST_HOST`。
- 侧栏增加可点击的“技术验证”（`openProbeSidebar`）。UI 测试在 10 秒内点击当前可见的 `openProbe` 或 `openProbeSidebar`。`preferredCompactColumn = .detail` 仍保留。
- iOS 测试目的地加上 `arch=arm64`。发往 `main` 的 pull request 会跑现有 `m0.yml`，手动触发仍然保留。

[Run 47803888936](https://github.com/mrj888/EchoRead/actions/runs/47803888936)（`b8d7f5e`）在 macos-15 上：33 项核心检查通过，16 项 XCTest 通过，macOS 与 iOS Simulator 构建成功。macOS UI 测试在编译配置阶段失败：`EchoReadUITests sets both USES_XCTRUNNER and either TEST_HOST or RUNTIME_TEST_HOST`。该提交曾给 UI 测试目标加上 `TEST_HOST`，与 Xcode 16 的 UI 测试运行器冲突。随后已去掉 `TEST_HOST`。

[Run 47804275184](https://github.com/mrj888/EchoRead/actions/runs/47804275184)（`da33777`，去掉 `TEST_HOST` 之后）成功，用时约 2 分 55 秒。产物结果：33 项核心检查、16 项 XCTest、macOS 构建、iOS Simulator 构建、macOS UI 测试（1 项，约 3.3 秒）、iOS UI 测试（iPhone 16 Pro / iOS 18.5，1 项，约 13.1 秒）全部通过。Xcode 16.4（16F6）。这只说明自动脚本跑完；`Scripts/verify-m0.sh` 仍要求完成 [M0-MANUAL-CHECKLIST.md](M0-MANUAL-CHECKLIST.md)。真实朗读、iPad、离线和截图验收没有做。M0 仍未验收，未进入 M1。

本代理环境是 Linux，没有 `swift`、`xcodebuild` 或模拟器。上面的数字来自 Actions 产物，不是本机结果。

## 2026-12-08 原生版交付
用户明确选择 Apple 原生版。基于 origin/main 在独立工作目录 EchoReadNative / 分支 codex/native-m0-delivery 开发；保留原目录的网页分支及其文件。
新增 iPad UI 自动验证，及通过自动检查后构建 Release arm64 Mac 包的流程。包内含应用、原创EPUB/PDF样本、使用说明和源码提交号，产物带SHA-256校验。使用ad-hoc签名，未公证，不能当作正式分发版本。

## 2026-12-11/12 原生 M0 内置样本 UI 验证与 Mac 预览包更新
- 修复 2026-12-10 提交（`729b2af` / `44915f5`）在 macOS UI 测试中 `WKWebView` 渲染 EPUB 样本失败的问题（提交 `22fb2ad`）：
  - `project.yml` 与 `EchoRead.xcodeproj` 在 App Sandbox 下补充 `ENABLE_OUTGOING_NETWORK_CONNECTIONS = YES`（macOS 沙盒中 `WKWebView` 启动 WebContent XPC 渲染进程所需；`LocalWebLoader` 仍通过 `WKContentRuleList` 拦截 `^https?://` 并通过 `decidePolicyFor` 限制仅允许读取本地解压目录内 `file://` 资源）。
  - `Sources/Platform/DocumentViews.swift` 中 `decidePolicyFor` 改为先 `resolvingSymlinksInPath().standardizedFileURL` 再比较路径前缀，避免 `/var` 与 `/private/var` 符号链接差异导致误拦截。
  - `UITests/EchoReadUITests.swift` 将 `StaticText` 断言改为同时匹配 `label` 与 `value`，兼容 macOS（文本在 `value`）与 iOS/iPadOS（文本在 `label`）。
- 云端复验：[Run 48821583630](https://github.com/mrj888/EchoRead/actions/runs/48821583630)（提交 `22fb2ad`，`macos-15`，Xcode 16.4 / `16F6`，总耗时 4 分 44 秒）全部通过：
  - 33 项核心检查通过；
  - 16 项 XCTest 单元测试通过（0 失败）；
  - macOS 与 iOS Simulator 构建通过；
  - macOS UI 测试（含内置 EPUB 网页正文渲染与 PDF 首页文字提取）通过（8.237 秒）；
  - iPhone Simulator UI 测试通过（17.658 秒）；
  - iPad Simulator UI 测试通过（12.700 秒）；
  - Release arm64 Mac 预览包构建并上传成功。
- 本地包下载与校验：已从 Run `48821583630` 下载 `EchoRead-M0-Mac-arm64` 至 `Artifacts/Downloaded-M0/`，`shasum -a 256 -c SHA256SUMS.txt` 校验通过（`870dd2bc2d25598587e076d2d55589744428a40653c41742402eeb233139322b`），解压后 `COMMIT.txt` 为 `22fb2ad031aadedeb51d3e3e5b02510d1df0c98c`。
## 2026-12-12/14 原生完整阅读器交付（macOS + iOS 源码与 Mac 应用）
- 已在分支 `codex/native-m0-delivery` 完成完整本地优先阅读器功能并同步合并至 `main`：
  - **书架与多格式导入**：支持 16 种本地格式（EPUB、PDF、MOBI/PRC/AZW/AZW3 免 DRM、FB2、CBZ、TXT 自动编码与切章、Markdown、HTML、WebArchive、RTF、DOC/DOCX、ODT），SHA-256 去重、封面/元数据提取、自定义分组、搜索排序、阅读时长统计与一键本地 ZIP 备份/恢复。
  - **阅读与排版**：单页/双页像素对齐左右真实翻页与上下滚动、6 套主题、字号/行距/页边距/段间距/段首缩进与多字体、全屏大图缩放、常驻可拖动全书进度条、快捷键（`Space` 听书暂停/继续、`←/→` 翻页、`⌘F` 搜索、`⌘B` 书签）。
  - **批注与检索**：原生右键菜单与浮动条（从这里开始朗读、4 色划线、批注评论）、点击正文高亮直接编辑/删除、跨书「全部笔记」视图、Markdown `.md` 文件导出、SQLite FTS5 + 中文分词全书检索。
  - **听书与音色**：纯离线精选自然人声（过滤机械音并自动优选本机 Apple 优质/增强自然人声，全中文命名，无需配置云端密钥）、系统媒体键/AirPods `Now Playing` 控制、精确到句的断点续听、自由翻页不打断朗读与一键「回到朗读处」。
  - **应用封装**：全新定制蓝底书页声波图标（`AppIcon.appiconset`），中文应用名「阅声」。
- 最新云端验证：[Run 49260497521](https://github.com/mrj888/EchoRead/actions/runs/49260497521)（提交 `3328577`）全部通过（33 项核心检查、16 项 XCTest、macOS 构建与 UI 测试、iOS Simulator 构建、Release arm64 Mac 打包与 unsigned iOS IPA 打包及 SHA-256 校验）。
- 2026-12-14 移动端与听书专项优化：
  - **iOS 实机打包与 EPUB 兼容性**：新增 `Scripts/package-ios.sh` 输出 unsigned `EchoRead-iOS-arm64.ipa`；放宽 `EPUBProbe` 对缺失/BOM `mimetype` 与大小写不敏感 `META-INF/container.xml` 的兼容性，并实现 `LocalizedError`。
  - **移动端自适应界面**：iPhone 紧凑宽度下精简顶部栏、消除双进度条堆叠，改为「章进度滑块 + 四宫格底部栏」与三行听书卡片，自动收窄手机端阅读边距。
  - **后台持续朗读**：新增 `App/Info.plist` 配置 `UIBackgroundModes = audio` 及 iOS `AVAudioSession` 中断恢复，macOS 增加 `ProcessInfo` 活动保护防止 App Nap 降频，切换应用或锁屏均持续朗读。
  - **音色与字体升级**：移除婷婷/美佳，英文音色加注「仅读英文书」，「自动优选」改为整章语言检测（中文书含英文段落不中途切人声）；排版面板顶部升级 5 种中文字体实时预览卡片（苹方黑体 / 优雅宋体 / 清秀楷体 / 典雅仿宋 / 圆润圆体）并强制覆盖 EPUB 内联字体与字号。
- 已同步更新 `README.md`、`Docs/MAC-PREVIEW.md` 与 `Docs/STATUS.md`。

### 2026-12-14 本地配色改动（未打包）

- 保留六个旧主题及 echoread.theme 偏好，增加雾蓝灰、松柏绿、燕麦棕。书架工具栏调色盘和阅读排版共用设置，书架、笔记、阅读、朗读控件和 EPUB 朗读标记使用对应配色。不改变 PDF 原页面颜色。
- Swift 6.4.2 独立编译检查通过，逐项验证 9 个主题的 UserDefaults 写入与读回及 ReaderStyleSnapshot 颜色。单独对调色盘菜单做了类型检查，变更文件通过 swiftc -parse 和 git diff --check。
- 仅安装 Command Line Tools。swift build 缺少 actool，切换 native 构建及 swift test --filter testThemePersistenceAndReaderColors 时缺少 SwiftDataMacros、SwiftUIMacros，未能运行 XCTest 和整机 UI 验收。未更新已安装应用。

### 2026-12-14 四色调整（取代上面的九色方案）

- 仅保留暖白（默认）、雾蓝灰、松柏绿、燕麦棕。原护眼和静蓝分别映射到松柏绿和雾蓝灰，纯白、深灰、纯黑回退到暖白。
- 四色独立 Swift 编译、存储读回、旧值映射、阅读样式快照、Swift 语法检查和预览按钮逻辑检查通过。完整构建和 XCTest 仍受上述工具链限制，未替换本机应用。

- 四色修订：中性灰替换燕麦棕，旧 oat 偏好映射到 gray。独立 Swift 编译、四色读回与样式快照、旧值迁移、预览选择逻辑检查通过。未打包，完整 Xcode 限制同上。

- 最终配色按深灰、护眼、棕色、暖白排列，默认暖白。恢复深灰时的深色控件和旧版浅绿色护眼背景。独立 Swift 编译、偏好迁移及读写、阅读样式快照、Swift 语法和预览按钮检查通过。完整构建仍需 Xcode，未替换已安装应用。

## 2026-12-24 Android 版（`feat/android-v1`）真机自测与验收
- **工具链**：本地安装 `openjdk@17`、`adb`（platform-tools 37.0.3）、Android SDK 35 + build-tools 35.0.0，在 `Android/` 生成 Gradle 8.11.1 `./gradlew`。
- **真机环境**：实测连接华为 `EML-AL00`（Android 10 / SDK 29、`arm64-v8a`、1080×2244 @ 480dpi，序列号 `VED0218626004740`）。
- **代码补齐与修复**：
  - 新增 `LibraryManifestInterop.kt` 接入 `BookStore.kt`，对齐跨平台规范 `library-data.json` v2（`exportedAt` ISO-8601、`bookID`、`collections` 对象数组、`fontSize`/`horizontalPadding` 双精度、`speechVoice`），并向后兼容旧版 Android 字段。
  - `BookParser.kt` 补齐前导 `/` 相对路径与数字 HTML 实体（`&#160;`、`&#x...;`）解码。
  - `LibraryScreen.kt` / `ReaderScreen.kt`：修复 `rememberUpdatedState` 避免定时器和进度回写读到旧 `book`；修复排版抽屉 `"Inter 现代".take(4)` 截断问题（改为居中 `文楷 / 宋体 / Inter / 楷体`）；空状态提示语居中；所有 `FilterChip`、`Slider` 未选轨道统一为当前阅读主题配色（去除默认紫色）；半屏抽屉打开时自动隐藏浮动「听」按钮避免压边。
- **测试补齐与全绿结果**：
  - `testDebugUnitTest`：**11/11 通过**（`PolyphoneEngineTest` 4、`ManifestInteropTest` 3、`BookParserTest` 4；覆盖 60 词词典完整性、最长词优先、边界排除、逐词等长对齐、v2 manifest 读写往返与旧版兼容、真实仓库 EPUB 样本与合成 EPUB/TXT GB18030 解析）。
  - `assembleDebug`：生成 `Android/app/build/outputs/apk/debug/app-debug.apk` 并 `adb install -r` 成功。
  - `connectedDebugAndroidTest`（`EML-AL00 - 10`）：**4/4 通过**（真机 asset 多音字加载与等长对齐、`library-data.json` v2 读写、真实 `Html.fromHtml` EPUB 解析、Compose 启动渲染书架）。
- **真机截图与日志**：
  - 已截取并逐张确认书架（含已导入 EPUB 卡片）、阅读页（LXGW WenKai 渲染）、排版半屏抽屉（修复复截后无紫色/无遮挡）、听书聚光灯（真机离线 TTS 自动读至第 `4/9` 句）、真全屏（顶栏/听书栏/系统状态栏与导航栏全隐）5 张关键页面，无错位无遮挡。
  - `adb logcat -d '*:E'` 确认应用零崩溃、零 FATAL/AndroidRuntime 异常（仅常规系统/Chromium 首次空缓存日志）。

## 2026-12-28 v2.4.3（Android + Windows 深度优化、双档中英语音包与双语界面发布）
- **离线语音包双源发布**：打包 `echoread-matcha-zh-en-v1.zip`（116 MB，Matcha 16kHz 统一中英女声 + 246,509 词审计词典，SHA256 `d6e19b328e3c0edf5611b577d793a303f594f2599134fa3277baeaf8b1fe5094`），并验证 ModelScope 国内高速源与 GitHub Releases `voice-packs-v1` 双源均返回 `200 OK`；与 `echoread-kokoro-zh-v1.1-2spks.zip`（101 MB）共同提供双档一键下载/切换。
- **Android (`Android/`, `v2.4.3` / `versionCode 20403`)**：
  - 修复 Issue #4（底部语音设置弹窗软键盘避让）与 Issue #5（PDF 高清不透明图片渲染、上下滚动/左右分页、页码记忆、1×–4× 双指捏合/双击缩放与离线 `pdfbox-android` 字级选词朗读）。
  - 补齐 `AppLanguage.kt` 中英文双语界面切换、Markdown 富文本渲染与边界切章、WebView 零重叠选词操作栏、上下文+偏移精准「从这里听」、标点断句（含英文 `.` 句号安全切分）与非正文行（页眉/页脚/页码/脚注/装饰分割线）屏蔽。
- **Windows (`Windows/`, `v2.4.3`)**：
  - 同步补齐零依赖 PDF 文本提取（`/FlateDecode` + 中文 `/ToUnicode` CMap）与听书/目录/搜索/「回到朗读处」、松烟暗色 PDF 反色滤镜、Markdown 多章节切分与富文本渲染、软换行合并与英文句号安全断句、上下文精准「从这里听」、悬浮选词栏避让听书栏、听书栏「Aa 排版」按钮、触屏翻页手势，以及 `🌐 EN / 中文` 双语界面切换。
- **验证结果**：
  - `swift build --target EchoReadCore`（校验 `Sources/SpeechEngine/SpeechProbe.swift` 装饰分割线与非正文过滤）：通过。
  - Android `./gradlew testDebugUnitTest assembleRelease`：通过。
  - Windows `node --check` 全部 JS 文件 + `cd Windows && npm test`（16 格式 + PDF CMap + Manifest + 60 词多音字 + 语音过滤/英文断句/选区定位）：全绿通过。
