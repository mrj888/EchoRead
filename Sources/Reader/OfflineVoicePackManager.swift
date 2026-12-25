import EchoReadCore
import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// 阅声离线自然语音包管理器（Kokoro v1.1 精简双音色：zf_001 温润女声 + zm_009 沉稳男声）
/// - 100% 离线推理（Apache-2.0），装好后飞行模式永久可用
/// - 四线路并发竞速自动选最快源（魔搭国内高速 20+ MB/s / GitHub 直连 / 国内镜像兜底）
/// - 原生 `URLSessionDownloadTask` 零拷贝满速落盘 + 切后台保活 + 断点续传（`resumeData`）+ 本地 `.zip` 导入兜底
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
    private var activeDownloader: NativeFileDownloader?
    private var savedResumeData: Data?
    private var savedResumeSource: (label: String, url: URL)?
    #if canImport(UIKit)
    private var bgTaskID: UIBackgroundTaskIdentifier = .invalid
    #endif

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

    private func beginBackgroundGuard() {
        #if canImport(UIKit)
        endBackgroundGuard()
        bgTaskID = UIApplication.shared.beginBackgroundTask(withName: "EchoReadVoicePackDownload") { [weak self] in
            Task { @MainActor [weak self] in
                self?.endBackgroundGuard()
            }
        }
        #endif
    }

    private func endBackgroundGuard() {
        #if canImport(UIKit)
        if bgTaskID != .invalid {
            UIApplication.shared.endBackgroundTask(bgTaskID)
            bgTaskID = .invalid
        }
        #endif
    }

    public func cancelDownload() {
        activeDownloader?.cancel(saveResumeData: true) { [weak self] data in
            Task { @MainActor [weak self] in
                if let data { self?.savedResumeData = data }
            }
        }
        activeDownloader = nil
        downloadTask?.cancel()
        downloadTask = nil
        endBackgroundGuard()
        status = .notInstalled
        refreshStatus()
    }

    public func startDownload() {
        guard !status.isBusy else { return }
        downloadTask?.cancel()
        beginBackgroundGuard()
        downloadTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.activeDownloader = nil
                self.endBackgroundGuard()
            }

            // 如果之前切后台或中断时保留了断点续传数据，优先无缝续传！
            if let resumeData = self.savedResumeData, let src = self.savedResumeSource {
                self.savedResumeData = nil
                self.status = .downloading(progress: 0, detail: L10n.t("断点续传 \(src.label)…", "Resuming \(src.label)…"))
                do {
                    let tempZip = try await self.downloadFile(from: src.url, sourceLabel: src.label, resumeData: resumeData)
                    if Task.isCancelled {
                        try? FileManager.default.removeItem(at: tempZip)
                        return
                    }
                    self.savedResumeSource = nil
                    try await self.installFromZip(tempZip)
                    try? FileManager.default.removeItem(at: tempZip)
                    return
                } catch {
                    if Task.isCancelled { return }
                    // 续传失败则自动降级到正常并发竞速下载
                }
            }

            self.status = .downloading(progress: 0, detail: L10n.t("正在并发测速，自动匹配最快线路…", "Probing fastest download mirror…"))
            let ordered = await self.rankMirrorsBySpeed()
            if Task.isCancelled { return }

            var lastError: String = L10n.t("下载失败，请检查网络或改用本地导入语音包。", "Download failed. Check network or import local zip.")
            for source in ordered {
                if Task.isCancelled { return }
                self.savedResumeSource = source
                self.status = .downloading(progress: 0, detail: L10n.t("连接 \(source.label)…", "Connecting \(source.label)…"))
                do {
                    let tempZip = try await self.downloadFile(from: source.url, sourceLabel: source.label, resumeData: nil)
                    if Task.isCancelled {
                        try? FileManager.default.removeItem(at: tempZip)
                        return
                    }
                    self.savedResumeSource = nil
                    try await self.installFromZip(tempZip)
                    try? FileManager.default.removeItem(at: tempZip)
                    return
                } catch {
                    if Task.isCancelled { return }
                    if let dlErr = error as? NativeFileDownloader.DownloadFailure, let rData = dlErr.resumeData {
                        self.savedResumeData = rData
                    }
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
        activeDownloader?.cancel(saveResumeData: false) { _ in }
        activeDownloader = nil
        savedResumeData = nil
        savedResumeSource = nil
        downloadTask?.cancel()
        downloadTask = nil
        endBackgroundGuard()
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

    private func downloadFile(from url: URL, sourceLabel: String, resumeData: Data?) async throws -> URL {
        let downloader = NativeFileDownloader(
            url: url,
            resumeData: resumeData,
            expectedBytes: Int64(Self.expectedArchiveSizeMB) * 1_048_576,
            onProgress: { [weak self] progress, recvMB, totMB, speedMBs in
                Task { @MainActor [weak self] in
                    self?.status = .downloading(
                        progress: progress,
                        detail: String(format: "%@ · %.1f / %.0f MB · %.1f MB/s", sourceLabel, recvMB, totMB, speedMBs)
                    )
                }
            }
        )
        self.activeDownloader = downloader
        return try await downloader.start()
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

/// 原生零拷贝 `URLSessionDownloadTask` 下载器：内核直写磁盘（满速 20+ MB/s，零 CPU 占用），支持中断保存 `resumeData` 断点续传
private final class NativeFileDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    struct DownloadFailure: LocalizedError {
        let message: String
        let resumeData: Data?
        var errorDescription: String? { message }
    }

    private let url: URL
    private let resumeData: Data?
    private let expectedBytes: Int64
    private let onProgress: (Double, Double, Double, Double) -> Void

    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var continuation: CheckedContinuation<URL, Error>?
    private var startTime = Date()
    private var lastEmit = Date.distantPast
    private let lock = NSLock()
    private var finished = false

    init(
        url: URL,
        resumeData: Data?,
        expectedBytes: Int64,
        onProgress: @escaping (Double, Double, Double, Double) -> Void
    ) {
        self.url = url
        self.resumeData = resumeData
        self.expectedBytes = expectedBytes
        self.onProgress = onProgress
    }

    func start() async throws -> URL {
        try await withCheckedThrowingContinuation { cont in
            lock.lock()
            self.continuation = cont
            self.startTime = Date()
            lock.unlock()

            let cfg = URLSessionConfiguration.default
            cfg.timeoutIntervalForRequest = 20
            cfg.timeoutIntervalForResource = 600
            cfg.waitsForConnectivity = true
            let s = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
            self.session = s
            let t = resumeData.map { s.downloadTask(withResumeData: $0) } ?? s.downloadTask(with: url)
            self.task = t
            t.resume()
        }
    }

    func cancel(saveResumeData: Bool, completion: @escaping (Data?) -> Void) {
        guard let t = task else { completion(nil); return }
        if saveResumeData {
            t.cancel(byProducingResumeData: completion)
        } else {
            t.cancel()
            completion(nil)
        }
        session?.invalidateAndCancel()
    }

    private func complete(with result: Result<URL, Error>) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        let cont = continuation
        continuation = nil
        lock.unlock()

        session?.finishTasksAndInvalidate()
        switch result {
        case .success(let fileURL): cont?.resume(returning: fileURL)
        case .failure(let err): cont?.resume(throwing: err)
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let now = Date()
        guard now.timeIntervalSince(lastEmit) >= 0.25 else { return }
        lastEmit = now
        let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : expectedBytes
        let progress = min(max(Double(totalBytesWritten) / Double(max(total, 1)), 0), 0.99)
        let recvMB = Double(totalBytesWritten) / 1_048_576.0
        let totMB = Double(total) / 1_048_576.0
        let elapsed = max(now.timeIntervalSince(startTime), 0.2)
        let speedMBs = recvMB / elapsed
        onProgress(progress, recvMB, totMB, speedMBs)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            complete(with: .failure(DownloadFailure(message: "HTTP \(http.statusCode)", resumeData: nil)))
            return
        }
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent("echoread-voicepack-\(UUID().uuidString).zip")
        do {
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.moveItem(at: location, to: dest)
            complete(with: .success(dest))
        } catch {
            complete(with: .failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        let nsErr = error as NSError
        let rData = nsErr.userInfo[NSURLSessionDownloadTaskResumeData] as? Data
        complete(with: .failure(DownloadFailure(message: error.localizedDescription, resumeData: rData)))
    }
}
