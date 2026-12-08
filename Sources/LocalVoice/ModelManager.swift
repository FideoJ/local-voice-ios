import Foundation

enum ModelMirror: String, CaseIterable, Identifiable {
    case hfMirror = "https://hf-mirror.com/csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17/resolve/main"
    case huggingFace = "https://huggingface.co/csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17/resolve/main"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .hfMirror: return "HF-Mirror（国内推荐）"
        case .huggingFace: return "HuggingFace 官方"
        }
    }
}

@MainActor
final class ModelManager: NSObject, ObservableObject {
    enum State: Equatable {
        case notDownloaded
        case downloading(progress: Double, detail: String)
        case ready
        case failed(String)
    }

    @Published var state: State = .notDownloaded
    @Published var selectedMirror: ModelMirror = .hfMirror

    private var downloadTask: URLSessionDownloadTask?
    private var session: URLSession?
    private var downloadContinuation: CheckedContinuation<URL, Error>?

    var modelDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("SenseVoiceSmall", isDirectory: true)
    }

    var modelFileURL: URL {
        modelDirectory.appendingPathComponent("model.int8.onnx")
    }

    var tokensFileURL: URL {
        modelDirectory.appendingPathComponent("tokens.txt")
    }

    var isModelInstalled: Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: modelFileURL.path),
              fm.fileExists(atPath: tokensFileURL.path) else {
            return false
        }
        let size = (try? fm.attributesOfItem(atPath: modelFileURL.path)[.size] as? Int64) ?? 0
        // model.int8.onnx is ~228 MB; reject truncated files < 100 MB
        return size > 100_000_000
    }

    var installedSizeText: String {
        guard isModelInstalled,
              let attrs = try? FileManager.default.attributesOfItem(atPath: modelFileURL.path),
              let size = attrs[.size] as? Int64 else {
            return "未下载"
        }
        let mb = Double(size) / 1024.0 / 1024.0
        return String(format: "%.1f MB", mb)
    }

    override init() {
        super.init()
        refreshState()
    }

    func refreshState() {
        if isModelInstalled {
            state = .ready
        } else {
            state = .notDownloaded
        }
    }

    func deleteModel() {
        cancelDownload()
        try? FileManager.default.removeItem(at: modelDirectory)
        AppLogger.shared.info("Deleted local SenseVoice model directory")
        state = .notDownloaded
    }

    func cancelDownload() {
        downloadTask?.cancel()
        downloadTask = nil
        if let cont = downloadContinuation {
            downloadContinuation = nil
            cont.resume(throwing: CancellationError())
        }
        refreshState()
    }

    func downloadModel() async {
        if case .downloading = state { return }
        do {
            try FileManager.default.createDirectory(at: modelDirectory, withIntermediateDirectories: true)
            let base = selectedMirror.rawValue
            AppLogger.shared.info("Start downloading SenseVoice-Small from \(selectedMirror.label)")

            state = .downloading(progress: 0.01, detail: "正在下载 tokens.txt ...")
            let tokensURL = URL(string: "\(base)/tokens.txt")!
            let (tokensData, tokensResp) = try await URLSession.shared.data(from: tokensURL)
            guard let httpResp = tokensResp as? HTTPURLResponse, (200..<300).contains(httpResp.statusCode) else {
                throw NSError(domain: "ModelManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "tokens.txt 下载失败"])
            }
            try tokensData.write(to: tokensFileURL, options: .atomic)
            AppLogger.shared.info("Downloaded tokens.txt (\(tokensData.count) bytes)")

            state = .downloading(progress: 0.02, detail: "正在下载 model.int8.onnx (~228 MB)...")
            let modelURL = URL(string: "\(base)/model.int8.onnx")!
            let tempFile = try await downloadFileWithProgress(from: modelURL)
            if FileManager.default.fileExists(atPath: modelFileURL.path) {
                try FileManager.default.removeItem(at: modelFileURL)
            }
            try FileManager.default.moveItem(at: tempFile, to: modelFileURL)

            guard isModelInstalled else {
                throw NSError(domain: "ModelManager", code: -2, userInfo: [NSLocalizedDescriptionKey: "模型文件大小校验失败，可能下载不完整"])
            }

            AppLogger.shared.info("Model download complete: \(installedSizeText)")
            state = .ready
        } catch is CancellationError {
            AppLogger.shared.warn("Model download cancelled")
            refreshState()
        } catch {
            AppLogger.shared.error("Model download failed: \(error.localizedDescription)")
            state = .failed(error.localizedDescription)
        }
    }

    private func downloadFileWithProgress(from url: URL) async throws -> URL {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 1800
        let urlSession = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        self.session = urlSession

        return try await withCheckedThrowingContinuation { continuation in
            self.downloadContinuation = continuation
            let task = urlSession.downloadTask(with: url)
            self.downloadTask = task
            task.resume()
        }
    }
}

extension ModelManager: URLSessionDownloadDelegate {
    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let writtenMB = Double(totalBytesWritten) / 1024.0 / 1024.0
        let expectedMB = totalBytesExpectedToWrite > 0
            ? Double(totalBytesExpectedToWrite) / 1024.0 / 1024.0
            : 228.0
        let fraction = min(0.99, max(0.02, writtenMB / expectedMB))
        let detail = String(format: "下载模型中：%.1f / %.1f MB", writtenMB, expectedMB)
        Task { @MainActor in
            self.state = .downloading(progress: fraction, detail: detail)
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        // Must copy out of temp location synchronously before returning
        let stableTemp = FileManager.default.temporaryDirectory
            .appendingPathComponent("sensevoice-\(UUID().uuidString).onnx")
        do {
            try FileManager.default.copyItem(at: location, to: stableTemp)
            Task { @MainActor in
                let cont = self.downloadContinuation
                self.downloadContinuation = nil
                self.downloadTask = nil
                session.finishTasksAndInvalidate()
                cont?.resume(returning: stableTemp)
            }
        } catch {
            Task { @MainActor in
                let cont = self.downloadContinuation
                self.downloadContinuation = nil
                self.downloadTask = nil
                session.finishTasksAndInvalidate()
                cont?.resume(throwing: error)
            }
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        guard let error else { return }
        Task { @MainActor in
            let cont = self.downloadContinuation
            self.downloadContinuation = nil
            self.downloadTask = nil
            session.finishTasksAndInvalidate()
            cont?.resume(throwing: error)
        }
    }
}
