import AudioToolbox
import AVFoundation
import Foundation
import UIKit
import UserNotifications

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

struct BackgroundIntentOutcome: Sendable {
    let text: String
    let dialog: String
}

struct QuickReturnApp: Identifiable {
    let id: String
    let title: String
    let scheme: String
    let icon: String

    var url: URL? { URL(string: "\(scheme)://") }

    static let candidates: [QuickReturnApp] = [
        QuickReturnApp(id: "weixin", title: "微信", scheme: "weixin", icon: "message.fill"),
        QuickReturnApp(id: "xhs", title: "小红书", scheme: "xhsdiscover", icon: "flame.fill"),
        QuickReturnApp(id: "feishu", title: "飞书", scheme: "feishu", icon: "paperplane.fill"),
        QuickReturnApp(id: "lark", title: "Lark", scheme: "lark", icon: "paperplane.fill"),
        QuickReturnApp(id: "notes", title: "备忘录", scheme: "mobilenotes", icon: "note.text"),
    ]
}

final class AudioSampleBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    private var capturing: Bool = false

    var isCapturing: Bool {
        lock.lock()
        let c = capturing
        lock.unlock()
        return c
    }

    func setCapturing(_ value: Bool) {
        lock.lock()
        capturing = value
        lock.unlock()
    }

    func appendIfCapturing(_ newSamples: [Float]) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard capturing else { return false }
        samples.append(contentsOf: newSamples)
        return true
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

    var count: Int {
        lock.lock()
        let c = samples.count
        lock.unlock()
        return c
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
        case starting
        case recording
        case transcribing
        case error(String)
    }

    private enum PendingStartAction {
        case none
        case stop
        case cancel
    }

    private enum HapticKind {
        case start
        case success
        case cancel
        case error
    }

    @Published var status: Status = .idle
    @Published var audioLevel: Float = 0.0
    @Published var waveformBars: [Float] = Array(repeating: 0.08, count: 24)
    @Published var recordingSeconds: Double = 0.0
    @Published var silenceProgress: Double = 0.0
    @Published var latestText: String = ""
    @Published var history: [TranscriptEntry] = []
    @Published var toastMessage: String?
    @Published var isChannelWarm: Bool = false
    @Published var showWarmupOverlay: Bool = false

    @Published var autoCopyToClipboard: Bool = true {
        didSet { UserDefaults.standard.set(autoCopyToClipboard, forKey: "lv_auto_copy") }
    }
    @Published var autoStopOnSilence: Bool = false {
        didSet { UserDefaults.standard.set(autoStopOnSilence, forKey: "lv_auto_vad") }
    }
    @Published var silenceTimeoutSec: Double = 1.5 {
        didSet { UserDefaults.standard.set(silenceTimeoutSec, forKey: "lv_silence_timeout") }
    }
    @Published var preferBuiltInMic: Bool = false {
        didSet {
            UserDefaults.standard.set(preferBuiltInMic, forKey: "lv_prefer_builtin_mic")
            if oldValue != preferBuiltInMic && isChannelWarm && status == .idle {
                stopKeepAliveSession()
            }
        }
    }
    @Published var holdToTalkMode: Bool = false {
        didSet { UserDefaults.standard.set(holdToTalkMode, forKey: "lv_hold_to_talk") }
    }
    @Published var appendMode: Bool = false {
        didSet { UserDefaults.standard.set(appendMode, forKey: "lv_append_mode") }
    }
    @Published var removeFillers: Bool = true {
        didSet { UserDefaults.standard.set(removeFillers, forKey: "lv_remove_fillers") }
    }
    @Published var sentenceStreamingEnabled: Bool = false {
        didSet { UserDefaults.standard.set(sentenceStreamingEnabled, forKey: "lv_sentence_streaming") }
    }
    @Published var keepAliveEnabled: Bool = true {
        didSet {
            UserDefaults.standard.set(keepAliveEnabled, forKey: "lv_keep_alive")
            if !keepAliveEnabled && status == .idle {
                stopKeepAliveSession()
            }
        }
    }
    /// Auto-sleep timeout in minutes (0 = never auto-sleep, manual only). Resets on every recording.
    @Published var keepAliveMinutes: Int = 30 {
        didSet {
            UserDefaults.standard.set(keepAliveMinutes, forKey: "lv_keep_alive_minutes")
            if isChannelWarm && status == .idle {
                scheduleKeepAliveSleep()
            }
        }
    }
    @Published var autoReturnAfterWarmup: Bool = true {
        didSet { UserDefaults.standard.set(autoReturnAfterWarmup, forKey: "lv_auto_return") }
    }
    @Published var backgroundNotificationsEnabled: Bool = false {
        didSet {
            UserDefaults.standard.set(backgroundNotificationsEnabled, forKey: "lv_bg_notify")
            if backgroundNotificationsEnabled {
                requestNotificationPermissionIfNeeded()
            }
        }
    }

    let modelManager = ModelManager()
    let hotwordStore = HotwordStore()

    private let runner = OfflineRecognizerRunner()
    private let sampleBuffer = AudioSampleBuffer()
    private var audioEngine: AVAudioEngine?
    private var keepAliveSleepTimer: Timer?
    private var pendingModelLoadTask: Task<Void, Error>?
    private var pendingStartAction: PendingStartAction = .none
    private var recordingStartDate: Date?
    private var meterTimer: Timer?
    private var lastSpeechDate: Date?
    private var hasHeardSpeech = false
    private var noiseFloorRMS: Float = 0.004
    private var noiseSampleCount: Int = 0
    private var allowTimerAutoStop: Bool = true
    private var allowSentenceStreaming: Bool = false
    private var recordingSessionId = UUID()
    private var streamedSegments: [String] = []
    private var streamedRawSegments: [String] = []
    private var streamedDurationSec: Double = 0
    private var streamedInferenceMs: Int = 0
    private var baseTextBeforeSession: String = ""
    private var isFlushingSegment: Bool = false
    private var pendingSegmentFlushTask: Task<Void, Never>?
    private var memoryWarningObserver: NSObjectProtocol?
    private var audioInterruptionObserver: NSObjectProtocol?
    private let historyKey = "local_voice_history_v1"

    private init() {
        let ud = UserDefaults.standard
        if ud.object(forKey: "lv_auto_copy") != nil { autoCopyToClipboard = ud.bool(forKey: "lv_auto_copy") }
        if ud.object(forKey: "lv_auto_vad") != nil { autoStopOnSilence = ud.bool(forKey: "lv_auto_vad") }
        if ud.object(forKey: "lv_prefer_builtin_mic") != nil { preferBuiltInMic = ud.bool(forKey: "lv_prefer_builtin_mic") }
        if ud.object(forKey: "lv_hold_to_talk") != nil { holdToTalkMode = ud.bool(forKey: "lv_hold_to_talk") }
        if ud.object(forKey: "lv_append_mode") != nil { appendMode = ud.bool(forKey: "lv_append_mode") }
        if ud.object(forKey: "lv_remove_fillers") != nil { removeFillers = ud.bool(forKey: "lv_remove_fillers") }
        if ud.object(forKey: "lv_sentence_streaming") != nil { sentenceStreamingEnabled = ud.bool(forKey: "lv_sentence_streaming") }
        if ud.object(forKey: "lv_keep_alive") != nil { keepAliveEnabled = ud.bool(forKey: "lv_keep_alive") }
        if ud.object(forKey: "lv_keep_alive_minutes") != nil {
            let mins = ud.integer(forKey: "lv_keep_alive_minutes")
            if [0, 10, 30, 60].contains(mins) { keepAliveMinutes = mins }
        }
        if ud.object(forKey: "lv_auto_return") != nil { autoReturnAfterWarmup = ud.bool(forKey: "lv_auto_return") }
        if ud.object(forKey: "lv_bg_notify") != nil { backgroundNotificationsEnabled = ud.bool(forKey: "lv_bg_notify") }
        let savedTimeout = ud.double(forKey: "lv_silence_timeout")
        if savedTimeout >= 0.8 && savedTimeout <= 4.0 {
            silenceTimeoutSec = savedTimeout
        }
        loadHistory()
        setupSystemObservers()
        LocalLoopbackBridge.shared.onCommand = { [weak self] cmd in
            Task { @MainActor [weak self] in
                await self?.handleRemoteBridgeCommand(cmd)
            }
        }
        LocalLoopbackBridge.shared.start()
    }

    private func setupSystemObservers() {
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if case .idle = self.status {
                    AppLogger.shared.warn("Memory warning received while idle; unloading model from RAM")
                    self.runner.unload()
                }
            }
        }

        audioInterruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let info = note.userInfo,
                  let rawType = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: rawType) else {
                return
            }
            if type == .began {
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    AppLogger.shared.warn("Audio session interrupted by system/call; releasing warm channel")
                    if case .recording = self.status {
                        self.cancelRecording()
                    }
                    self.stopKeepAliveSession()
                }
            }
        }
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

    var installedQuickReturnApps: [QuickReturnApp] {
        QuickReturnApp.candidates.filter { app in
            guard let url = app.url else { return false }
            return UIApplication.shared.canOpenURL(url)
        }
    }

    func openQuickReturnApp(_ app: QuickReturnApp, copyLatestFirst: Bool = true) {
        if copyLatestFirst && !latestText.isEmpty {
            UIPasteboard.general.string = latestText
        }
        guard let url = app.url else { return }
        UIApplication.shared.open(url)
    }

    func selectModel(_ model: ASRModelOption) async {
        guard modelManager.selectedModel != model else { return }
        if case .recording = status { return }
        if case .starting = status { return }
        if case .transcribing = status { return }
        runner.unload()
        modelManager.selectedModel = model
        status = .idle
        if modelManager.isInstalled(model) {
            await warmUpIfReady()
        }
    }

    func handleRemoteBridgeCommand(_ cmd: String) async {
        AppLogger.shared.info("Remote keyboard command: /\(cmd)")
        switch cmd {
        case "toggle":
            if case .recording = status {
                await stopAndTranscribe(isBackgroundFlow: true)
            } else if case .transcribing = status {
                return
            } else {
                await startRecording(allowAutoStop: false, allowStreaming: true)
            }
        case "start":
            await startRecording(allowAutoStop: false, allowStreaming: true)
        case "stop":
            await stopAndTranscribe(isBackgroundFlow: true)
        case "cancel":
            cancelRecording()
        case "sleep":
            if case .recording = status {
                cancelRecording()
            }
            stopKeepAliveSession()
        default:
            break
        }
    }

    /// Activates foreground AVAudioSession keep-alive so the keyboard extension and Action Button
    /// can record in the background with ZERO app switching.
    /// When launched via keyboard URL scheme (`localvoice://warmup?from=<bundleId>`), automatically
    /// bounces right back to the caller app (WeChat / Xiaohongshu / Feishu / Notes / etc.).
    func activateWarmChannel(returnToBundleId: String? = nil) async {
        guard modelManager.isModelInstalled else {
            status = .error("请先下载 \(modelManager.selectedModel.displayName)")
            return
        }
        let granted = await requestMicPermission()
        guard granted else {
            status = .error("未获得麦克风权限，请在系统设置中开启")
            return
        }

        // Wait briefly for the foreground transition to finish (.inactive -> .active) so iOS
        // activates .playAndRecord cleanly without locking Control Center volume at 100%.
        for _ in 0..<10 {
            if UIApplication.shared.applicationState == .active {
                break
            }
            try? await Task.sleep(nanoseconds: 30_000_000)
        }

        let loadSpec = currentLoadSpec()
        pendingModelLoadTask = Task {
            try await self.runner.load(spec: loadSpec)
        }
        do {
            try ensureAudioEngineRunning(preferPlayAndRecord: true)
            sampleBuffer.setCapturing(false)
            sampleBuffer.reset()
            isChannelWarm = true
            scheduleKeepAliveSleep()
            LocalLoopbackBridge.shared.start()
            LocalLoopbackBridge.shared.updateState("standby", warm: true)
            triggerHaptic(.success)
            showWarmupOverlay = true
            let desc = keepAliveMinutes == 0 ? "manual sleep" : "auto-sleep in \(keepAliveMinutes)m"
            AppLogger.shared.info("Warm background audio channel activated (\(desc), from=\(returnToBundleId ?? "manual"))")

            if autoReturnAfterWarmup, let bundleId = returnToBundleId, !bundleId.isEmpty {
                if let returnURL = Self.returnURL(forBundleId: bundleId) {
                    AppLogger.shared.info("Auto-returning to \(bundleId) via \(returnURL.absoluteString)")
                    // Give iOS ~220ms to settle the foreground .playAndRecord audio session before backgrounding
                    try? await Task.sleep(nanoseconds: 220_000_000)
                    await UIApplication.shared.open(returnURL)
                } else {
                    AppLogger.shared.info("No return URL scheme mapped for bundleId=\(bundleId)")
                }
            }
        } catch {
            let nsErr = error as NSError
            AppLogger.shared.error("Warm channel activation failed [\(nsErr.domain) \(nsErr.code)]: \(nsErr.localizedDescription)")
            status = .error("激活语音通道失败：\(nsErr.localizedDescription)")
        }
    }

    private static func returnURL(forBundleId rawBundleId: String) -> URL? {
        let bid = rawBundleId.lowercased()
        let map: [String: [String]] = [
            "com.tencent.xin": ["weixin://"],
            "com.xingin.discover": ["xhsdiscover://"],
            "com.ss.iphone.lark": ["feishu://", "lark://"],
            "com.bytedance.ee.lark": ["lark://", "feishu://"],
            "com.apple.mobilenotes": ["mobilenotes://"],
            "com.apple.mobilesms": ["sms://"],
            "com.tencent.mqq": ["mqq://"],
            "com.laiwang.dingtalk": ["dingtalk://"],
            "com.zhihu.ios": ["zhihu://"],
            "com.larus.nova": ["doubao://"],
            "com.anthropic.claude": ["claude://"],
            "com.openai.chat": ["chatgpt://"],
            "ph.telegra.telegraph": ["tg://"],
            "notion.id": ["notion://"],
            "md.obsidian": ["obsidian://"],
            "com.atebits.tweetie2": ["twitter://"],
            "com.tencent.ww": ["wxwork://"],
        ]
        guard let candidates = map[bid] else { return nil }
        for str in candidates {
            if let url = URL(string: str), UIApplication.shared.canOpenURL(url) {
                return url
            }
        }
        // Fallback: try first candidate even if not listed in LSApplicationQueriesSchemes
        return candidates.first.flatMap(URL.init(string:))
    }

    func stopKeepAliveSession() {
        keepAliveSleepTimer?.invalidate()
        keepAliveSleepTimer = nil
        sampleBuffer.setCapturing(false)
        sampleBuffer.reset()
        if let engine = audioEngine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            audioEngine = nil
        }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        isChannelWarm = false
        showWarmupOverlay = false
        LocalLoopbackBridge.shared.updateState("idle", warm: false)
        AppLogger.shared.info("Background audio channel put to sleep")
    }

    private func scheduleKeepAliveSleep() {
        keepAliveSleepTimer?.invalidate()
        keepAliveSleepTimer = nil
        guard keepAliveEnabled, keepAliveMinutes > 0 else { return }
        let idleSec = TimeInterval(keepAliveMinutes * 60)
        keepAliveSleepTimer = Timer.scheduledTimer(withTimeInterval: idleSec, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if case .idle = self.status {
                    AppLogger.shared.info("Keep-alive idle timeout (\(self.keepAliveMinutes)m) reached; sleeping audio channel")
                    self.stopKeepAliveSession()
                }
            }
        }
    }

    private func ensureAudioEngineRunning(preferPlayAndRecord: Bool = false) throws {
        if let existing = audioEngine, existing.isRunning {
            return
        }
        // Clean up any stale stopped engine before rebuilding
        if let stale = audioEngine {
            stale.inputNode.removeTap(onBus: 0)
            stale.stop()
            audioEngine = nil
        }

        let session = AVAudioSession.sharedInstance()
        // Treat both .active and .inactive (URL launch transition) as foreground so we ALWAYS use
        // .playAndRecord + .mixWithOthers and NEVER trigger iOS's .record Control Center volume lock.
        let usePlayAndRecord = preferPlayAndRecord || (UIApplication.shared.applicationState != .background)

        if usePlayAndRecord {
            var options: AVAudioSession.CategoryOptions = [.mixWithOthers, .defaultToSpeaker]
            if !preferBuiltInMic {
                options.insert(.allowBluetooth)
            }
            try session.setCategory(.playAndRecord, mode: .default, options: options)
            try session.setActive(true)
        } else {
            // Pure background cold activation (Action Button AudioRecordingIntent)
            do {
                var options: AVAudioSession.CategoryOptions = [.mixWithOthers, .defaultToSpeaker]
                if !preferBuiltInMic {
                    options.insert(.allowBluetooth)
                }
                try session.setCategory(.playAndRecord, mode: .default, options: options)
                try session.setActive(true)
            } catch {
                let firstErr = error as NSError
                AppLogger.shared.warn("Background .playAndRecord failed [\(firstErr.domain) \(firstErr.code)], falling back to .record")
                try session.setCategory(.record, mode: .default, options: [])
                try session.setActive(true)
            }
        }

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

        let bufferRef = self.sampleBuffer
        inputNode.installTap(onBus: 0, bufferSize: 4096, format: inputFormat) { [weak self] pcmBuffer, _ in
            // Discard immediately when warm standby is idle (zero recording, zero RAM growth)
            guard bufferRef.isCapturing else { return }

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
            guard bufferRef.appendIfCapturing(arr) else { return }

            var sumSq: Float = 0
            for s in arr { sumSq += s * s }
            let rms = sqrt(sumSq / Float(max(1, count)))
            Task { @MainActor [weak self] in
                guard let self, case .recording = self.status else { return }
                let level = min(1.0, rms * 13.0)
                self.audioLevel = level
                self.waveformBars.removeFirst()
                self.waveformBars.append(max(0.08, level))

                if !self.hasHeardSpeech && self.noiseSampleCount < 4 {
                    self.noiseSampleCount += 1
                    self.noiseFloorRMS = min(self.noiseFloorRMS, rms)
                }
                let threshold = max(Float(0.011), min(Float(0.032), self.noiseFloorRMS * 2.6))
                if rms > threshold {
                    self.hasHeardSpeech = true
                    self.lastSpeechDate = Date()
                }
            }
        }

        engine.prepare()
        try engine.start()
        self.audioEngine = engine
        AppLogger.shared.info("Audio engine active: mic=\(routeName) (\(Int(inputFormat.sampleRate))Hz -> 16000Hz, playAndRecord=\(usePlayAndRecord))")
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
        } else if case .starting = status {
            pendingStartAction = .stop
        } else {
            await startRecording(allowAutoStop: true, allowStreaming: !autoStopOnSilence)
        }
    }

    /// Background two-press Action Button flow (never leaves WeChat / Feishu / Notes).
    func toggleBackgroundRecording() async -> BackgroundIntentOutcome {
        if case .recording = status {
            let text = await stopAndTranscribe(isBackgroundFlow: true)
            if text.isEmpty {
                return BackgroundIntentOutcome(text: "", dialog: "未识别到有效语音")
            }
            return BackgroundIntentOutcome(text: text, dialog: "已复制：\(Self.preview(text))")
        }
        if case .transcribing = status {
            return BackgroundIntentOutcome(text: "", dialog: "正在离线识别上一条语音…")
        }
        let started = await startRecording(allowAutoStop: false, allowStreaming: true)
        if started {
            return BackgroundIntentOutcome(text: "", dialog: "正在录音，停顿可分段上屏，说完再按一次结束")
        }
        if case .error(let msg) = status {
            return BackgroundIntentOutcome(text: "", dialog: msg)
        }
        return BackgroundIntentOutcome(text: "", dialog: "无法启动后台录音")
    }

    /// Background single-press hands-free dictation (never leaves WeChat / Feishu / Notes).
    /// Press once -> speak -> pause briefly -> auto-stops, transcribes, copies, returns text.
    func recordOneShotInBackground(maxDurationSec: Double = 24.0) async -> BackgroundIntentOutcome {
        // If already recording, treat second press as immediate stop & transcribe
        if case .recording = status {
            let text = await stopAndTranscribe(isBackgroundFlow: true)
            if text.isEmpty {
                return BackgroundIntentOutcome(text: "", dialog: "未识别到有效语音")
            }
            return BackgroundIntentOutcome(text: text, dialog: "已复制：\(Self.preview(text))")
        }

        let started = await startRecording(allowAutoStop: false)
        guard started else {
            if case .error(let msg) = status {
                return BackgroundIntentOutcome(text: "", dialog: msg)
            }
            return BackgroundIntentOutcome(text: "", dialog: "无法启动后台录音")
        }

        let startWall = Date()
        let noSpeechLimit = 6.5
        let pauseThreshold = max(0.9, min(3.0, silenceTimeoutSec))

        while case .recording = status {
            try? await Task.sleep(nanoseconds: 100_000_000)
            guard case .recording = status else { break }
            let elapsed = Date().timeIntervalSince(startWall)
            if !hasHeardSpeech && elapsed >= noSpeechLimit {
                cancelRecording()
                return BackgroundIntentOutcome(text: "", dialog: "未检测到说话，已取消")
            }
            if hasHeardSpeech,
               let lastSpeech = lastSpeechDate,
               Date().timeIntervalSince(lastSpeech) >= pauseThreshold {
                AppLogger.shared.info("One-shot background silence pause reached (\(String(format: "%.1f", pauseThreshold))s)")
                break
            }
            if elapsed >= maxDurationSec {
                AppLogger.shared.info("One-shot background max duration reached (\(Int(maxDurationSec))s)")
                break
            }
        }

        guard case .recording = status else {
            return BackgroundIntentOutcome(text: latestText, dialog: latestText.isEmpty ? "录音已结束" : "已复制：\(Self.preview(latestText))")
        }

        let text = await stopAndTranscribe(isBackgroundFlow: true)
        if text.isEmpty {
            return BackgroundIntentOutcome(text: "", dialog: "未识别到有效语音")
        }
        return BackgroundIntentOutcome(text: text, dialog: "已复制：\(Self.preview(text))")
    }

    @discardableResult
    func startRecording(allowAutoStop: Bool = true, allowStreaming: Bool = false) async -> Bool {
        if case .recording = status { return true }
        if case .starting = status { return true }
        if case .transcribing = status { return false }

        guard modelManager.isModelInstalled else {
            status = .error("请先下载 \(modelManager.selectedModel.displayName)（\(modelManager.selectedModel.approxSizeLabel)）")
            triggerHaptic(.error)
            return false
        }

        pendingStartAction = .none
        status = .starting

        let granted = await requestMicPermission()
        guard granted else {
            status = .error("未获得麦克风权限，请在系统设置中开启")
            AppLogger.shared.error("Microphone permission denied")
            triggerHaptic(.error)
            return false
        }

        if pendingStartAction == .cancel {
            pendingStartAction = .none
            status = .idle
            return false
        }

        // Zero-latency fast-start: load model in parallel while microphone captures speech immediately
        let loadSpec = currentLoadSpec()
        pendingModelLoadTask = Task {
            try await self.runner.load(spec: loadSpec)
        }

        do {
            keepAliveSleepTimer?.invalidate()
            keepAliveSleepTimer = nil

            try ensureAudioEngineRunning()

            sampleBuffer.reset()
            hasHeardSpeech = false
            lastSpeechDate = nil
            noiseFloorRMS = 0.004
            noiseSampleCount = 0
            silenceProgress = 0
            waveformBars = Array(repeating: 0.08, count: 24)
            allowTimerAutoStop = allowAutoStop
            allowSentenceStreaming = allowStreaming
            recordingSessionId = UUID()
            streamedSegments = []
            streamedRawSegments = []
            streamedDurationSec = 0
            streamedInferenceMs = 0
            baseTextBeforeSession = appendMode ? latestText : ""
            isFlushingSegment = false
            pendingSegmentFlushTask = nil

            sampleBuffer.setCapturing(true)
            self.recordingStartDate = Date()
            self.recordingSeconds = 0
            self.status = .recording
            self.isChannelWarm = true
            LocalLoopbackBridge.shared.start()
            LocalLoopbackBridge.shared.updateState("recording", warm: true)

            triggerHaptic(.start)
            AppLogger.shared.info("Recording started [\(modelManager.selectedModel.displayName)]")

            if pendingStartAction == .cancel {
                pendingStartAction = .none
                cancelRecording()
                return false
            } else if pendingStartAction == .stop {
                pendingStartAction = .none
                Task { await self.stopAndTranscribe() }
                return true
            }

            meterTimer?.invalidate()
            meterTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, case .recording = self.status else { return }
                    if let start = self.recordingStartDate {
                        self.recordingSeconds = Date().timeIntervalSince(start)
                    }
                    if self.allowTimerAutoStop && self.autoStopOnSilence && self.hasHeardSpeech,
                       let lastSpeech = self.lastSpeechDate {
                        let quietFor = Date().timeIntervalSince(lastSpeech)
                        self.silenceProgress = min(1.0, max(0.0, quietFor / max(0.5, self.silenceTimeoutSec)))
                        if quietFor >= self.silenceTimeoutSec {
                            AppLogger.shared.info("Silence detected (\(String(format: "%.1f", self.silenceTimeoutSec))s), auto-stopping")
                            await self.stopAndTranscribe()
                        }
                    } else if self.allowSentenceStreaming && self.sentenceStreamingEnabled && !self.isFlushingSegment && self.hasHeardSpeech,
                              let lastSpeech = self.lastSpeechDate {
                        self.silenceProgress = 0
                        let bufferedSec = Double(self.sampleBuffer.count) / 16000.0
                        let quietFor = Date().timeIntervalSince(lastSpeech)
                        let segPause = max(1.8, min(2.4, self.silenceTimeoutSec + 0.5))
                        if (bufferedSec >= 4.5 && quietFor >= segPause) || bufferedSec >= 20.0 {
                            self.triggerSegmentFlush(sessionId: self.recordingSessionId)
                        }
                    } else {
                        self.silenceProgress = 0
                    }
                }
            }
            return true
        } catch {
            let nsErr = error as NSError
            AppLogger.shared.error("Failed to start recording [\(nsErr.domain) \(nsErr.code)]: \(nsErr.localizedDescription)")
            let isBg = UIApplication.shared.applicationState != .active
            if isBg {
                status = .error("iOS 限制后台冷启动开麦（\(nsErr.code)）：请轻点键盘中央麦克风激活离线语音通道一次，之后即可持续免跳转直接说")
            } else {
                status = .error("启动录音失败：\(nsErr.localizedDescription)")
            }
            triggerHaptic(.error)
            return false
        }
    }

    private func triggerSegmentFlush(sessionId: UUID) {
        let segSamples = sampleBuffer.drain()
        hasHeardSpeech = false
        lastSpeechDate = nil
        let segDuration = Double(segSamples.count) / 16000.0
        guard segDuration >= 0.35 else { return }

        let processed = Self.preprocessAudio(segSamples)
        guard processed.rawPeak > 0.003 else { return }

        isFlushingSegment = true
        let chunks = Self.splitIntoChunks(processed.samples, sampleRate: 16000, maxChunkSec: 22.0, minChunkSec: 14.0)
        let hotwordsCSV = hotwordStore.llmHotwordsCSV
        let activeModel = modelManager.selectedModel
        let stripFillers = removeFillers
        let prevTask = pendingSegmentFlushTask

        pendingSegmentFlushTask = Task { @MainActor [weak self] in
            await prevTask?.value
            guard let self else { return }
            defer { self.isFlushingSegment = false }
            guard self.recordingSessionId == sessionId else { return }

            do {
                if let loadTask = self.pendingModelLoadTask {
                    try await loadTask.value
                    self.pendingModelLoadTask = nil
                } else {
                    try await self.runner.load(spec: self.currentLoadSpec())
                }
                let (rawText, ms) = try await self.runner.decode(
                    chunks: chunks,
                    sampleRate: 16000,
                    hotwordsCSV: hotwordsCSV
                )
                guard self.recordingSessionId == sessionId else { return }
                let segText = self.hotwordStore.apply(to: rawText, removeFillers: stripFillers)
                AppLogger.shared.info("[Stream \(activeModel.displayName)] \(String(format: "%.2f", segDuration))s in \(ms)ms | seg=\(segText)")
                if !segText.isEmpty {
                    self.streamedSegments.append(segText)
                    self.streamedRawSegments.append(rawText)
                    self.streamedDurationSec += segDuration
                    self.streamedInferenceMs += ms
                    let joined = self.streamedSegments.joined()
                    if !self.baseTextBeforeSession.isEmpty && self.appendMode {
                        let sep = self.baseTextBeforeSession.hasSuffix("\n") ? "" : " "
                        self.latestText = self.baseTextBeforeSession + sep + joined
                    } else {
                        self.latestText = joined
                    }
                    // Keep state as "recording" so keyboard inserts this sentence live while mic stays open
                    LocalLoopbackBridge.shared.publishResult(
                        text: segText,
                        model: activeModel.displayName,
                        keepState: "recording"
                    )
                }
            } catch {
                AppLogger.shared.warn("Live segment decode skipped: \(error.localizedDescription)")
            }
        }
    }

    func cancelRecording() {
        if case .starting = status {
            pendingStartAction = .cancel
            return
        }
        guard case .recording = status else { return }
        recordingSessionId = UUID()
        meterTimer?.invalidate()
        meterTimer = nil
        sampleBuffer.setCapturing(false)
        _ = sampleBuffer.drain()
        streamedSegments = []
        streamedRawSegments = []
        streamedDurationSec = 0
        streamedInferenceMs = 0
        isFlushingSegment = false
        audioLevel = 0
        silenceProgress = 0
        waveformBars = Array(repeating: 0.08, count: 24)
        status = .idle
        if keepAliveEnabled && (audioEngine?.isRunning ?? false) {
            isChannelWarm = true
            scheduleKeepAliveSleep()
            LocalLoopbackBridge.shared.updateState("standby", warm: true)
        } else {
            stopKeepAliveSession()
        }
        triggerHaptic(.cancel)
        showToast("已取消录音")
        AppLogger.shared.info("Recording cancelled by user")
    }

    @discardableResult
    func stopAndTranscribe(isBackgroundFlow: Bool = false) async -> String {
        if case .starting = status {
            pendingStartAction = .stop
            return ""
        }
        guard case .recording = status else { return "" }

        // Request extra background execution time so offline LLM-ASR decode is never suspended mid-flight
        var bgTaskID: UIBackgroundTaskIdentifier = .invalid
        bgTaskID = UIApplication.shared.beginBackgroundTask(withName: "LocalVoiceTranscribe") {
            if bgTaskID != .invalid {
                UIApplication.shared.endBackgroundTask(bgTaskID)
                bgTaskID = .invalid
            }
        }
        defer {
            if !keepAliveEnabled {
                stopKeepAliveSession()
            }
            if bgTaskID != .invalid {
                UIApplication.shared.endBackgroundTask(bgTaskID)
            }
        }

        meterTimer?.invalidate()
        meterTimer = nil

        // Stop capturing samples immediately; keep audioEngine warm in standby when keepAliveEnabled
        sampleBuffer.setCapturing(false)
        if !keepAliveEnabled {
            audioEngine?.inputNode.removeTap(onBus: 0)
            audioEngine?.stop()
            audioEngine = nil
            isChannelWarm = false
        }

        let rawSamples = sampleBuffer.drain()
        audioLevel = 0
        silenceProgress = 0
        waveformBars = Array(repeating: 0.08, count: 24)

        let tailDuration = Double(rawSamples.count) / 16000.0
        let tailProcessed = Self.preprocessAudio(rawSamples)
        let hasValidTail = tailDuration >= 0.25 && tailProcessed.rawPeak > 0.003

        let hotwordsCSV = hotwordStore.llmHotwordsCSV
        let activeModel = modelManager.selectedModel

        status = .transcribing
        LocalLoopbackBridge.shared.updateState("transcribing", warm: keepAliveEnabled && (audioEngine?.isRunning ?? false))

        // Wait for any in-flight live segment flush to finish in strict order
        if let flushTask = pendingSegmentFlushTask {
            await flushTask.value
            pendingSegmentFlushTask = nil
        }

        let nextIdleState = (keepAliveEnabled && (audioEngine?.isRunning ?? false)) ? "standby" : "idle"
        let nextWarmFlag = (nextIdleState == "standby")

        if !hasValidTail && streamedSegments.isEmpty {
            AppLogger.shared.warn("Ignored short/silent recording (\(String(format: "%.2f", tailDuration))s)")
            status = .idle
            isChannelWarm = nextWarmFlag
            if nextWarmFlag { scheduleKeepAliveSleep() }
            LocalLoopbackBridge.shared.updateState(nextIdleState, warm: nextWarmFlag)
            showToast(tailDuration < 0.25 ? "录音时间太短" : "未检测到声音")
            return ""
        }

        do {
            var tailFinalText = ""
            var tailRawText = ""
            var tailMs = 0

            if hasValidTail {
                let chunks = Self.splitIntoChunks(tailProcessed.samples, sampleRate: 16000, maxChunkSec: 22.0, minChunkSec: 14.0)
                if let loadTask = pendingModelLoadTask {
                    try await loadTask.value
                    pendingModelLoadTask = nil
                } else {
                    try await runner.load(spec: currentLoadSpec())
                }

                let decoded = try await runner.decode(
                    chunks: chunks,
                    sampleRate: 16000,
                    hotwordsCSV: hotwordsCSV
                )
                tailRawText = decoded.text
                tailMs = decoded.inferenceMs
                tailFinalText = hotwordStore.apply(to: tailRawText, removeFillers: removeFillers)
                let durStr = String(format: "%.2f", tailDuration)
                let p1 = String(format: "%.3f", Double(tailProcessed.rawPeak))
                let p2 = String(format: "%.3f", Double(tailProcessed.finalPeak))
                AppLogger.shared.info(
                    "[\(activeModel.displayName)] \(durStr)s (\(chunks.count) chunk) peak=\(p1)->\(p2) in \(tailMs)ms | raw=\(tailRawText) | final=\(tailFinalText)"
                )
            }

            var allFinal = streamedSegments
            var allRaw = streamedRawSegments
            if !tailFinalText.isEmpty {
                allFinal.append(tailFinalText)
                allRaw.append(tailRawText)
            }
            let combinedFinal = allFinal.joined()
            let combinedRaw = allRaw.joined()
            let totalDuration = streamedDurationSec + (hasValidTail ? tailDuration : 0)
            let totalMs = streamedInferenceMs + tailMs

            streamedSegments = []
            streamedRawSegments = []
            streamedDurationSec = 0
            streamedInferenceMs = 0

            if !combinedFinal.isEmpty {
                let outputText: String
                if appendMode && !baseTextBeforeSession.isEmpty && !isBackgroundFlow {
                    let sep = baseTextBeforeSession.hasSuffix("\n") ? "" : " "
                    outputText = baseTextBeforeSession + sep + combinedFinal
                } else {
                    outputText = combinedFinal
                }
                latestText = outputText

                let entry = TranscriptEntry(
                    text: combinedFinal,
                    rawText: combinedRaw,
                    durationSec: totalDuration,
                    inferenceMs: totalMs,
                    modelName: activeModel.displayName
                )
                history.insert(entry, at: 0)
                if history.count > 50 {
                    history.removeLast(history.count - 50)
                }
                saveHistory()

                // Publish only the unsent tail to keyboard (earlier segments were already streamed live)
                var bridgeId = ""
                if !tailFinalText.isEmpty {
                    bridgeId = LocalLoopbackBridge.shared.publishResult(
                        text: tailFinalText,
                        model: activeModel.displayName,
                        keepState: nextIdleState,
                        warm: nextWarmFlag
                    )
                } else {
                    LocalLoopbackBridge.shared.updateState(nextIdleState, warm: nextWarmFlag)
                }

                if autoCopyToClipboard || isBackgroundFlow {
                    UIPasteboard.general.string = outputText
                    showToast("已复制到剪贴板（\(totalMs) ms）")
                } else {
                    showToast("识别完成（\(totalMs) ms）")
                }

                if isBackgroundFlow && backgroundNotificationsEnabled {
                    postLocalCompletionNotification(text: combinedFinal, ms: totalMs)
                }

                triggerHaptic(.success)
                status = .idle
                isChannelWarm = nextWarmFlag
                if nextWarmFlag { scheduleKeepAliveSleep() }

                if isBackgroundFlow && !bridgeId.isEmpty {
                    for _ in 0..<25 {
                        if LocalLoopbackBridge.shared.wasFetched(id: bridgeId) {
                            break
                        }
                        try? await Task.sleep(nanoseconds: 40_000_000)
                    }
                }
                return outputText
            } else {
                showToast("未识别到有效语音")
                status = .idle
                isChannelWarm = nextWarmFlag
                if nextWarmFlag { scheduleKeepAliveSleep() }
                LocalLoopbackBridge.shared.updateState(nextIdleState, warm: nextWarmFlag)
                return ""
            }
        } catch {
            AppLogger.shared.error("Transcription failed: \(error.localizedDescription)")
            status = .error("识别失败：\(error.localizedDescription)")
            isChannelWarm = nextWarmFlag
            if nextWarmFlag { scheduleKeepAliveSleep() }
            LocalLoopbackBridge.shared.updateState(nextIdleState, warm: nextWarmFlag)
            triggerHaptic(.error)
            return ""
        }
    }

    private func triggerHaptic(_ kind: HapticKind) {
        let isActive = UIApplication.shared.applicationState == .active
        switch kind {
        case .start:
            if isActive {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            } else {
                AudioServicesPlaySystemSound(1519) // Taptic peek (works in background)
            }
        case .success:
            if isActive {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } else {
                AudioServicesPlaySystemSound(1520) // Taptic pop (works in background)
            }
        case .cancel:
            if isActive {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } else {
                AudioServicesPlaySystemSound(1519)
            }
        case .error:
            if isActive {
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            } else {
                AudioServicesPlaySystemSound(1521)
            }
        }
    }

    private func requestNotificationPermissionIfNeeded() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { granted, _ in
            AppLogger.log("INFO", "Local notification permission: \(granted)")
        }
    }

    private func postLocalCompletionNotification(text: String, ms: Int) {
        let content = UNMutableNotificationContent()
        content.title = "LocalVoice 已复制（\(ms) ms）"
        content.body = Self.preview(text, limit: 80)
        let req = UNNotificationRequest(
            identifier: "lv-result-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(req)
    }

    private static func preview(_ text: String, limit: Int = 36) -> String {
        if text.count <= limit { return text }
        return String(text.prefix(limit)) + "…"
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

        let win = max(1, sampleRate / 10)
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
        triggerHaptic(.cancel)
        showToast("已复制到剪贴板")
    }

    func clearLatestText() {
        latestText = ""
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
