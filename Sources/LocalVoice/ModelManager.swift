import Foundation

enum ModelMirror: String, CaseIterable, Identifiable {
    case hfMirror = "https://hf-mirror.com"
    case huggingFace = "https://huggingface.co"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .hfMirror: return "HF-Mirror（国内推荐）"
        case .huggingFace: return "HuggingFace 官方"
        }
    }
}

struct ModelFileSpec {
    let relativePath: String
    let expectedBytes: Int64
    let minValidBytes: Int64
}

enum ASRModelOption: String, CaseIterable, Identifiable, Codable {
    case qwen3Asr = "qwen3-asr-0.6b"
    case funasrNano = "funasr-nano"
    case senseVoice = "sense-voice-small"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .qwen3Asr: return "Qwen3-ASR 0.6B"
        case .funasrNano: return "FunASR-Nano"
        case .senseVoice: return "SenseVoice-Small"
        }
    }

    var badge: String {
        switch self {
        case .qwen3Asr: return "推荐 · 2026最强"
        case .funasrNano: return "LLM-ASR · 强术语"
        case .senseVoice: return "轻量极速"
        }
    }

    var summary: String {
        switch self {
        case .qwen3Asr:
            return "约 941 MB · 阿里通义 Qwen3 架构，中英混说、标点与英文术语识别最强，支持原生热词提示"
        case .funasrNano:
            return "约 963 MB · SenseVoice 编码 + Qwen3 解码，方言/口音与专业术语热词能力极强"
        case .senseVoice:
            return "约 229 MB · 轻量 CTC 架构，速度极快、占内存最小，适合低负载兜底"
        }
    }

    var supportsNativeHotwords: Bool {
        switch self {
        case .qwen3Asr, .funasrNano: return true
        case .senseVoice: return false
        }
    }

    var directoryName: String {
        switch self {
        case .qwen3Asr: return "Qwen3ASR06B"
        case .funasrNano: return "FunASRNano"
        case .senseVoice: return "SenseVoiceSmall" // keep v0.1 compatibility
        }
    }

    var repoId: String {
        switch self {
        case .qwen3Asr: return "csukuangfj2/sherpa-onnx-qwen3-asr-0.6B-int8-2026-03-25"
        case .funasrNano: return "csukuangfj/sherpa-onnx-funasr-nano-int8-2025-12-30"
        case .senseVoice: return "csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17"
        }
    }

    var files: [ModelFileSpec] {
        switch self {
        case .qwen3Asr:
            return [
                ModelFileSpec(relativePath: "tokenizer/tokenizer_config.json", expectedBytes: 8_000, minValidBytes: 100),
                ModelFileSpec(relativePath: "tokenizer/merges.txt", expectedBytes: 1_670_000, minValidBytes: 500_000),
                ModelFileSpec(relativePath: "tokenizer/vocab.json", expectedBytes: 2_780_000, minValidBytes: 1_000_000),
                ModelFileSpec(relativePath: "conv_frontend.onnx", expectedBytes: 44_150_000, minValidBytes: 20_000_000),
                ModelFileSpec(relativePath: "encoder.int8.onnx", expectedBytes: 182_500_000, minValidBytes: 100_000_000),
                ModelFileSpec(relativePath: "decoder.int8.onnx", expectedBytes: 755_900_000, minValidBytes: 400_000_000),
            ]
        case .funasrNano:
            return [
                ModelFileSpec(relativePath: "Qwen3-0.6B/merges.txt", expectedBytes: 1_670_000, minValidBytes: 500_000),
                ModelFileSpec(relativePath: "Qwen3-0.6B/vocab.json", expectedBytes: 2_780_000, minValidBytes: 1_000_000),
                ModelFileSpec(relativePath: "Qwen3-0.6B/tokenizer.json", expectedBytes: 11_420_000, minValidBytes: 5_000_000),
                ModelFileSpec(relativePath: "embedding.int8.onnx", expectedBytes: 155_600_000, minValidBytes: 80_000_000),
                ModelFileSpec(relativePath: "encoder_adaptor.int8.onnx", expectedBytes: 237_800_000, minValidBytes: 120_000_000),
                ModelFileSpec(relativePath: "llm.int8.onnx", expectedBytes: 600_350_000, minValidBytes: 300_000_000),
            ]
        case .senseVoice:
            return [
                ModelFileSpec(relativePath: "tokens.txt", expectedBytes: 316_000, minValidBytes: 100_000),
                ModelFileSpec(relativePath: "model.int8.onnx", expectedBytes: 239_000_000, minValidBytes: 100_000_000),
            ]
        }
    }

    var totalExpectedBytes: Int64 {
        files.reduce(0) { $0 + $1.expectedBytes }
    }

    var approxSizeLabel: String {
        let mb = Double(totalExpectedBytes) / 1024.0 / 1024.0
        return String(format: "~%.0f MB", mb)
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

    @Published var selectedModel: ASRModelOption = .qwen3Asr {
        didSet {
            UserDefaults.standard.set(selectedModel.rawValue, forKey: selectedModelKey)
            if oldValue != selectedModel {
                cancelDownload()
                refreshState()
            }
        }
    }
    @Published var state: State = .notDownloaded
    @Published var selectedMirror: ModelMirror = .hfMirror

    private let selectedModelKey = "lv_selected_model_v2"
    private var downloadTask: URLSessionDownloadTask?
    private var session: URLSession?
    private var downloadContinuation: CheckedContinuation<URL, Error>?

    // Overall multi-file download tracking
    private var batchCompletedBytes: Int64 = 0
    private var batchTotalBytes: Int64 = 1
    private var currentFileLabel: String = ""
    private var currentFileExpectedBytes: Int64 = 1
    private var currentFileIndex: Int = 1
    private var currentFileTotalCount: Int = 1

    override init() {
        super.init()
        if let raw = UserDefaults.standard.string(forKey: selectedModelKey),
           let opt = ASRModelOption(rawValue: raw) {
            selectedModel = opt
        } else {
            selectedModel = .qwen3Asr
        }
        refreshState()
    }

    func directory(for model: ASRModelOption) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent(model.directoryName, isDirectory: true)
    }

    func fileURL(for model: ASRModelOption, relativePath: String) -> URL {
        directory(for: model).appendingPathComponent(relativePath)
    }

    func isFileValid(for model: ASRModelOption, spec: ModelFileSpec) -> Bool {
        let path = fileURL(for: model, relativePath: spec.relativePath).path
        guard FileManager.default.fileExists(atPath: path) else { return false }
        let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int64) ?? 0
        return size >= spec.minValidBytes
    }

    func isInstalled(_ model: ASRModelOption) -> Bool {
        model.files.allSatisfy { isFileValid(for: model, spec: $0) }
    }

    var isModelInstalled: Bool {
        isInstalled(selectedModel)
    }

    func installedSizeText(for model: ASRModelOption) -> String {
        guard isInstalled(model) else { return "未下载" }
        let fm = FileManager.default
        var total: Int64 = 0
        for spec in model.files {
            let path = fileURL(for: model, relativePath: spec.relativePath).path
            let size = (try? fm.attributesOfItem(atPath: path)[.size] as? Int64) ?? 0
            total += size
        }
        let mb = Double(total) / 1024.0 / 1024.0
        return String(format: "%.0f MB", mb)
    }

    var installedSizeText: String {
        installedSizeText(for: selectedModel)
    }

    func refreshState() {
        if isInstalled(selectedModel) {
            state = .ready
        } else {
            state = .notDownloaded
        }
    }

    func deleteModel(_ model: ASRModelOption? = nil) {
        let target = model ?? selectedModel
        if target == selectedModel {
            cancelDownload()
        }
        try? FileManager.default.removeItem(at: directory(for: target))
        AppLogger.shared.info("Deleted local model: \(target.displayName)")
        refreshState()
    }

    func cancelDownload() {
        downloadTask?.cancel()
        downloadTask = nil
        session?.invalidateAndCancel()
        session = nil
        if let cont = downloadContinuation {
            downloadContinuation = nil
            cont.resume(throwing: CancellationError())
        }
        refreshState()
    }

    func downloadSelectedModel() async {
        if case .downloading = state { return }
        let model = selectedModel
        let mirror = selectedMirror
        let fm = FileManager.default

        do {
            try fm.createDirectory(at: directory(for: model), withIntermediateDirectories: true)
            AppLogger.shared.info("Start downloading \(model.displayName) from \(mirror.label)")

            batchTotalBytes = max(1, model.totalExpectedBytes)
            batchCompletedBytes = 0
            currentFileTotalCount = model.files.count

            // Count already-downloaded valid files so interrupted downloads resume cleanly
            for spec in model.files where isFileValid(for: model, spec: spec) {
                batchCompletedBytes += spec.expectedBytes
            }

            for (idx, spec) in model.files.enumerated() {
                try Task.checkCancellation()
                if isFileValid(for: model, spec: spec) {
                    AppLogger.shared.info("Skipping cached file: \(spec.relativePath)")
                    continue
                }

                let destURL = fileURL(for: model, relativePath: spec.relativePath)
                try fm.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)

                currentFileIndex = idx + 1
                currentFileLabel = (spec.relativePath as NSString).lastPathComponent
                currentFileExpectedBytes = max(1, spec.expectedBytes)

                let progress = min(0.99, Double(batchCompletedBytes) / Double(batchTotalBytes))
                state = .downloading(
                    progress: max(0.01, progress),
                    detail: "(\(currentFileIndex)/\(currentFileTotalCount)) 准备下载 \(currentFileLabel)…"
                )

                let urlStr = "\(mirror.rawValue)/\(model.repoId)/resolve/main/\(spec.relativePath)"
                guard let url = URL(string: urlStr) else {
                    throw NSError(domain: "ModelManager", code: -10, userInfo: [NSLocalizedDescriptionKey: "无效的下载地址：\(urlStr)"])
                }

                let tempFile = try await downloadFileWithProgress(from: url)
                if fm.fileExists(atPath: destURL.path) {
                    try fm.removeItem(at: destURL)
                }
                try fm.moveItem(at: tempFile, to: destURL)

                guard isFileValid(for: model, spec: spec) else {
                    try? fm.removeItem(at: destURL)
                    throw NSError(domain: "ModelManager", code: -2, userInfo: [NSLocalizedDescriptionKey: "文件 \(currentFileLabel) 校验不完整，请重试"])
                }

                batchCompletedBytes += spec.expectedBytes
                AppLogger.shared.info("Downloaded \(spec.relativePath)")
            }

            guard isInstalled(model) else {
                throw NSError(domain: "ModelManager", code: -3, userInfo: [NSLocalizedDescriptionKey: "模型文件完整性校验失败"])
            }

            AppLogger.shared.info("\(model.displayName) download complete (\(installedSizeText(for: model)))")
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
        config.timeoutIntervalForResource = 3600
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
        Task { @MainActor in
            let fileExpected = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : self.currentFileExpectedBytes
            let clampedWritten = min(totalBytesWritten, fileExpected)
            let totalDone = Double(self.batchCompletedBytes + clampedWritten)
            let totalAll = Double(max(1, self.batchTotalBytes))
            let fraction = min(0.99, max(0.01, totalDone / totalAll))
            let doneMB = totalDone / 1024.0 / 1024.0
            let allMB = totalAll / 1024.0 / 1024.0
            let detail = "(\(self.currentFileIndex)/\(self.currentFileTotalCount)) \(self.currentFileLabel) · \(Int(doneMB)) / \(Int(allMB)) MB"
            self.state = .downloading(progress: fraction, detail: detail)
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        if let httpResp = downloadTask.response as? HTTPURLResponse,
           !(200..<300).contains(httpResp.statusCode) {
            let code = httpResp.statusCode
            Task { @MainActor in
                let cont = self.downloadContinuation
                self.downloadContinuation = nil
                self.downloadTask = nil
                session.finishTasksAndInvalidate()
                cont?.resume(throwing: NSError(
                    domain: "ModelManager",
                    code: code,
                    userInfo: [NSLocalizedDescriptionKey: "服务器返回 HTTP \(code)，可切换下载源重试"]
                ))
            }
            return
        }

        // Must copy out of temp location synchronously before returning
        let stableTemp = FileManager.default.temporaryDirectory
            .appendingPathComponent("lv-dl-\(UUID().uuidString).tmp")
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
