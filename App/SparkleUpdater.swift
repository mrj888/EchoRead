#if os(macOS)
import SwiftUI
import EchoReadKit
import Sparkle

/// 观察 Sparkle 是否允许发起更新检查（用于菜单按钮的可用状态）。
final class CheckForUpdatesViewModel: ObservableObject {
    @Published var canCheckForUpdates = false

    init(updater: SPUUpdater) {
        updater.publisher(for: \.canCheckForUpdates)
            .assign(to: &$canCheckForUpdates)
    }
}

/// 菜单栏「检查更新…」按钮，状态由 Sparkle 驱动。
struct CheckForUpdatesView: View {
    @ObservedObject private var viewModel: CheckForUpdatesViewModel
    private let updater: SPUUpdater

    init(updater: SPUUpdater) {
        self.updater = updater
        self.viewModel = CheckForUpdatesViewModel(updater: updater)
    }

    var body: some View {
        Button(L10n.t("检查更新…", "Check for Updates…"), action: updater.checkForUpdates)
            .disabled(!viewModel.canCheckForUpdates)
    }
}

/// 持有 Sparkle 标准更新控制器；macOS 端自动更新统一走这里。
final class SparkleUpdater {
    static let shared = SparkleUpdater()

    let controller: SPUStandardUpdaterController

    private init() {
        controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
    }

    var updater: SPUUpdater { controller.updater }

    func checkForUpdates() {
        controller.checkForUpdates(nil)
    }
}
#endif
