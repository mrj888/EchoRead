# 阅声 EchoRead `v1.3.0`

> **这是什么？**  
> **阅声（EchoRead）** 是一款开源、纯本地优先、无广告、不强制云同步的跨平台电子书阅读与离线听书软件，支持 **macOS 14+ / iOS 17+ / iPadOS 17+ / Windows 10 & 11 (x64)**。书库与笔记 100% 存储在你自己的设备上，断网也能免费使用自然人声听书。
>
> **支持什么格式？（共 16 种本地格式，拖入即读）**  
> `EPUB` · `PDF` · `MOBI` / `PRC` / `AZW` / `AZW3` · `FB2` · `CBZ` · `TXT` · `Markdown (.md)` · `HTML` · `WebArchive` · `RTF` · `DOC` / `DOCX` · `ODT`
>
> **最新版下载**：[GitHub Releases](https://github.com/mrj888/EchoRead/releases) ｜ **版本更新日志**：[CHANGELOG.md](CHANGELOG.md) ｜ **开源协议**：[MIT License](LICENSE) ｜ **作者 X**：[@lizooxxx](https://x.com/lizooxxx)

---

## 界面预览

<table>
  <tr>
    <td align="center" width="33%">
      <img src="Docs/Screenshots/mac-library.png" alt="Mac 书架" height="360" /><br/>
      <sub><b>macOS 书架</b> · 本地书库与阅读进度</sub>
    </td>
    <td align="center" width="38%">
      <img src="Docs/Screenshots/mac-reader-tts.png" alt="Mac 双页阅读与离线听书" height="360" /><br/>
      <sub><b>macOS 双页排版 + 离线自然人声听书</b></sub>
    </td>
    <td align="center" width="29%">
      <img src="Docs/Screenshots/ios-reader-tts.png" alt="iPhone 沉浸阅读与听书" height="360" /><br/>
      <sub><b>iPhone 沉浸阅读 + 听书面板</b></sub>
    </td>
  </tr>
</table>

---

## 核心功能

### 1. 书架管理与 16 种格式导入
- **拖拽或按钮导入**：点击右上角 `+` 或直接把本地电子书/文档拖进书架，自动 SHA-256 去重、提取封面/书名/作者/目录并持久化保存在本机。
- **支持 16 种本地格式**：
  - **电子书**：`EPUB`、`PDF`、`MOBI` / `PRC` / `AZW` / `AZW3`（免 DRM 原生解压）、`FB2`
  - **漫画 / 图集**：`CBZ`（自动按页序生成图文书，首页作封面，支持全屏大图缩放）
  - **文本与办公文档**：`TXT`（自动识别 UTF-8 / GB18030 编码并智能切分章节）、`Markdown (.md)`、`HTML`、`WebArchive`（Safari 网页归档）、`RTF`、`DOC` / `DOCX`、`ODT`
- **书库整理**：支持「全部书籍」「最近阅读」「全部笔记」、自定义分组、书架搜索、多维度排序，以及单本书已读时长与阅读进度展示。

### 2. 沉浸阅读与真实翻页
- **双页 / 单页自由切换**：
  - 点击顶部工具栏 **📖 书页图标** 或进入 **`Aa`（排版与主题）** 一键切换。
  - **双页模式**自动启用左右真实翻页（带中缝书脊线，按窗口整宽像素对齐分页，不偏位不截断）；**单页模式**可在「上下滚动」与「左右翻页」间自由切换。
  - 支持点击页面左右边缘、键盘 `← / →`、滚轮/触控板翻页，章尾/章首自动续切下一章/上一章。
- **6 套阅读主题与 5 种中文字体**：暖白、纯白、护眼、静蓝、深灰、纯黑；支持 **苹方黑体 / 优雅宋体 / 清秀楷体 / 典雅仿宋 / 圆润圆体** 实时预览切换，支持字号（12–36 pt）、行距、页边距、段间距、段首缩进（首行空两格），并强制覆盖电子书自带锁死字体与字号样式。
- **双端自适应界面**：
  - **macOS / iPad**：宽屏顶部工具栏 + 双页真实翻页 + 常驻全书进度条。
  - **iPhone 移动端**：精简顶部栏 + 底部「章进度滑块 + 四宫格（目录 / 笔记 / 听书 / 排版）」+ 三行听书卡片 + 自动收窄手机阅读边距，杜绝底部功能堆积。
- **沉浸交互与大图预览**：单击正文空白处隐藏/展开工具栏；点击正文插图直接全屏放大查看（支持滚轮缩放、`ESC` 关闭、一键保存原图）；底部常驻可拖动全书进度滑块，随时直达全书任意章节/页码。

### 3. 划线、批注、书签与全书检索
- **选中文字即操作**（支持**原生右键菜单**与**底部浮动条**）：
  - **从这里开始朗读**
  - **4 色划线**（明黄、阅读蓝、青绿、浅粉）
  - **批注 / 写评论**、复制
- **点击正文已划线文字**：直接弹出批注编辑窗，可改颜色、改评论或一键删除划线。
- **全局笔记库 & 导出**：书架左侧「全部笔记」可跨书检索全部划线与评论并一键跳转原文；单本书支持将划线、批注、书签直接保存为本地 `.md` 文件或复制到剪贴板。
- **全书搜索**：内置 SQLite FTS5 + 中文分词引擎，支持中英文关键词全书检索并点击直达章节/页码。

### 4. 离线听书朗读（精选自然人声 + 后台持续播放）
- **本机精选离线人声**：自动过滤早期机械音及低清婷婷/美佳，保留本机高品质自然中文人声（如 **丽莲 / 悦 / 翰**）与标注「仅读英文书」的英文人声，开箱即用、无需配置密钥、断网免费无限听。
- **整书语言智能匹配**：开启「自动优选」时按整章语言匹配人声——**中文书中出现英文段落不会中途突兀切换人声**；检测到整本英文书时自动切换英文人声。
- **切后台 & 锁屏持续朗读**：iOS 已配置 `UIBackgroundModes = audio` 后台音频与音频中断恢复，macOS 自动阻止 App Nap 降频；切换到微信/浏览器或锁屏时均持续朗读，仅在点击暂停或关闭时停止，支持锁屏/控制中心/Mac 媒体键/AirPods 控播。
- **听书不抢画面 + 一键回到朗读处**：朗读时可自由翻页浏览前后章节不打断播放；点击听书条上的 **「📍 回到朗读处」**（手机端「定位」）或点击正在读的那句文字即可瞬间定位回朗读所在页。
- **精确断点续听 & 睡眠定时**：每读一句自动落盘保存进度，意外关闭再打开仍可从上次那一句继续；支持倍速（0.75x–2.0x）与睡眠定时（15/30/60 分钟或播完本章）。

### 5. 一键本地备份与恢复（零云同步丢文件风险）
- 点击书架右上角 **硬盘图标「备份」→ 导出完整本地备份…**，可将全部书籍、封面、阅读进度、阅读时长、分组、划线、批注与书签打包为单个 `.zip` 存至外置硬盘或任意目录，随时一键无损恢复（也可通过 AirDrop 传到 iPhone / iPad 恢复）。

---

## 快捷键一览（macOS）

| 快捷键 | 功能 |
|---|---|
| `Space`（空格键） | 播放 / 暂停听书（搜索或输入批注时自动避让） |
| `←` / `→` | 上一页 / 下一页（分页模式） |
| `⌘ + ←` / `⌘ + →` | 上一章 / 下一章（或 PDF 上/下一页） |
| `⌘ + F` | 打开全书搜索 |
| `⌘ + B` | 添加 / 取消当前位置书签 |
| `ESC` | 关闭全屏大图预览 |

---

## 安装与使用指南

### macOS 安装（Apple Silicon M1/M2/M3/M4）
1. 从 GitHub Actions 产物下载 `EchoRead-M0-Mac-arm64.zip` 并解压，将 `阅声.app`（或 `EchoRead.app`）拖入「应用程序」文件夹。
2. **首次打开提示**：由于目前使用 ad-hoc 本地签名（尚未进行 Apple Developer ID 公证），首次双击如遇系统拦截，请按住 **Control 键点击图标 → 打开**，或前往 **系统设置 → 隐私与安全性** 底部点击「仍要打开」。

### Windows 安装（Windows 10 / 11 x64）
1. 从 GitHub Actions 的 `EchoRead Windows build` 产物下载 `EchoRead-Windows-x64`：
   - **免安装绿色版**：`EchoRead-Windows-x64-Portable.exe`（双击直接运行，无需安装）
   - **标准安装版**：`EchoRead-Windows-x64-Setup.exe`（支持自定义安装路径与创建桌面快捷方式）
2. 支持 16 种本地格式拖拽导入、单/双页与微信读书式连续翻页、6 套主题、5 种中文字体（微软雅黑 / 宋体 / 楷体 / 仿宋 / 黑体）、右键划线/批注/从这里开始朗读、全书搜索、本地 `.zip` 备份与恢复、以及 Windows 离线语音后台持续朗读。
3. **本地开发构建（Windows）**：
   ```sh
   cd Windows
   npm install
   npm test
   npm run build:win
   ```

### iPhone / iPad 安装（通过 Sideloadly 自签名）
1. 从 GitHub Actions 产物下载 `EchoRead-iOS-arm64.ipa`。
2. 用数据线将 iPhone / iPad 连接到 Mac 并点击「信任此电脑」，打开 [Sideloadly](https://sideloadly.io/)，把 `.ipa` 拖进去，填入 Apple ID 点 **Start** 即可安装。
3. 首次打开前，在 iPhone 进入 **设置 → 通用 → VPN 与设备管理** 信任对应开发者证书（iOS 16+ 需同时开启 **设置 → 隐私与安全性 → 开发者模式**）。

### 强烈推荐：下载免费离线高清中文人声（Mac 与 iPhone 各自下载一次）
- **Mac**：打开 **系统设置 → 辅助功能 → 朗读内容 → 系统声音 → 管理声音（ⓘ）**，搜索 **中文**。
- **iPhone / iPad**：打开 **设置 → 辅助功能 → 朗读内容 → 声音 → 中文（中国大陆）**。

免费下载以下 **高品质 / 优质（Premium）** 离线人声：
- **Yue（悦）** — 阅声内显示为 `普通话 · 悦（自然女声）`
- **Lilian（丽莲）** — 阅声内显示为 `普通话 · 丽莲（自然女声）`
- **Han（翰）** — 阅声内显示为 `普通话 · 翰（自然男声）`

下载完成后重启 **阅声** 即可自动识别并优先使用，永久免费、完全离线。

---

## 开发者构建与云端打包

- **技术栈**：Swift 5.9+、SwiftUI、SwiftData、WKWebView（`WKContentWorld.defaultClient` 隔离桥接 + `WKContentRuleList` 拦截外链）、PDFKit、AVFoundation、MediaPlayer、SQLite3 FTS5 + NaturalLanguage、ZIPFoundation (`0.9.20`)。
- **工程结构**：
  - `Sources/Core`：共享模型、备份归档、多格式解析（MOBI/AZW3/FB2/CBZ）
  - `Sources/EPUBEngine`：EPUB 容器安全解压、OPF/Nav/NCX 解析、纯文本提取
  - `Sources/Persistence`：SwiftData 模型、原子导入与多格式转换、本地备份/恢复、Markdown 导出
  - `Sources/Library`：书架、分组、全局笔记库与 M0 诊断面板
  - `Sources/Reader`：沉浸阅读器、单/双页翻页、主题排版、右键菜单、离线自然人声听书引擎
  - `Sources/Search`：SQLite FTS5 + 中英文分词检索
- **本地构建（需完整 Xcode）**：
  ```sh
  swift test
  xcodebuild -project EchoRead.xcodeproj -scheme EchoRead -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
  xcodebuild -project EchoRead.xcodeproj -scheme EchoRead -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
  ```
- **云端自动构建与打包**：`.github/workflows/m0.yml` 在 `macos-15` 上自动执行核心验证、单元测试、macOS UI 测试、iOS 模拟器编译，并打包输出 Apple Silicon `EchoRead-M0-Mac-arm64.zip`、unsigned `EchoRead-iOS-arm64.ipa` 与对应 `SHA256SUMS`。
- 详细开发记录与验证日志见 [Docs/STATUS.md](Docs/STATUS.md) 与 [ROADMAP.md](ROADMAP.md)。
