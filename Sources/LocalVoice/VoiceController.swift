import AVFoundation
import Foundation
import UIKit

#if canImport(SherpaOnnx)
import SherpaOnnx
#elseif canImport(SherpaOnnxShared)
import SherpaOnnxShared
#endif

struct TranscriptEntry: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var timestamp: Date = Date()
    var text: String
    var rawText: String
    var durationSec: Double
    var inferenceMs: Int
    var modelName: String? = nil
}

final class AudioSampleBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []

    func append(_ newSamples: [Float]) {
        lock.lock()
        samples.append(contentsOf: newSamples)
        lock.unlock()
    }

    func reset() {
        lock.lock()
        samples.removeAll(keepingCapacity: true)
        lock.unlock()
    }

    func drain() -> [Float] {
        lock.lock()
        let copy = samples
        samples.removeAll(keepingCapacity: true)
        lock.unlock()
        return copy
    }
}

struct RecognizerLoadSpec: Equatable, Sendable {
    let model: ASRModelOption
    let directoryPath: String
    let numThreads: Int
}

final class OfflineRecognizerRunner: @unchecked Sendable {
    private let queue = DispatchQueue(label: "io.github.fideoj.localvoice.asr", qos: .userInitiated)
    private var recognizer: SherpaOnnxOfflineRecognizer?
    private var loadedSpec: RecognizerLoadSpec?

    func load(spec: RecognizerLoadSpec) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            queue.async {
                if self.recognizer != nil && self.loadedSpec == spec {
                    cont.resume()
                    return
                }
                // Release previous model first to keep peak RAM safe on iOS
                self.recognizer = nil
                self.loadedSpec = nil

                let t0 = CFAbsoluteTimeGetCurrent()
                let dir = URL(fileURLWithPath: spec.directoryPath, isDirectory: true)
                let featConfig = sherpaOnnxFeatureConfig(sampleRate: 16000, featureDim: 80)

                switch spec.model {
                case .qwen3Asr:
                    let qwen3 = sherpaOnnxOfflineQwen3ASRModelConfig(
                        convFrontend: dir.appendingPathComponent("conv_frontend.onnx").path,
                        encoder: dir.appendingPathComponent("encoder.int8.onnx").path,
                        decoder: dir.appendingPathComponent("decoder.int8.onnx").path,
                        tokenizer: dir.appendingPathComponent("tokenizer").path,
                        maxTotalLen: 512,
                        maxNewTokens: 256,
                        temperature: 1e-6,
                        topP: 0.8,
                        seed: 42,
                        hotwords: ""
                    )
                    let modelConfig = sherpaOnnxOfflineModelConfig(
                        tokens: "",
                        numThreads: spec.numThreads,
                        provider: "cpu",
                        debug: 0,
                        qwen3Asr: qwen3
                    )
                    var config = sherpaOnnxOfflineRecognizerConfig(
                        featConfig: featConfig,
                        modelConfig: modelConfig,
                        decodingMethod: "greedy_search"
                    )
                    self.recognizer = SherpaOnnxOfflineRecognizer(config: &config)

                case .funasrNano:
                    let funasr = sherpaOnnxOfflineFunASRNanoModelConfig(
                        encoderAdaptor: dir.appendingPathComponent("encoder_adaptor.int8.onnx").path,
                        llm: dir.appendingPathComponent("llm.int8.onnx").path,
                        embedding: dir.appendingPathComponent("embedding.int8.onnx").path,
                        tokenizer: dir.appendingPathComponent("Qwen3-0.6B").path,
                        maxNewTokens: 256,
                        temperature: 1e-6,
                        topP: 0.8,
                        seed: 42,
                        language: "",
                        itn: true,
                        hotwords: ""
                    )
                    let modelConfig = sherpaOnnxOfflineModelConfig(
                        tokens: "",
                        numThreads: spec.numThreads,
                        provider: "cpu",
                        debug: 0,
                        funasrNano: funasr
                    )
                    var config = sherpaOnnxOfflineRecognizerConfig(
                        featConfig: featConfig,
                        modelConfig: modelConfig,
                        decodingMethod: "greedy_search"
                    )
                    self.recognizer = SherpaOnnxOfflineRecognizer(config: &config)

                case .senseVoice:
                    let sv = sherpaOnnxOfflineSenseVoiceModelConfig(
                        model: dir.appendingPathComponent("model.int8.onnx").path,
                        language: "auto",
                        useInverseTextNormalization: true
                    )
                    let modelConfig = sherpaOnnxOfflineModelConfig(
                        tokens: dir.appendingPathComponent("tokens.txt").path,
                        numThreads: spec.numThreads,
                        provider: "cpu",
                        debug: 0,
                        senseVoice: sv
                    )
                    var config = sherpaOnnxOfflineRecognizerConfig(
                        featConfig: featConfig,
                        modelConfig: modelConfig,
                        decodingMethod: "greedy_search"
                    )
                    self.recognizer = SherpaOnnxOfflineRecognizer(config: &config)
                }
                self.loadedSpec = spec
                let elapsed = Int((CFAbsoluteTimeGetCurrent() - t0) * 1000.0)
                AppLogger.log("INFO", "Loaded \(spec.model.displayName) (threads=\(spec.numThreads)) in \(elapsed) ms")
                cont.resume()
            }
        }
    }

    func unload() {
        queue.async {
            if let spec = self.loadedSpec {
                AppLogger.log("INFO", "Unloaded model from RAM: \(spec.model.displayName)")
            }
            self.recognizer = nil
            self.loadedSpec = nil
        }
    }

    func decode(
        chunks: [[Float]],
        sampleRate: Int = 16000,
        hotwordsCSV: String
    ) async throws -> (text: String, inferenceMs: Int) {
        try await withCheckedThrowingContinuation { cont in
            queue.async {
                guard let recognizer = self.recognizer, let spec = self.loadedSpec else {
                    cont.resume(throwing: NSError(
                        domain: "OfflineRecognizerRunner",
                        code: -1,
                        userInfo: [NSLocalizedDescriptionKey: "语音模型尚未加载"]
                    ))
                    return
                }
                let t0 = CFAbsoluteTimeGetCurrent()
                var parts: [String] = []
                for chunk in chunks where !chunk.isEmpty {
                    let stream = recognizer.createStream()
                    if spec.model.supportsNativeHotwords && !hotwordsCSV.isEmpty {
                        stream.setOption(key: "hotwords", value: hotwordsCSV)
                    }
                    stream.acceptWaveform(samples: chunk, sampleRate: sampleRate)
                    recognizer.decode(stream: stream)
                    let result = recognizer.getResult(stream: stream)
                    let trimmed = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        parts.append(trimmed)
                    }
                }
                let ms = Int((CFAbsoluteTimeGetCurrent() - t0) * 1000.0)
                cont.resume(returning: (parts.joined(separator: ""), ms))
            }
        }
    }
}

@MainActor
final class VoiceController: ObservableObject {
    static let shared = VoiceController()

    enum Status: Equatable {
        case idle
        case loadingModel
        case recording
        case transcribing
        case error(String)
    }

    @Published var status: Status = .idle
    @Published var audioLevel: Float = 0.0
    @Published var recordingSeconds: Double = 0.0
    @Published var latestText: String = ""
    @Published var history: [TranscriptEntry] = []
    @Published var toastMessage: String?

    @Published var autoCopyToClipboard: Bool = true {
        didSet { UserDefaults.standard.set(autoCopyToClipboard, forKey: "lv_auto_copy") }
    }
    @Published var autoStopOnSilence: Bool = false {
        didSet { UserDefaults.standard.set(autoStopOnSilence, forKey: "lv_auto_vad") }
    }
    @Published var silenceTimeoutSec: Double = 1.6 {
        didSet { UserDefaults.standard.set(silenceTimeoutSec, forKey: "lv_silence_timeout") }
    }
    @Published var preferBuiltInMic: Bool = false {
        didSet { UserDefaults.standard.set(preferBuiltInMic, forKey: "lv_prefer_builtin_mic") }
    }

    let modelManager = ModelManager()
    let hotwordStore = HotwordStore()

    private let runner = OfflineRecognizerRunner()
    private let sampleBuffer = AudioSampleBuffer()
    private var audioEngine: AVAudioEngine?
    private var recordingStartDate: Date?
    private var meterTimer: Timer?
    private var lastSpeechDate: Date?
    private var hasHeardSpeech = false
    private let historyKey = "local_voice_history_v1"

    private init() {
        if UserDefaults.standard.object(forKey: "lv_auto_copy") != nil {
            autoCopyToClipboard = UserDefaults.standard.bool(forKey: "lv_auto_copy")
        }
        if UserDefaults.standard.object(forKey: "lv_auto_vad") != nil {
            autoStopOnSilence = UserDefaults.standard.bool(forKey: "lv_auto_vad")
        }
        if UserDefaults.standard.object(forKey: "lv_prefer_builtin_mic") != nil {
            preferBuiltInMic = UserDefaults.standard.bool(forKey: "lv_prefer_builtin_mic")
        }
        let savedTimeout = UserDefaults.standard.double(forKey: "lv_silence_timeout")
        if savedTimeout >= 0.8 && savedTimeout <= 5.0 {
            silenceTimeoutSec = savedTimeout
        }
        loadHistory()
    }

    private func currentLoadSpec() -> RecognizerLoadSpec {
        let model = modelManager.selectedModel
        let threads = model == .senseVoice ? 2 : 4
        return RecognizerLoadSpec(
            model: model,
            directoryPath: modelManager.directory(for: model).path,
            numThreads: threads
        )
    }

    func selectModel(_ model: ASRModelOption) async {
        guard modelManager.selectedModel != model else { return }
        if case .recording = status { return }
        if case .transcribing = status { return }
        runner.unload()
        modelManager.selectedModel = model
        status = .idle
        if modelManager.isInstalled(model) {
            await warmUpIfReady()
        }
    }

    func warmUpIfReady() async {
        guard modelManager.isModelInstalled else { return }
        if case .idle = status {
            status = .loadingModel
            do {
                try await runner.load(spec: currentLoadSpec())
                status = .idle
            } catch {
                AppLogger.shared.error("Model load failed: \(error.localizedDescription)")
                status = .error(error.localizedDescription)
            }
        }
    }

    func toggleRecording() async {
        if case .recording = status {
            await stopAndTranscribe()
        } else {
            await startRecording()
        }
    }

    func startRecording() async {
        if case .recording = status { return }
        if case .transcribing = status { return }

        guard modelManager.isModelInstalled else {
            status = .error("请先下载 \(modelManager.selectedModel.displayName)（\(modelManager.selectedModel.approxSizeLabel)）")
            return
        }

        let granted = await requestMicPermission()
        guard granted else {
            status = .error("未获得麦克风权限，请在系统设置中开启")
            AppLogger.shared.error("Microphone permission denied")
            return
        }

        status = .loadingModel
        do {
            try await runner.load(spec: currentLoadSpec())
        } catch {
            status = .error("模型加载失败：\(error.localizedDescription)")
            return
        }

        do {
            let session = AVAudioSession.sharedInstance()
            let options: AVAudioSession.CategoryOptions = preferBuiltInMic
                ? [.defaultToSpeaker]
                : [.defaultToSpeaker, .allowBluetooth]
            // Use .default mode (NOT .measurement) so iOS AGC and vocal mic processing stay active
            try session.setCategory(.playAndRecord, mode: .default, options: options)
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            let routeName = session.currentRoute.inputs.first?.portName ?? "unknown"
            let engine = AVAudioEngine()
            let inputNode = engine.inputNode
            let inputFormat = inputNode.outputFormat(forBus: 0)
            guard inputFormat.sampleRate > 0 else {
                throw NSError(domain: "VoiceController", code: -3, userInfo: [NSLocalizedDescriptionKey: "麦克风输入格式无效"])
            }

            guard let targetFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: 16000,
                channels: 1,
                interleaved: false
            ), let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
                throw NSError(domain: "VoiceController", code: -4, userInfo: [NSLocalizedDescriptionKey: "无法初始化 16kHz 音频重采样器"])
            }

            sampleBuffer.reset()
            hasHeardSpeech = false
            lastSpeechDate = nil

            let bufferRef = self.sampleBuffer
            inputNode.installTap(onBus: 0, bufferSize: 2048, format: inputFormat) { [weak self] pcmBuffer, _ in
                let ratio = targetFormat.sampleRate / inputFormat.sampleRate
                let outCapacity = AVAudioFrameCount(Double(pcmBuffer.frameLength) * ratio) + 64
                guard let converted = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outCapacity) else {
                    return
                }

                var error: NSError?
                var supplied = false
                converter.convert(to: converted, error: &error) { _, outStatus in
                    if supplied {
                        outStatus.pointee = .noDataNow
                        return nil
                    }
                    supplied = true
                    outStatus.pointee = .haveData
                    return pcmBuffer
                }
                guard error == nil, let ch = converted.floatChannelData?[0], converted.frameLength > 0 else {
                    return
                }
                let count = Int(converted.frameLength)
                let arr = Array(UnsafeBufferPointer(start: ch, count: count))
                bufferRef.append(arr)

                var sumSq: Float = 0
                for s in arr { sumSq += s * s }
                let rms = sqrt(sumSq / Float(max(1, count)))
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.audioLevel = min(1.0, rms * 12.0)
                    if rms > 0.015 {
                        self.hasHeardSpeech = true
                        self.lastSpeechDate = Date()
                    }
                }
            }

            engine.prepare()
            try engine.start()
            self.audioEngine = engine
            self.recordingStartDate = Date()
            self.recordingSeconds = 0
            self.status = .recording

            let impact = UIImpactFeedbackGenerator(style: .medium)
            impact.impactOccurred()
            AppLogger.shared.info("Recording started [\(modelManager.selectedModel.displayName)] mic=\(routeName) (\(Int(inputFormat.sampleRate))Hz -> 16000Hz)")

            meterTimer?.invalidate()
            meterTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, case .recording = self.status else { return }
                    if let start = self.recordingStartDate {
                        self.recordingSeconds = Date().timeIntervalSince(start)
                    }
                    if self.autoStopOnSilence,
                       self.hasHeardSpeech,
                       let lastSpeech = self.lastSpeechDate,
                       Date().timeIntervalSince(lastSpeech) >= self.silenceTimeoutSec {
                        AppLogger.shared.info("Silence detected (\(String(format: "%.1f", self.silenceTimeoutSec))s), auto-stopping")
                        await self.stopAndTranscribe()
                    }
                }
            }
        } catch {
            AppLogger.shared.error("Failed to start recording: \(error.localizedDescription)")
            status = .error("启动录音失败：\(error.localizedDescription)")
        }
    }

    func stopAndTranscribe() async {
        guard case .recording = status else { return }
        meterTimer?.invalidate()
        meterTimer = nil

        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine?.stop()
        audioEngine = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)

        let rawSamples = sampleBuffer.drain()
        audioLevel = 0
        let duration = Double(rawSamples.count) / 16000.0
        guard duration >= 0.25 else {
            AppLogger.shared.warn("Ignored short recording (\(String(format: "%.2f", duration))s)")
            status = .idle
            showToast("录音时间太短")
            return
        }

        let processed = Self.preprocessAudio(rawSamples)
        guard processed.rawPeak > 0.003 else {
            AppLogger.shared.warn(String(format: "Ignored silent recording (%.2fs, peak=%.5f)", duration, processed.rawPeak))
            status = .idle
            showToast("未检测到声音")
            return
        }

        let chunks = Self.splitIntoChunks(processed.samples, sampleRate: 16000, maxChunkSec: 22.0, minChunkSec: 14.0)
        let hotwordsCSV = hotwordStore.llmHotwordsCSV
        let activeModel = modelManager.selectedModel

        status = .transcribing
        do {
            let (rawText, ms) = try await runner.decode(
                chunks: chunks,
                sampleRate: 16000,
                hotwordsCSV: hotwordsCSV
            )
            let finalText = hotwordStore.apply(to: rawText)
            let durStr = String(format: "%.2f", duration)
            let p1 = String(format: "%.3f", Double(processed.rawPeak))
            let p2 = String(format: "%.3f", Double(processed.finalPeak))
            AppLogger.shared.info(
                "[\(activeModel.displayName)] \(durStr)s (\(chunks.count) chunk) peak=\(p1)->\(p2) in \(ms)ms | raw=\(rawText) | final=\(finalText)"
            )

            if !finalText.isEmpty {
                latestText = finalText
                let entry = TranscriptEntry(
                    text: finalText,
                    rawText: rawText,
                    durationSec: duration,
                    inferenceMs: ms,
                    modelName: activeModel.displayName
                )
                history.insert(entry, at: 0)
                if history.count > 50 {
                    history.removeLast(history.count - 50)
                }
                saveHistory()

                if autoCopyToClipboard {
                    UIPasteboard.general.string = finalText
                    showToast("已复制到剪贴板（\(ms) ms）")
                } else {
                    showToast("识别完成（\(ms) ms）")
                }

                let notify = UINotificationFeedbackGenerator()
                notify.notificationOccurred(.success)
            } else {
                showToast("未识别到有效语音")
            }
            status = .idle
        } catch {
            AppLogger.shared.error("Transcription failed: \(error.localizedDescription)")
            status = .error("识别失败：\(error.localizedDescription)")
        }
    }

    /// Remove DC offset and gently normalize soft speech so office whisper voice stays crisp.
    private static func preprocessAudio(_ input: [Float]) -> (samples: [Float], rawPeak: Float, finalPeak: Float) {
        guard !input.isEmpty else { return ([], 0, 0) }
        var sum: Double = 0
        for s in input { sum += Double(s) }
        let mean = Float(sum / Double(input.count))

        var centered = [Float](repeating: 0, count: input.count)
        var peak: Float = 0
        for i in 0..<input.count {
            let v = input[i] - mean
            centered[i] = v
            let a = abs(v)
            if a > peak { peak = a }
        }

        // Normalize only when real speech is present and peak is modest (cap gain at 6x to avoid boosting noise floor)
        if peak > 0.01 && peak < 0.75 {
            let gain = min(Float(6.0), Float(0.80) / peak)
            var newPeak: Float = 0
            for i in 0..<centered.count {
                let v = max(-0.98, min(0.98, centered[i] * gain))
                centered[i] = v
                let a = abs(v)
                if a > newPeak { newPeak = a }
            }
            return (centered, peak, newPeak)
        }
        return (centered, peak, peak)
    }

    /// Split long audio (>22s) at lowest-energy pause points to stay safely within LLM KV cache limits.
    private static func splitIntoChunks(
        _ samples: [Float],
        sampleRate: Int,
        maxChunkSec: Double,
        minChunkSec: Double
    ) -> [[Float]] {
        let maxLen = Int(maxChunkSec * Double(sampleRate))
        let minLen = Int(minChunkSec * Double(sampleRate))
        if samples.count <= maxLen {
            return [samples]
        }

        let win = max(1, sampleRate / 10) // 100ms window
        var chunks: [[Float]] = []
        var start = 0
        while start < samples.count {
            let remaining = samples.count - start
            if remaining <= maxLen {
                chunks.append(Array(samples[start..<samples.count]))
                break
            }
            let searchBegin = start + minLen
            let searchEnd = min(samples.count - win, start + maxLen)
            var bestSplit = start + maxLen
            var bestEnergy = Float.greatestFiniteMagnitude
            var pos = searchBegin
            while pos < searchEnd {
                var energy: Float = 0
                for i in pos..<(pos + win) {
                    let v = samples[i]
                    energy += v * v
                }
                if energy < bestEnergy {
                    bestEnergy = energy
                    bestSplit = pos + win / 2
                }
                pos += win / 2
            }
            chunks.append(Array(samples[start..<bestSplit]))
            start = bestSplit
        }
        return chunks
    }

    func copyText(_ text: String) {
        guard !text.isEmpty else { return }
        UIPasteboard.general.string = text
        let impact = UIImpactFeedbackGenerator(style: .light)
        impact.impactOccurred()
        showToast("已复制到剪贴板")
    }

    func clearHistory() {
        history.removeAll()
        saveHistory()
    }

    func deleteModelAndUnload(_ model: ASRModelOption? = nil) {
        let target = model ?? modelManager.selectedModel
        if target == modelManager.selectedModel {
            runner.unload()
            status = .idle
        }
        modelManager.deleteModel(target)
    }

    private func showToast(_ msg: String) {
        toastMessage = msg
        Task {
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if self.toastMessage == msg {
                self.toastMessage = nil
            }
        }
    }

    private func requestMicPermission() async -> Bool {
        if #available(iOS 17.0, *) {
            switch AVAudioApplication.shared.recordPermission {
            case .granted:
                return true
            case .denied:
                return false
            case .undetermined:
                return await withCheckedContinuation { cont in
                    AVAudioApplication.requestRecordPermission { granted in
                        cont.resume(returning: granted)
                    }
                }
            @unknown default:
                return false
            }
        } else {
            return await withCheckedContinuation { cont in
                AVAudioSession.sharedInstance().requestRecordPermission { granted in
                    cont.resume(returning: granted)
                }
            }
        }
    }

    private func loadHistory() {
        if let data = UserDefaults.standard.data(forKey: historyKey),
           let decoded = try? JSONDecoder().decode([TranscriptEntry].self, from: data) {
            history = decoded
            latestText = decoded.first?.text ?? ""
        }
    }

    private func saveHistory() {
        if let data = try? JSONEncoder().encode(history) {
            UserDefaults.standard.set(data, forKey: historyKey)
        }
    }
}
