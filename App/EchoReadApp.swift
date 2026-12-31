import SwiftUI
import SwiftData
import EchoReadKit
#if os(macOS)
import AppKit

private final class EchoReadMacAppDelegate: NSObject, NSApplicationDelegate {
    private var windowCloseObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 防止主窗口关闭时，依附在上面的 SwiftUI .sheet 变成孤立僵尸弹窗（按钮失灵）
        windowCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: nil,
            queue: .main
        ) { note in
            guard let win = note.object as? NSWindow else { return }
            for sheet in win.sheets {
                win.endSheet(sheet)
                sheet.close()
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
#endif

@main struct EchoReadApp: App {
    #if os(macOS)
    @NSApplicationDelegateAdaptor(EchoReadMacAppDelegate.self) private var macAppDelegate
    #endif
    private let container: ModelContainer?
    private let startupError: String?
    init() {
        ReaderFontManager.registerBundledFontsIfNeeded()
        do {
            let config = ModelConfiguration(cloudKitDatabase: .none)
            container = try ModelContainer(
                for: BookRecord.self, HighlightRecord.self, BookmarkRecord.self, CollectionRecord.self,
                configurations: config
            )
            startupError = nil
        } catch {
            container = nil
            startupError = error.localizedDescription
        }
        #if os(macOS) && !SWIFT_PACKAGE
        // 启动 Sparkle 自动更新检查器（后台每 24 小时检查一次，菜单可手动触发）。
        UpdateChecker.shared.externalUpdateCheck = { SparkleUpdater.shared.checkForUpdates() }
        _ = SparkleUpdater.shared
        #endif
    }
    var body: some Scene {
        WindowGroup {
            if let container {
                LibraryView().modelContainer(container)
            } else {
                ContentUnavailableView(
                    "书库无法打开",
                    systemImage: "externaldrive.badge.exclamationmark",
                    description: Text(startupError ?? "未知错误")
                )
            }
        }
        #if os(macOS)
        .defaultSize(width: 1120, height: 760)
        .commands {
            #if os(macOS) && !SWIFT_PACKAGE
            CommandGroup(after: .appInfo) {
                CheckForUpdatesView(updater: SparkleUpdater.shared.updater)
            }
            #endif
            CommandGroup(replacing: .help) {
                Button(L10n.t("阅声使用说明", "EchoRead Help")) {
                    NotificationCenter.default.post(name: .echoReadOpenHelp, object: nil)
                }
                .keyboardShortcut("?", modifiers: [.command])
            }
        }
        #endif
    }
}
