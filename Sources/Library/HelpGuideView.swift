import SwiftUI

public struct HelpGuideView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @ObservedObject private var settings = ReaderSettingsStore.shared

    public init() {}

    public var body: some View {
        #if os(macOS)
        VStack(spacing: 0) {
            EchoSheetHeader(
                L10n.t("阅声使用帮助", "EchoRead Help"),
                subtitle: "v\(UpdateChecker.currentVersion)",
                theme: settings.theme
            ) {
                Button(L10n.t("关闭", "Close")) { dismiss() }
                    .buttonStyle(EchoPillButtonStyle(theme: settings.theme, role: .secondary, size: .compact))
            }

            helpListContent
        }
        .background(settings.theme.sideColor)
        .foregroundStyle(settings.theme.textColor)
        .tint(settings.theme.detailColor)
        .preferredColorScheme(settings.theme == .dark ? .dark : .light)
        .presentationBackground(settings.theme.sideColor)
        .frame(minWidth: 540, minHeight: 580)
        #else
        NavigationStack {
            helpListContent
                .navigationTitle(L10n.t("阅声使用帮助", "EchoRead Help"))
                .toolbarBackground(settings.theme.popupColor, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L10n.t("关闭", "Close")) { dismiss() }
                    }
                }
        }
        .background(settings.theme.sideColor)
        .foregroundStyle(settings.theme.textColor)
        .tint(settings.theme.detailColor)
        .preferredColorScheme(settings.theme == .dark ? .dark : .light)
        .presentationBackground(settings.theme.sideColor)
        #endif
    }

    private var helpListContent: some View {
        List {
            Section(L10n.t("1. 导入书籍（16 种本地格式）", "1. Import Books (16 Local Formats)")) {
                helpRow(
                    icon: "plus.circle.fill",
                    title: L10n.t("拖拽或点击「+」导入", "Drag & Drop or Tap '+'"),
                    detail: L10n.t(
                        "支持 EPUB、PDF、MOBI/PRC/AZW/AZW3（仅限无 DRM 加密）、FB2、CBZ、TXT（自动识别 UTF-8 / GB18030 并智能分章）、Markdown、HTML、WebArchive、RTF、DOC/DOCX、ODT。所有文件 100% 存储在本地，导入时自动去重。",
                        "Supports EPUB, PDF, DRM-free MOBI/PRC/AZW/AZW3, FB2, CBZ, TXT (auto encoding & chapter split), Markdown, HTML, WebArchive, RTF, DOC/DOCX, and ODT. Everything stays 100% local with automatic deduplication."
                    )
                )
            }
            .listRowBackground(Color.clear)

            Section(L10n.t("2. 翻页、排版与插图", "2. Paging, Fonts & Images")) {
                helpRow(
                    icon: "book.pages",
                    title: L10n.t("单页 / 双页 & 目录导航", "Single / Two-Page & Navigation"),
                    detail: L10n.t(
                        "点击页面左右外侧边缘、键盘 ← / → 或滚轮翻页，单页模式支持上下滚动。宽屏左栏提供编号目录并可一键收起，点击顶部章节名也可快速展开全书目录；单击正文空白处隐藏或显示工具栏。",
                        "Click the outer page edges, press ← / →, or scroll to turn pages. Single-page mode also supports continuous vertical scroll. Use the collapsible left sidebar or tap the top chapter title for the Table of Contents."
                    )
                )
                helpRow(
                    icon: "textformat.size",
                    title: L10n.t("5 种字体与 5 套莫兰迪主题", "5 Fonts & 5 Morandi Themes"),
                    detail: L10n.t(
                        "书架调色盘和「Aa」都能切换主题（雾灰、麦芽、橄榄、灰蓝、松烟）。点「Aa」可切换苹方黑体、优雅宋体、清秀楷体、典雅仿宋、圆润圆体，自由调节字号、行距、页边距与段首缩进。",
                        "Switch between 5 Morandi themes (Fog, Malt, Olive, Slate, Charcoal) via the palette icon or 'Aa'. Open 'Aa' to change fonts, size, spacing, margins, and paragraph indent."
                    )
                )
                helpRow(
                    icon: "photo",
                    title: L10n.t("插图放大与保存", "Image Zoom & Save"),
                    detail: L10n.t(
                        "点击书内插图/封面可全屏放大（滚轮缩放，ESC 关闭）；Mac 右键图片或点击大图预览右下角「保存图片」可直接保存原图，iPhone / iPad 可存入相册。",
                        "Tap any image to zoom fullscreen (scroll to zoom, ESC to close). Right-click on macOS or tap Save in the fullscreen preview to save the original image."
                    )
                )
            }
            .listRowBackground(Color.clear)

            Section(L10n.t("3. 离线自然人声听书", "3. Offline Natural Audiobook TTS")) {
                helpRow(
                    icon: "headphones",
                    title: L10n.t("断点续听、自由翻页与定时停止", "Resume, Free Browse & Sleep Timer"),
                    detail: L10n.t(
                        "点右上角耳机图标或按 Space 从上次那一句继续朗读；居中听书条支持回到朗读处、上下句、倍速与「听书设置」（可设 15/30/60 分钟、播完本章或自定义分钟数停止）。手动翻页不打断播放，切后台或锁屏持续朗读。",
                        "Tap the headphones icon or press Space to resume from your last sentence. The centered bar includes Locate, prev/next sentence, speed, and Settings (15/30/60 min, end of chapter, or custom minutes). Plays continuously in the background."
                    )
                )
                helpRow(
                    icon: "waveform",
                    title: L10n.t("内置超轻离线人声（苏晴 / 林溪 / 陆川）", "Built-in Offline Neural Voices (Suqing / Linxi / Luchuan)"),
                    detail: L10n.t(
                        "已直接内置 8 MB 中英双语 24 kHz 神经语音模型（含智能多音字识别），无需下载语音包、无需联网，飞行模式开箱即用；也可在「听书音色设置」随时切换到苹果系统声音或自定义 OpenAI 兼容接口。",
                        "Includes a built-in 8 MB bilingual ZH/EN 24 kHz neural TTS engine with 3 ready-to-use voices (Suqing, Linxi, Luchuan) — zero downloads, works completely offline in airplane mode. You can also switch to Apple system voices or any OpenAI-compatible TTS endpoint anytime."
                    )
                )
            }
            .listRowBackground(Color.clear)

            Section(L10n.t("4. 划线、想法、书签与搜索", "4. Highlights, Notes, Bookmarks & Search")) {
                helpRow(
                    icon: "highlighter",
                    title: L10n.t("3 种划线样式 & 批注小气泡", "3 Highlight Styles & Note Bubbles"),
                    detail: L10n.t(
                        "选中文字可通过浮动条或右键选择荧光涂色、直线下划线、波浪线（4 种莫兰迪配色），写想法或「从这里开始朗读」。有想法的句尾会显示小气泡，Mac 悬停预览卡片，iOS 轻点查看编辑。",
                        "Select text to apply highlight, underline, or wavy underline in 4 Morandi colors, write a note, or Read From Here. Lines with notes show a small bubble — hover on macOS or tap on iOS to preview."
                    )
                )
                helpRow(
                    icon: "note.text",
                    title: L10n.t("独立「笔记 / 书签」与多选导出", "Dedicated Notes/Bookmarks & Export"),
                    detail: L10n.t(
                        "左栏底部「笔记」与「书签」已独立分栏：笔记顶栏支持「导出笔记」（保存 .md 或复制）与「多选 / 全选 / 批量删除」（均带二次确认）；书签支持同章按页记录多个位置并精准「跳转」。书架「全部笔记」可跨书检索并「跳转原文」。",
                        "Notes and Bookmarks are now separate panels: Notes offers Export (.md / copy) and Multi-select batch delete with confirmation; Bookmarks stores multiple page positions per chapter. All Notes in the library searches across books."
                    )
                )
                helpRow(
                    icon: "magnifyingglass",
                    title: L10n.t("全书搜索", "Full-Book Search"),
                    detail: L10n.t(
                        "点击左栏放大镜 / 底部「搜索」或按 ⌘+F，支持中英文关键词检索并点击直达原文。",
                        "Click Search or press ⌘+F to search Chinese and English keywords across the entire book."
                    )
                )
            }
            .listRowBackground(Color.clear)

            Section(L10n.t("5. 单文件夹书库、自动扫书与换机迁移", "5. Unified Library Folder, Auto-Scan & Migration")) {
                helpRow(
                    icon: "folder.badge.gearshape",
                    title: L10n.t("单文件夹直存 & 自动扫书（零冗余）", "Single Library Folder & Auto-Scan"),
                    detail: L10n.t(
                        "手机/iPad 在「文件 → 我的 iPhone → 阅声」中直接放入 16 种电子书即可自动识别上架（子文件夹名自动转为分组）；Mac/Windows 支持在硬盘菜单中「指定本地书库文件夹…」，不拷贝不删除原文件。",
                        "Drop books directly into the EchoRead folder (Files app on iOS, or any custom folder on Mac/Windows) to auto-index in place without duplicates; subfolders map to collections."
                    )
                )
                helpRow(
                    icon: "externaldrive",
                    title: L10n.t("四端换机自动识别 & 打包备份", "Cross-Device Restore & Backup"),
                    detail: L10n.t(
                        "书库目录内的 library-data.json 实时保存全部笔记、书签、进度与阅读设置；换机时把整个文件夹拷入新设备，打开阅声自动提示一键恢复。硬盘菜单也支持按需导出/恢复 .zip 备份与检查更新。",
                        "library-data.json stores all notes, bookmarks, progress, and settings. Copy the folder to a new Mac/iPhone/iPad/Windows device for automatic one-tap restore."
                    )
                )
            }
            .listRowBackground(Color.clear)

            #if os(macOS)
            Section(L10n.t("6. Mac 快捷键", "6. macOS Keyboard Shortcuts")) {
                shortcutRow("Space", L10n.t("播放 / 暂停听书", "Play / Pause Audiobook"))
                shortcutRow("← / →", L10n.t("上一页 / 下一页（分页模式）", "Previous / Next Page"))
                shortcutRow("⌘ + ← / →", L10n.t("上一章 / 下一章", "Previous / Next Chapter"))
                shortcutRow("⌘ + F", L10n.t("全书搜索", "Search in Book"))
                shortcutRow("⌘ + B", L10n.t("添加 / 取消当前页书签", "Toggle Page Bookmark"))
                shortcutRow("ESC", L10n.t("关闭全屏大图或弹窗", "Close Fullscreen Image or Popup"))
                shortcutRow("⌘ + ?", L10n.t("打开阅声使用帮助", "Open EchoRead Help"))
            }
            .listRowBackground(Color.clear)
            #endif

            Section(L10n.t("关于阅声", "About EchoRead")) {
                HStack {
                    Text(L10n.t("当前版本", "Version"))
                    Spacer()
                    Text("v\(UpdateChecker.currentVersion)")
                        .foregroundStyle(.secondary)
                }
                Button {
                    if let url = URL(string: "https://github.com/mrj888/EchoRead") {
                        openURL(url)
                    }
                } label: {
                    Label(L10n.t("访问 GitHub 开源主页", "Visit GitHub Repository"), systemImage: "safari")
                }
                Button {
                    if let url = URL(string: "https://x.com/lizooxxx") {
                        openURL(url)
                    }
                } label: {
                    Label(L10n.t("作者 X：@lizooxxx", "Author on X: @lizooxxx"), systemImage: "at")
                }
            }
            .listRowBackground(Color.clear)
        }
        .scrollContentBackground(.hidden)
        .background(settings.theme.sideColor)
    }

    private func helpRow(icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(settings.theme.detailColor)
                .frame(width: 26)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(settings.theme.textColor.opacity(0.76))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
    }

    private func shortcutRow(_ key: String, _ desc: String) -> some View {
        HStack {
            Text(key)
                .font(.caption.monospaced().weight(.semibold))
                .padding(.horizontal, EchoSpace.xs)
                .padding(.vertical, EchoSpace.xxs)
                .background(settings.theme.backgroundColor, in: RoundedRectangle(cornerRadius: EchoRadius.xs, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: EchoRadius.xs, style: .continuous)
                        .strokeBorder(settings.theme.textColor.opacity(0.12), lineWidth: 0.8)
                )
            Spacer()
            Text(desc)
                .font(.subheadline)
                .foregroundStyle(settings.theme.textColor.opacity(0.72))
        }
    }
}

public extension Notification.Name {
    static let echoReadOpenHelp = Notification.Name("EchoRead.OpenHelp")
}
