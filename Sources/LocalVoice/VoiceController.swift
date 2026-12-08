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

final class OfflineRecognizerRunner: @unchecked Sendable {
    private let queue = DispatchQueue(label: "io.github.fideoj.localvoice.asr", qos: .userInitiated)
    private var recognizer: SherpaOnnxOfflineRecognizer?
    private var loadedModelPath: String = ""

    func load(modelPath: String, tokensPath: String, numThreads: Int = 2) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            queue.async {
                if self.recognizer != nil && self.loadedModelPath == modelPath {
                    cont.resume()
                    return
                }
                let t0 = CFAbsoluteTimeGetCurrent()
                let senseVoice = sherpaOnnxOfflineSenseVoiceModelConfig(
                    model: modelPath,
                    language: "auto",
                    useInverseTextNormalization: true
                )
                let modelConfig = sherpaOnnxOfflineModelConfig(
                    tokens: tokensPath,
                    numThreads: numThreads,
                    provider: "cpu",
                    debug: 0,
                    senseVoice: senseVoice
                )
                let featConfig = sherpaOnnxFeatureConfig(
                    sampleRate: 16000,
                    featureDim: 80
                )
                var config = sherpaOnnxOfflineRecognizerConfig(
                    featConfig: featConfig,
                    modelConfig: modelConfig,
                    decodingMethod: "greedy_search"
                )
                self.recognizer = SherpaOnnxOfflineRecognizer(config: &config)
                self.loadedModelPath = modelPath
                let elapsed = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
                AppLogger.log("INFO", String(format: "Loaded SenseVoice-Small in %.0f ms", elapsed))
                cont.resume()
            }
        }
    }

    func unload() {
        queue.async {
            self.recognizer = nil
            self.loadedModelPath = ""
        }
    }

    func decode(samples: [Float], sampleRate: Int = 16000) async throws -> (text: String, inferenceMs: Int) {
        try await withCheckedThrowingContinuation { cont in
            queue.async {
                guard let recognizer = self.recognizer else {
                    cont.resume(throwing: NSError(
                        domain: "OfflineRecognizerRunner",
                        code: -1,
                        userInfo: [NSLocalizedDescriptionKey: "语音模型尚未加载"]
                    ))
                    return
                }
                let t0 = CFAbsoluteTimeGetCurrent()
                let result = recognizer.decode(samples: samples, sampleRate: sampleRate)
                let ms = Int((CFAbsoluteTimeGetCurrent() - t0) * 1000.0)
                cont.resume(returning: (result.text, ms))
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
        let savedTimeout = UserDefaults.standard.double(forKey: "lv_silence_timeout")
        if savedTimeout >= 0.8 && savedTimeout <= 5.0 {
            silenceTimeoutSec = savedTimeout
        }
        loadHistory()
    }

    func warmUpIfReady() async {
        guard modelManager.isModelInstalled else { return }
        if case .idle = status {
            status = .loadingModel
            do {
                try await runner.load(
                    modelPath: modelManager.modelFileURL.path,
                    tokensPath: modelManager.tokensFileURL.path,
                    numThreads: 2
                )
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
            status = .error("请先下载离线语音模型（约 228MB）")
            return
        }

        let granted = await requestMicPermission()
        guard granted else {
            status = .error("未获得麦克风权限，请在系统设置中开启")
            AppLogger.shared.error("Microphone permission denied")
            return
        }

        // Load model before starting if needed
        status = .loadingModel
        do {
            try await runner.load(
                modelPath: modelManager.modelFileURL.path,
                tokensPath: modelManager.tokensFileURL.path,
                numThreads: 2
            )
        } catch {
            status = .error("模型加载失败：\(error.localizedDescription)")
            return
        }

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(
                .playAndRecord,
                mode: .measurement,
                options: [.defaultToSpeaker, .allowBluetooth]
            )
            try session.setActive(true, options: .notifyOthersOnDeactivation)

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

                // Compute RMS for UI meter & optional auto-stop
                var sumSq: Float = 0
                for s in arr { sumSq += s * s }
                let rms = sqrt(sumSq / Float(max(1, count)))
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.audioLevel = min(1.0, rms * 14.0)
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
            AppLogger.shared.info("Recording started (input \(Int(inputFormat.sampleRate))Hz -> 16000Hz)")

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

        let samples = sampleBuffer.drain()
        audioLevel = 0
        let duration = Double(samples.count) / 16000.0
        guard duration >= 0.25 else {
            AppLogger.shared.warn("Ignored short recording (\(String(format: "%.2f", duration))s)")
            status = .idle
            showToast("录音时间太短")
            return
        }

        status = .transcribing
        do {
            let (rawText, ms) = try await runner.decode(samples: samples, sampleRate: 16000)
            let finalText = hotwordStore.apply(to: rawText)
            AppLogger.shared.info("Transcribed \(String(format: "%.2f", duration))s in \(ms)ms | raw=\(rawText) | final=\(finalText)")

            if !finalText.isEmpty {
                latestText = finalText
                let entry = TranscriptEntry(
                    text: finalText,
                    rawText: rawText,
                    durationSec: duration,
                    inferenceMs: ms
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

    func deleteModelAndUnload() {
        runner.unload()
        modelManager.deleteModel()
        status = .idle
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
