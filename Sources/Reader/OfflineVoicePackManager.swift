import CryptoKit
import EchoReadCore
import Foundation

/// 阅声离线自然语音包管理器（Kokoro v1.1 精简双音色：zf_001 温润女声 + zm_009 沉稳男声）
/// - 100% 离线推理（Apache-2.0），装好后飞行模式永久可用
/// - 支持国内直连镜像自动回退 + 断点进度显示 + 本地 .zip 导入兜底
@MainActor
public final class OfflineVoicePackManager: NSObject, ObservableObject {
    public static let shared = OfflineVoicePackManager()

    public static let packID = "echoread-kokoro-zh-v1.1-2spks"
    public static let femaleVoiceID = "sherpa:zf_001"
    public static let maleVoiceID = "sherpa:zm_009"
    public static let expectedArchiveSizeMB = 101

    /// 候选下载源：点击下载时先并发竞速（4s 超时 Range 探针），自动选择最快连通的线路，其余按顺序兜底
    public static let mirrorSources: [(label: String, url: URL)] = [
        ("魔搭国内高速", URL(string: "https://modelscope.cn/models/raymo1/echoread-voice-packs/resolve/master/echoread-kokoro-zh-v1.1-2spks.zip")!),
        ("GitHub 直连", URL(string: "https://github.com/mrj888/EchoRead/releases/download/voice-packs-v1/echoread-kokoro-zh-v1.1-2spks.zip")!),
        ("国内镜像 1", URL(string: "https://ghfast.top/https://github.com/mrj888/EchoRead/releases/download/voice-packs-v1/echoread-kokoro-zh-v1.1-2spks.zip")!),
        ("国内镜像 2", URL(string: "https://gh-proxy.com/https://github.com/mrj888/EchoRead/releases/download/voice-packs-v1/echoread-kokoro-zh-v1.1-2spks.zip")!)
    ]

    public enum PackStatus: Equatable {
        case notInstalled
        case downloading(progress: Double, detail: String)
        case installing
        case installed(sizeMB: Int)
        case failed(String)

        public var isInstalled: Bool {
            if case .installed = self { return true }
            return false
        }

        public var isBusy: Bool {
            switch self {
            case .downloading, .installing: return true
            default: return false
            }
        }
    }

    @Published public private(set) var status: PackStatus = .notInstalled

    private var downloadTask: Task<Void, Never>?

    private override init() {
        super.init()
        refreshStatus()
    }

    public var packRootDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return appSupport
            .appendingPathComponent("EchoRead", isDirectory: true)
            .appendingPathComponent("VoicePacks", isDirectory: true)
            .appendingPathComponent(Self.packID, isDirectory: true)
    }

    /// 定位包含 `model.int8.onnx` 与 `voices.bin` 的实际模型目录（兼容 zip 顶层嵌套文件夹）
    public func resolvedModelDirectory() -> URL? {
        let fm = FileManager.default
        let root = packRootDirectory
        if isValidModelDir(root) { return root }
        if let children = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for child in children where isValidModelDir(child) {
                return child
            }
        }
        return nil
    }

    private func isValidModelDir(_ dir: URL) -> Bool {
        let fm = FileManager.default
        let required = ["model.int8.onnx", "voices.bin", "tokens.txt", "lexicon-zh.txt", "espeak-ng-data", "dict"]
        return required.allSatisfy { fm.fileExists(atPath: dir.appendingPathComponent($0).path) }
    }

    public func refreshStatus() {
        if let modelDir = resolvedModelDirectory() {
            let bytes = Self.directorySize(at: modelDir)
            let mb = max(1, Int((Double(bytes) / 1_048_576.0).rounded()))
            status = .installed(sizeMB: mb)
        } else if !status.isBusy {
            status = .notInstalled
        }
    }

    public func cancelDownload() {
        downloadTask?.cancel()
        downloadTask = nil
        refreshStatus()
    }

    public func startDownload() {
        guard !status.isBusy else { return }
        downloadTask?.cancel()
        downloadTask = Task { [weak self] in
            guard let self else { return }
            self.status = .downloading(progress: 0, detail: L10n.t("正在并发测速，自动匹配最快线路…", "Probing fastest download mirror…"))
            let ordered = await self.rankMirrorsBySpeed()
            if Task.isCancelled { return }

            var lastError: String = L10n.t("下载失败，请检查网络或改用本地导入语音包。", "Download failed. Check network or import local zip.")
            for source in ordered {
                if Task.isCancelled { return }
                self.status = .downloading(progress: 0, detail: L10n.t("连接 \(source.label)…", "Connecting \(source.label)…"))
                do {
                    let tempZip = try await self.downloadFile(from: source.url, sourceLabel: source.label)
                    if Task.isCancelled {
                        try? FileManager.default.removeItem(at: tempZip)
                        return
                    }
                    try await self.installFromZip(tempZip)
                    try? FileManager.default.removeItem(at: tempZip)
                    return
                } catch {
                    if Task.isCancelled { return }
                    lastError = "\(source.label)：\(error.localizedDescription)"
                }
            }
            self.status = .failed(lastError)
        }
    }

    /// 并发向所有候选线路发起 64KB Range 极速探针（4 秒超时），谁先响应且测速最快就优先走谁
    private func rankMirrorsBySpeed() async -> [(label: String, url: URL)] {
        let sources = Self.mirrorSources
        return await withTaskGroup(of: (Int, Double)?.self) { group in
            for (idx, src) in sources.enumerated() {
                group.addTask {
                    let cfg = URLSessionConfiguration.ephemeral
                    cfg.timeoutIntervalForRequest = 4
                    cfg.timeoutIntervalForResource = 5
                    let session = URLSession(configuration: cfg)
                    defer { session.invalidateAndCancel() }
                    var req = URLRequest(url: src.url)
                    req.httpMethod = "GET"
                    req.setValue("bytes=0-65535", forHTTPHeaderField: "Range")
                    let t0 = Date()
                    do {
                        let (data, resp) = try await session.data(for: req)
                        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode), !data.isEmpty else {
                            return nil
                        }
                        return (idx, Date().timeIntervalSince(t0))
                    } catch {
                        return nil
                    }
                }
            }
            var winners: [(Int, Double)] = []
            for await res in group {
                if let r = res { winners.append(r) }
            }
            winners.sort { $0.1 < $1.1 }
            let winnerIndices = winners.map(\.0)
            let remaining = sources.indices.filter { !winnerIndices.contains($0) }
            return (winnerIndices + remaining).map { sources[$0] }
        }
    }

    /// 本地导入已下载好的 `echoread-kokoro-zh-v1.1-2spks.zip`（彻底离线兜底）
    public func importLocalZip(from url: URL) {
        guard !status.isBusy else { return }
        downloadTask?.cancel()
        downloadTask = Task { [weak self] in
            guard let self else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                try await self.installFromZip(url)
            } catch {
                self.status = .failed(error.localizedDescription)
            }
        }
    }

    public func deleteVoicePack() {
        downloadTask?.cancel()
        downloadTask = nil
        SherpaOnnxOfflineTTS.shared.unload()
        try? FileManager.default.removeItem(at: packRootDirectory)
        status = .notInstalled
    }

    private func installFromZip(_ zipURL: URL) async throws {
        status = .installing
        let targetDir = packRootDirectory
        try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let staging = fm.temporaryDirectory.appendingPathComponent("echoread-voice-staging-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: staging) }

            try BackupArchiver.unzipArchive(at: zipURL, to: staging)

            // 验证解压内容确实包含完整 Kokoro 语音包文件
            let required = ["model.int8.onnx", "voices.bin", "tokens.txt", "lexicon-zh.txt"]
            let foundDir: URL? = {
                if required.allSatisfy({ fm.fileExists(atPath: staging.appendingPathComponent($0).path) }) {
                    return staging
                }
                if let kids = try? fm.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                    for kid in kids {
                        if required.allSatisfy({ fm.fileExists(atPath: kid.appendingPathComponent($0).path) }) {
                            return kid
                        }
                    }
                }
                return nil
            }()
            guard let validDir = foundDir else {
                throw NSError(
                    domain: "EchoReadVoicePack",
                    code: -2,
                    userInfo: [NSLocalizedDescriptionKey: L10n.t("压缩包内缺少 Kokoro 离线模型文件，请确认选择的是正确的阅声离线语音包 (.zip)。", "Invalid voice pack archive: missing model files.")]
                )
            }

            try fm.createDirectory(at: targetDir.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: targetDir.path) {
                try fm.removeItem(at: targetDir)
            }
            try fm.moveItem(at: validDir, to: targetDir)
        }.value

        SherpaOnnxOfflineTTS.shared.unload()
        refreshStatus()
    }

    private func downloadFile(from url: URL, sourceLabel: String) async throws -> URL {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 600
        let session = URLSession(configuration: cfg)
        defer { session.finishTasksAndInvalidate() }

        let (bytes, response) = try await session.bytes(from: url)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw NSError(
                domain: "EchoReadVoicePack",
                code: http.statusCode,
                userInfo: [NSLocalizedDescriptionKey: L10n.t("\(sourceLabel)返回 HTTP \(http.statusCode)", "\(sourceLabel) HTTP \(http.statusCode)")]
            )
        }
        let expectedLength = max(response.expectedContentLength, Int64(Self.expectedArchiveSizeMB) * 1_048_576)
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("echoread-voicepack-\(UUID().uuidString).zip")
        FileManager.default.createFile(atPath: tempURL.path, contents: nil)
        let handle = try FileHandle(forWritingTo: tempURL)
        defer { try? handle.close() }

        var received: Int64 = 0
        var buffer = Data()
        buffer.reserveCapacity(256 * 1024)
        let startTime = Date()
        var lastReport = Date.distantPast

        for try await byte in bytes {
            if Task.isCancelled {
                try? FileManager.default.removeItem(at: tempURL)
                throw CancellationError()
            }
            buffer.append(byte)
            received += 1
            if buffer.count >= 128 * 1024 {
                try handle.write(contentsOf: buffer)
                buffer.removeAll(keepingCapacity: true)
                let now = Date()
                if now.timeIntervalSince(lastReport) >= 0.25 {
                    lastReport = now
                    let progress = min(max(Double(received) / Double(expectedLength), 0), 0.99)
                    let recvMB = Double(received) / 1_048_576.0
                    let totMB = Double(expectedLength) / 1_048_576.0
                    let elapsed = max(now.timeIntervalSince(startTime), 0.2)
                    let speedMBs = recvMB / elapsed
                    self.status = .downloading(
                        progress: progress,
                        detail: String(format: "%@ · %.1f / %.0f MB · %.1f MB/s", sourceLabel, recvMB, totMB, speedMBs)
                    )
                }
            }
        }
        if !buffer.isEmpty {
            try handle.write(contentsOf: buffer)
        }
        self.status = .downloading(progress: 1.0, detail: L10n.t("下载完成，正在解压校验…", "Download complete, extracting…"))
        return tempURL
    }

    private static func directorySize(at url: URL) -> Int64 {
        let fm = FileManager.default
        guard let en = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in en {
            if let sz = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += Int64(sz)
            }
        }
        return total
    }
}
