import SwiftUI

public struct HelpGuideView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @ObservedObject private var settings = ReaderSettingsStore.shared

    public init() {}

    public var body: some View {
        NavigationStack {
            List {
                Section(L10n.t("1. 导入书籍（支持 16 种本地格式）", "1. Import Books (16 Local Formats)")) {
                    helpRow(
                        icon: "plus.circle.fill",
                        title: L10n.t("拖拽或点击「+」导入", "Drag & Drop or Tap '+'"),
                        detail: L10n.t(
                            "支持 EPUB、PDF、MOBI/PRC/AZW/AZW3（免 DRM）、FB2、CBZ、TXT（自动识别 UTF-8 / GB18030 并智能分章）、Markdown、HTML、WebArchive、RTF、DOC/DOCX、ODT。所有文件 100% 存储在本地。",
                            "Supports EPUB, PDF, DRM-free MOBI/PRC/AZW/AZW3, FB2, CBZ, TXT (auto encoding & chapter split), Markdown, HTML, WebArchive, RTF, DOC/DOCX, and ODT. Everything stays 100% local."
                        )
                    )
                }

                Section(L10n.t("2. 翻页、排版与插图", "2. Paging, Fonts & Images")) {
                    helpRow(
                        icon: "book.pages",
                        title: L10n.t("单页 / 双页 & 连续翻页", "Single / Two-Page & Continuous Turning"),
                        detail: L10n.t(
                            "左右滑动或点页面左右边缘翻页，支持上下连续滚动；翻到章末/章首会轻停提示，稍微用力滑动或再翻一次即可进入下一章/上一章。点击顶部书名可随时展开全书目录。",
                            "Swipe or tap screen edges to turn pages, or switch to continuous vertical scroll. Pull slightly harder at chapter ends to cross chapters. Tap the book title to open the Table of Contents."
                        )
                    )
                    helpRow(
                        icon: "textformat.size",
                        title: L10n.t("5 种字体与 5 套莫兰迪配色", "5 Fonts & 5 Morandi Themes"),
                        detail: L10n.t(
                            "书架调色盘和「Aa」都能切换配色（雾灰、麦芽、橄榄、灰蓝、松烟），选择会自动保存。点「Aa」可切换苹方黑体、优雅宋体、清秀楷体、典雅仿宋、圆润圆体，自由调节字号、行距、页边距与段首缩进。",
                            "Choose from 5 Morandi themes (Fog, Malt, Olive, Slate, Ink) via the library palette or 'Aa'. Open 'Aa' to adjust fonts, font size, line height, margins, and paragraph indent."
                        )
                    )
                    helpRow(
                        icon: "photo",
                        title: L10n.t("插图放大与保存", "Image Zoom & Save"),
                        detail: L10n.t(
                            "点击书内插图/封面可全屏放大（滚轮缩放）；Mac 右键图片或点击大图预览右下角「保存图片」可直接保存原图，iPhone 可直接存入相册。",
                            "Tap any image to zoom fullscreen. Right-click (macOS) or tap 'Save' in the fullscreen preview to save images."
                        )
                    )
                }

                Section(L10n.t("3. 离线自然人声听书", "3. Offline Natural Audiobook TTS")) {
                    helpRow(
                        icon: "headphones",
                        title: L10n.t("智能跟随 & 后台持续朗读", "Smart Auto-Follow & Background Playback"),
                        detail: L10n.t(
                            "开启听书后画面自动跟随朗读内容滚动/翻页；手动翻看其他页面时不会抢画面，点击「回到朗读处」即可跳回并恢复跟随。切到其他 App 或锁屏时持续播放，每句自动保存断点。",
                            "The page follows spoken text automatically. Browse other pages freely without interrupting playback, and tap 'Locate' to jump back. Continues in the background and lock screen with exact sentence resume."
                        )
                    )
                    helpRow(
                        icon: "waveform",
                        title: L10n.t("如何免费下载苹果高清中文人声", "Download Free Apple Premium Voices"),
                        detail: L10n.t(
                            "Mac：系统设置 → 辅助功能 → 朗读内容 → 系统声音 → 管理声音 → 搜索中文，免费下载「悦 / 丽莲 / 翰（优质）」。\niPhone：设置 → 辅助功能 → 朗读内容 → 声音 → 中文，下载「悦 / 丽莲 / 翰（高品质）」，重启阅声即可使用。",
                            "macOS: System Settings → Accessibility → Spoken Content → System Voice → Manage Voices.\niOS: Settings → Accessibility → Spoken Content → Voices. Download Premium voices for free, then relaunch EchoRead."
                        )
                    )
                }

                Section(L10n.t("4. 划线、批注与本地备份", "4. Highlights, Notes & Local Backup")) {
                    helpRow(
                        icon: "highlighter",
                        title: L10n.t("选中即划线、批注与导出", "Highlights, Notes & Markdown Export"),
                        detail: L10n.t(
                            "选中文字可通过右键菜单或浮动条进行 4 色划线、写批注或「从这里开始朗读」。单本书支持一键导出 Markdown (.md) 笔记，侧栏「全部笔记」支持跨书检索。",
                            "Select text to highlight in 4 colors, add notes, or Read From Here. Export book notes to Markdown (.md) or search across all books in All Notes."
                        )
                    )
                    helpRow(
                        icon: "externaldrive",
                        title: L10n.t("一键本地 .zip 备份与恢复", "1-Click Local .zip Backup & Restore"),
                        detail: L10n.t(
                            "点击书架顶部硬盘图标可将全部书籍、阅读进度、分组与笔记打包为一个 .zip 文件存到硬盘或传到其他设备恢复，无云端丢文件风险。",
                            "Export your entire library, reading progress, and notes into a single local .zip archive and restore anytime."
                        )
                    )
                }

                #if os(macOS)
                Section(L10n.t("5. Mac 快捷键", "5. macOS Keyboard Shortcuts")) {
                    shortcutRow("Space", L10n.t("播放 / 暂停听书", "Play / Pause Audiobook"))
                    shortcutRow("← / →", L10n.t("上一页 / 下一页（分页模式）", "Previous / Next Page"))
                    shortcutRow("⌘ + ← / →", L10n.t("上一章 / 下一章", "Previous / Next Chapter"))
                    shortcutRow("⌘ + F", L10n.t("全书搜索", "Search in Book"))
                    shortcutRow("⌘ + B", L10n.t("添加 / 取消书签", "Toggle Bookmark"))
                    shortcutRow("ESC", L10n.t("关闭全屏大图或弹窗", "Close Fullscreen Image or Popup"))
                }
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
                }
            }
            .scrollContentBackground(.hidden)
            .background(settings.theme.popupColor)
            .foregroundStyle(settings.theme.textColor)
            .tint(settings.theme.detailColor)
            .navigationTitle(L10n.t("阅声使用帮助", "EchoRead Help"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.t("关闭", "Close")) { dismiss() }
                }
            }
        }
        .preferredColorScheme(settings.theme == .dark ? .dark : .light)
        .presentationBackground(settings.theme.popupColor)
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 560)
        #endif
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
                    .foregroundStyle(settings.theme.textColor.opacity(0.72))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
    }

    private func shortcutRow(_ key: String, _ desc: String) -> some View {
        HStack {
            Text(key)
                .font(.caption.monospaced().weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 6))
            Spacer()
            Text(desc)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}

public extension Notification.Name {
    static let echoReadOpenHelp = Notification.Name("EchoRead.OpenHelp")
}
