import SwiftUI
import SwiftData
import EchoReadKit

@main struct EchoReadApp: App {
    private let container: ModelContainer?
    private let startupError: String?
    init() {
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
