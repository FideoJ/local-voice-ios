import Foundation
import UIKit

private struct BridgePayload: Decodable {
    let state: String
    let warm: Bool?
    let id: String
    let text: String
    let model: String
    let ts: TimeInterval
}

/// Ultra-lightweight UIKit Keyboard Extension (<10 MB RAM, zero ML model in extension).
/// When LocalVoice's background audio channel is warm, tapping the big mic button directly
/// starts/stops offline recording over 127.0.0.1 with ZERO app switch and auto-inserts text.
final class KeyboardViewController: UIInputViewController {
    private static let resultReadyNotification = "io.github.fideoj.localvoice.resultReady"
    private static let stateChangedNotification = "io.github.fideoj.localvoice.stateChanged"
    private static let lastInsertedKey = "lv_kb_last_inserted_id_v1"
    private static let baseURL = "http://127.0.0.1:18923"

    private let statusLabel = UILabel()
    private let previewLabel = UILabel()
    private let mainActionButton = UIButton(type: .system)
    private let insertLastButton = UIButton(type: .system)
    private let undoButton = UIButton(type: .system)
    private let globeButton = UIButton(type: .system)
    private let sleepButton = UIButton(type: .system)
    private let backspaceButton = UIButton(type: .system)
    private let returnButton = UIButton(type: .system)

    private var lastInsertedText: String = ""
    private var cachedRemoteText: String = ""
    private var backspaceTimer: Timer?
    private var statusPollTimer: Timer?
    private var lastBridgeState: String = "offline"
    private var isBridgeWarm: Bool = false
    private var hasRegisteredDarwin = false

    private lazy var urlSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 0.8
        cfg.timeoutIntervalForResource = 1.2
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: cfg)
    }()

    deinit {
        unregisterDarwinObservers()
        backspaceTimer?.invalidate()
        statusPollTimer?.invalidate()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        buildUI()
        registerDarwinObservers()
        pollBridge(autoInsertIfFresh: true)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        pollBridge(autoInsertIfFresh: true)
        startLightPolling()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        statusPollTimer?.invalidate()
        statusPollTimer = nil
        backspaceTimer?.invalidate()
        backspaceTimer = nil
    }

    // MARK: - UI Construction

    private func buildUI() {
        view.backgroundColor = .clear

        let root = UIStackView()
        root.axis = .vertical
        root.spacing = 8
        root.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(root)

        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 10),
            root.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -10),
            root.topAnchor.constraint(equalTo: view.topAnchor, constant: 8),
            root.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -8),
            view.heightAnchor.constraint(greaterThanOrEqualToConstant: 214),
        ])

        // 1. Top status & preview card
        let statusCard = UIStackView()
        statusCard.axis = .vertical
        statusCard.spacing = 3
        statusCard.isLayoutMarginsRelativeArrangement = true
        statusCard.layoutMargins = UIEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
        statusCard.backgroundColor = UIColor.secondarySystemBackground.withAlphaComponent(0.92)
        statusCard.layer.cornerRadius = 10

        statusLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        statusLabel.textColor = .secondaryLabel
        statusLabel.text = "检测离线语音通道中…"

        previewLabel.font = .systemFont(ofSize: 13, weight: .regular)
        previewLabel.textColor = .label
        previewLabel.numberOfLines = 2
        previewLabel.text = hasFullAccess
            ? "点下方蓝键激活一次通道，之后 10 分钟内免跳转直接说"
            : "请在「设置 → 键盘 → LocalVoice 语音」开启允许完全访问（仅用于本机通信，不联网）"

        statusCard.addArrangedSubview(statusLabel)
        statusCard.addArrangedSubview(previewLabel)
        root.addArrangedSubview(statusCard)

        // 2. Quick punctuation bar
        let punctRow = UIStackView()
        punctRow.axis = .horizontal
        punctRow.distribution = .fillEqually
        punctRow.spacing = 6
        for (title, insertStr) in [("，", "，"), ("。", "。"), ("？", "？"), ("！", "！"), ("、", "、"), ("空格", " ")] {
            let btn = makeKeyButton(title: title, fontSize: 15, bg: .secondarySystemBackground)
            btn.addAction(UIAction { [weak self] _ in
                self?.textDocumentProxy.insertText(insertStr)
            }, for: .touchUpInside)
            punctRow.addArrangedSubview(btn)
        }
        punctRow.heightAnchor.constraint(equalToConstant: 36).isActive = true
        root.addArrangedSubview(punctRow)

        // 3. Main voice action + quick insert / undo row
        let actionRow = UIStackView()
        actionRow.axis = .horizontal
        actionRow.spacing = 8
        actionRow.heightAnchor.constraint(equalToConstant: 48).isActive = true

        configureButton(
            mainActionButton,
            title: "激活离线语音通道",
            systemImage: "mic.fill",
            bg: .systemBlue,
            fg: .white
        )
        mainActionButton.addTarget(self, action: #selector(handleMainActionTap), for: .touchUpInside)

        configureButton(
            insertLastButton,
            title: "插入",
            systemImage: "text.insert",
            bg: .secondarySystemBackground,
            fg: .label
        )
        insertLastButton.widthAnchor.constraint(equalToConstant: 70).isActive = true
        insertLastButton.addTarget(self, action: #selector(handleInsertLastTap), for: .touchUpInside)

        configureButton(
            undoButton,
            title: "撤回",
            systemImage: "arrow.uturn.backward",
            bg: .secondarySystemBackground,
            fg: .label
        )
        undoButton.widthAnchor.constraint(equalToConstant: 70).isActive = true
        undoButton.isEnabled = false
        undoButton.addTarget(self, action: #selector(handleUndoTap), for: .touchUpInside)

        actionRow.addArrangedSubview(mainActionButton)
        actionRow.addArrangedSubview(insertLastButton)
        actionRow.addArrangedSubview(undoButton)
        root.addArrangedSubview(actionRow)

        // 4. Bottom system row: Globe | Sleep | Backspace | Return
        let bottomRow = UIStackView()
        bottomRow.axis = .horizontal
        bottomRow.spacing = 6
        bottomRow.heightAnchor.constraint(equalToConstant: 40).isActive = true

        configureButton(
            globeButton,
            title: "切回",
            systemImage: "globe",
            bg: .tertiarySystemFill,
            fg: .label
        )
        globeButton.addTarget(self, action: #selector(handleSwitchKeyboard(_:for:)), for: .allTouchEvents)

        configureButton(
            sleepButton,
            title: "休眠",
            systemImage: "moon.zzz",
            bg: .tertiarySystemFill,
            fg: .secondaryLabel
        )
        sleepButton.widthAnchor.constraint(equalToConstant: 70).isActive = true
        sleepButton.isHidden = true
        sleepButton.addTarget(self, action: #selector(handleSleepTap), for: .touchUpInside)

        configureButton(
            backspaceButton,
            title: "",
            systemImage: "delete.left",
            bg: .tertiarySystemFill,
            fg: .label
        )
        backspaceButton.widthAnchor.constraint(equalToConstant: 64).isActive = true
        backspaceButton.addTarget(self, action: #selector(handleBackspaceDown), for: .touchDown)
        backspaceButton.addTarget(self, action: #selector(handleBackspaceUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])

        configureButton(
            returnButton,
            title: "换行",
            systemImage: "return",
            bg: .tertiarySystemFill,
            fg: .label
        )
        returnButton.widthAnchor.constraint(equalToConstant: 76).isActive = true
        returnButton.addTarget(self, action: #selector(handleReturnTap), for: .touchUpInside)

        bottomRow.addArrangedSubview(globeButton)
        bottomRow.addArrangedSubview(sleepButton)
        bottomRow.addArrangedSubview(backspaceButton)
        bottomRow.addArrangedSubview(returnButton)
        root.addArrangedSubview(bottomRow)
    }

    private func makeKeyButton(title: String, fontSize: CGFloat, bg: UIColor) -> UIButton {
        let b = UIButton(type: .system)
        b.setTitle(title, for: .normal)
        b.titleLabel?.font = .systemFont(ofSize: fontSize, weight: .medium)
        b.setTitleColor(.label, for: .normal)
        b.backgroundColor = bg
        b.layer.cornerRadius = 8
        return b
    }

    private func configureButton(_ b: UIButton, title: String, systemImage: String, bg: UIColor, fg: UIColor) {
        var config = UIButton.Configuration.filled()
        config.baseBackgroundColor = bg
        config.baseForegroundColor = fg
        config.cornerStyle = .medium
        config.image = UIImage(systemName: systemImage)
        config.imagePadding = title.isEmpty ? 0 : 4
        config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 8)
        if !title.isEmpty {
            var attr = AttributedString(title)
            attr.font = .systemFont(ofSize: 13, weight: .semibold)
            config.attributedTitle = attr
        }
        b.configuration = config
    }

    private func setMainButton(title: String, image: String, bg: UIColor) {
        var config = mainActionButton.configuration ?? UIButton.Configuration.filled()
        config.baseBackgroundColor = bg
        config.baseForegroundColor = .white
        config.image = UIImage(systemName: image)
        var attr = AttributedString(title)
        attr.font = .systemFont(ofSize: 13, weight: .semibold)
        config.attributedTitle = attr
        mainActionButton.configuration = config
    }

    // MARK: - Darwin IPC + Localhost Bridge

    private func registerDarwinObservers() {
        guard !hasRegisteredDarwin else { return }
        hasRegisteredDarwin = true
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let observer = Unmanaged.passUnretained(self).toOpaque()
        let callback: CFNotificationCallback = { _, observer, name, _, _ in
            guard let observer else { return }
            let vc = Unmanaged<KeyboardViewController>.fromOpaque(observer).takeUnretainedValue()
            let eventName = (name?.rawValue as String?) ?? ""
            DispatchQueue.main.async {
                vc.handleDarwinEvent(eventName)
            }
        }
        for event in [Self.resultReadyNotification, Self.stateChangedNotification] {
            CFNotificationCenterAddObserver(
                center,
                observer,
                callback,
                event as CFString,
                nil,
                .deliverImmediately
            )
        }
    }

    private func unregisterDarwinObservers() {
        guard hasRegisteredDarwin else { return }
        hasRegisteredDarwin = false
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterRemoveEveryObserver(center, Unmanaged.passUnretained(self).toOpaque())
    }

    private func handleDarwinEvent(_ name: String) {
        if name == Self.resultReadyNotification {
            pollBridge(autoInsertIfFresh: true)
        } else {
            pollBridge(autoInsertIfFresh: false)
        }
    }

    private func startLightPolling() {
        statusPollTimer?.invalidate()
        statusPollTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.pollBridge(autoInsertIfFresh: true)
        }
    }

    private func pollBridge(autoInsertIfFresh: Bool) {
        guard hasFullAccess, let url = URL(string: "\(Self.baseURL)/latest") else { return }
        let task = urlSession.dataTask(with: url) { [weak self] data, _, error in
            guard let self else { return }
            if let data, let payload = try? JSONDecoder().decode(BridgePayload.self, from: data) {
                DispatchQueue.main.async {
                    self.applyBridgePayload(payload, autoInsertIfFresh: autoInsertIfFresh)
                }
            } else if error != nil {
                DispatchQueue.main.async {
                    self.applyOfflineState()
                }
            }
        }
        task.resume()
    }

    private func sendBridgeCommand(_ path: String, fallbackToWakeApp: Bool) {
        guard hasFullAccess, let url = URL(string: "\(Self.baseURL)\(path)") else {
            if fallbackToWakeApp, let wake = URL(string: "localvoice://warmup") {
                openHostURL(wake)
            }
            return
        }
        let task = urlSession.dataTask(with: url) { [weak self] data, _, error in
            guard let self else { return }
            DispatchQueue.main.async {
                if let data, let payload = try? JSONDecoder().decode(BridgePayload.self, from: data) {
                    if (payload.warm ?? false) || payload.state == "recording" || payload.state == "standby" {
                        self.applyBridgePayload(payload, autoInsertIfFresh: false)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                            self?.pollBridge(autoInsertIfFresh: true)
                        }
                    } else if fallbackToWakeApp, let wake = URL(string: "localvoice://warmup") {
                        self.openHostURL(wake)
                    }
                } else if error != nil, fallbackToWakeApp, let wake = URL(string: "localvoice://warmup") {
                    self.openHostURL(wake)
                }
            }
        }
        task.resume()
    }

    private func applyOfflineState() {
        lastBridgeState = "offline"
        isBridgeWarm = false
        sleepButton.isHidden = true
        setMainButton(title: "激活离线语音通道", image: "bolt.fill", bg: .systemBlue)
        statusLabel.text = "⚪ 语音通道未激活（点下方蓝键 1 秒激活）"
        statusLabel.textColor = .secondaryLabel
        if !cachedRemoteText.isEmpty {
            previewLabel.text = "最近：\(cachedRemoteText)"
        } else {
            previewLabel.text = "激活后滑回当前 App，10 分钟内点此键或操作按钮零跳转直接说"
        }
    }

    private func applyBridgePayload(_ payload: BridgePayload, autoInsertIfFresh: Bool) {
        lastBridgeState = payload.state
        isBridgeWarm = (payload.warm ?? false) || payload.state == "recording" || payload.state == "standby"
        sleepButton.isHidden = !isBridgeWarm

        if !payload.text.isEmpty {
            cachedRemoteText = payload.text
        }

        var justInserted = false
        if autoInsertIfFresh && !payload.id.isEmpty && !payload.text.isEmpty {
            let lastId = UserDefaults.standard.string(forKey: Self.lastInsertedKey) ?? ""
            let age = Date().timeIntervalSince1970 - payload.ts
            if payload.id != lastId && age < 25.0 {
                UserDefaults.standard.set(payload.id, forKey: Self.lastInsertedKey)
                insertTextAndRemember(payload.text)
                justInserted = true
            }
        }

        switch payload.state {
        case "recording":
            setMainButton(title: "正在说话 · 点此结束", image: "stop.fill", bg: .systemRed)
            statusLabel.text = justInserted ? "🔴 已上屏一段 · 继续聆听中…" : "🔴 正在离线录音（免跳转）…"
            statusLabel.textColor = .systemRed
            previewLabel.text = justInserted ? payload.text : "自然停顿约 1 秒自动分段上屏，说完点红键或操作按钮结束"
        case "transcribing":
            setMainButton(title: "本地识别中…", image: "waveform", bg: .systemOrange)
            statusLabel.text = "⏳ 本地离线推理中…"
            statusLabel.textColor = .systemOrange
            previewLabel.text = justInserted ? payload.text : "即将自动写入输入框"
        case "standby":
            setMainButton(title: "点此直接说话（免跳转）", image: "mic.fill", bg: .systemBlue)
            if justInserted {
                statusLabel.text = "✅ 已自动上屏 · 通道热待机中"
                statusLabel.textColor = .systemGreen
                previewLabel.text = payload.text
            } else {
                statusLabel.text = "🟢 离线通道就绪 · 直接点蓝键或按操作按钮说话"
                statusLabel.textColor = .systemGreen
                previewLabel.text = payload.text.isEmpty ? "无需跳转 App · 10 分钟无操作自动休眠" : "最近：\(payload.text)"
            }
        default:
            if isBridgeWarm {
                setMainButton(title: "点此直接说话（免跳转）", image: "mic.fill", bg: .systemBlue)
            } else {
                setMainButton(title: "激活离线语音通道", image: "bolt.fill", bg: .systemBlue)
            }
            if justInserted {
                statusLabel.text = "✅ 已自动上屏（\(payload.model.isEmpty ? "LocalVoice" : payload.model)）"
                statusLabel.textColor = .systemGreen
                previewLabel.text = payload.text
            } else if !isBridgeWarm {
                statusLabel.text = "⚪ 语音通道休眠中 · 点蓝键激活一次后免跳转"
                statusLabel.textColor = .secondaryLabel
                previewLabel.text = payload.text.isEmpty ? "激活后 10 分钟内可直接在键盘内开麦上屏" : "最近：\(payload.text)"
            } else {
                statusLabel.text = "🟢 离线通道就绪 · 直接说话"
                statusLabel.textColor = .systemGreen
            }
        }
    }

    private func insertTextAndRemember(_ text: String) {
        guard !text.isEmpty else { return }
        textDocumentProxy.insertText(text)
        lastInsertedText = text
        undoButton.isEnabled = true
    }

    // MARK: - Button Actions

    @objc private func handleMainActionTap() {
        if isBridgeWarm {
            // Channel is warm! Toggle recording directly in background over 127.0.0.1 with ZERO app switch!
            statusLabel.text = lastBridgeState == "recording" ? "正在结束并识别…" : "正在开启离线录音…"
            sendBridgeCommand("/toggle", fallbackToWakeApp: true)
        } else {
            // Cold start: open LocalVoice briefly once to activate foreground AVAudioSession keep-alive
            statusLabel.text = "正在唤起 LocalVoice 激活语音通道…"
            if let wake = URL(string: "localvoice://warmup") {
                let opened = openHostURL(wake)
                if !opened {
                    statusLabel.text = "请手动切到 LocalVoice 点一下「预热键盘通道」"
                    statusLabel.textColor = .systemOrange
                }
            }
        }
    }

    @objc private func handleSleepTap() {
        sendBridgeCommand("/sleep", fallbackToWakeApp: false)
        statusLabel.text = "已休眠离线语音通道"
        statusLabel.textColor = .secondaryLabel
    }

    @objc private func handleInsertLastTap() {
        if !cachedRemoteText.isEmpty {
            insertTextAndRemember(cachedRemoteText)
            statusLabel.text = "✅ 已插入最近识别文本"
            statusLabel.textColor = .systemGreen
            return
        }
        if hasFullAccess, let clip = UIPasteboard.general.string, !clip.isEmpty {
            insertTextAndRemember(clip)
            statusLabel.text = "✅ 已从剪贴板插入"
            statusLabel.textColor = .systemGreen
            previewLabel.text = clip
        } else {
            pollBridge(autoInsertIfFresh: true)
            statusLabel.text = "暂无可插入内容"
            statusLabel.textColor = .secondaryLabel
        }
    }

    @objc private func handleUndoTap() {
        guard !lastInsertedText.isEmpty else { return }
        for _ in 0..<lastInsertedText.count {
            textDocumentProxy.deleteBackward()
        }
        lastInsertedText = ""
        undoButton.isEnabled = false
        statusLabel.text = "已撤回上一句"
        statusLabel.textColor = .secondaryLabel
    }

    @objc private func handleSwitchKeyboard(_ sender: UIButton, for event: UIEvent) {
        if needsInputModeSwitchKey {
            handleInputModeList(from: sender, with: event)
        } else if event.allTouches?.first?.phase == .ended {
            advanceToNextInputMode()
        }
    }

    @objc private func handleBackspaceDown() {
        textDocumentProxy.deleteBackward()
        backspaceTimer?.invalidate()
        backspaceTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in
            self?.textDocumentProxy.deleteBackward()
        }
    }

    @objc private func handleBackspaceUp() {
        backspaceTimer?.invalidate()
        backspaceTimer = nil
    }

    @objc private func handleReturnTap() {
        textDocumentProxy.insertText("\n")
    }

    /// iOS 18+ safe responder-chain openURL:options:completionHandler: (works under APPLICATION_EXTENSION_API_ONLY=YES).
    @discardableResult
    private func openHostURL(_ url: URL) -> Bool {
        let modernSel = NSSelectorFromString("openURL:options:completionHandler:")
        let legacySel = NSSelectorFromString("openURL:")
        var responder: UIResponder? = self
        while let r = responder {
            if r.responds(to: modernSel), let imp = r.method(for: modernSel) {
                typealias OpenFunc = @convention(c) (AnyObject, Selector, NSURL, NSDictionary, AnyObject?) -> Void
                let fn = unsafeBitCast(imp, to: OpenFunc.self)
                fn(r, modernSel, url as NSURL, NSDictionary(), nil)
                return true
            }
            if r.responds(to: legacySel) {
                _ = r.perform(legacySel, with: url)
                return true
            }
            responder = r.next
        }
        return false
    }
}
