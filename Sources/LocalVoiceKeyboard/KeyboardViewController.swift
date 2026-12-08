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
/// Clean native-style layout: compact status pill, quick punctuation row,
/// large thumb-friendly voice bar, and bottom control bar.
final class KeyboardViewController: UIInputViewController {
    private static let resultReadyNotification = "io.github.fideoj.localvoice.resultReady"
    private static let stateChangedNotification = "io.github.fideoj.localvoice.stateChanged"
    private static let lastInsertedKey = "lv_kb_last_inserted_id_v1"
    private static let baseURL = "http://127.0.0.1:18923"

    private let statusDot = UIView()
    private let statusLabel = UILabel()
    private let sleepButton = UIButton(type: .system)
    private let mainActionButton = UIButton(type: .system)
    private let globeButton = UIButton(type: .system)
    private let undoButton = UIButton(type: .system)
    private let backspaceButton = UIButton(type: .system)
    private let returnButton = UIButton(type: .system)

    private let lightHaptic = UIImpactFeedbackGenerator(style: .light)
    private let mediumHaptic = UIImpactFeedbackGenerator(style: .medium)

    private var lastInsertedText: String = ""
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
        lightHaptic.prepare()
        mediumHaptic.prepare()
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
        root.spacing = 10
        root.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(root)

        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 10),
            root.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -10),
            root.topAnchor.constraint(equalTo: view.topAnchor, constant: 8),
            root.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -8),
            view.heightAnchor.constraint(greaterThanOrEqualToConstant: 212),
        ])

        // 1. Compact single-line status bar (no confusing "最近：" text)
        let statusBar = UIStackView()
        statusBar.axis = .horizontal
        statusBar.alignment = .center
        statusBar.spacing = 8
        statusBar.isLayoutMarginsRelativeArrangement = true
        statusBar.layoutMargins = UIEdgeInsets(top: 7, left: 12, bottom: 7, right: 10)
        statusBar.backgroundColor = UIColor.secondarySystemBackground.withAlphaComponent(0.92)
        statusBar.layer.cornerRadius = 10
        statusBar.heightAnchor.constraint(equalToConstant: 34).isActive = true

        statusDot.backgroundColor = .systemGray3
        statusDot.layer.cornerRadius = 4
        statusDot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            statusDot.widthAnchor.constraint(equalToConstant: 8),
            statusDot.heightAnchor.constraint(equalToConstant: 8),
        ])

        statusLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        statusLabel.textColor = .secondaryLabel
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.text = hasFullAccess
            ? "检测离线语音通道中…"
            : "请到设置中开启「允许完全访问」（仅本机通信，不联网）"

        var sleepCfg = UIButton.Configuration.plain()
        sleepCfg.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: 6, bottom: 2, trailing: 4)
        sleepCfg.image = UIImage(systemName: "moon.zzz.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11))
        sleepCfg.imagePadding = 3
        var sleepAttr = AttributedString("休眠")
        sleepAttr.font = .systemFont(ofSize: 11.5, weight: .medium)
        sleepCfg.attributedTitle = sleepAttr
        sleepCfg.baseForegroundColor = .secondaryLabel
        sleepButton.configuration = sleepCfg
        sleepButton.setContentHuggingPriority(.required, for: .horizontal)
        sleepButton.isHidden = true
        sleepButton.addTarget(self, action: #selector(handleSleepTap), for: .touchUpInside)

        statusBar.addArrangedSubview(statusDot)
        statusBar.addArrangedSubview(statusLabel)
        statusBar.addArrangedSubview(sleepButton)
        root.addArrangedSubview(statusBar)

        // 2. Quick punctuation bar
        let punctRow = UIStackView()
        punctRow.axis = .horizontal
        punctRow.distribution = .fillEqually
        punctRow.spacing = 6
        for (title, insertStr) in [("，", "，"), ("。", "。"), ("？", "？"), ("！", "！"), ("、", "、"), ("空格", " ")] {
            let btn = makeKeyButton(title: title, fontSize: 15, bg: .secondarySystemBackground)
            btn.addAction(UIAction { [weak self] _ in
                self?.lightHaptic.impactOccurred()
                self?.textDocumentProxy.insertText(insertStr)
            }, for: .touchUpInside)
            punctRow.addArrangedSubview(btn)
        }
        punctRow.heightAnchor.constraint(equalToConstant: 38).isActive = true
        root.addArrangedSubview(punctRow)

        // 3. Large thumb-friendly full-width voice button
        mainActionButton.heightAnchor.constraint(equalToConstant: 60).isActive = true
        setMainButton(title: "激活离线语音通道", subtitle: nil, image: "bolt.fill", bg: .systemBlue)
        mainActionButton.addTarget(self, action: #selector(handleMainActionTap), for: .touchUpInside)
        root.addArrangedSubview(mainActionButton)

        // 4. Bottom system row: Globe | Undo | Backspace | Return
        let bottomRow = UIStackView()
        bottomRow.axis = .horizontal
        bottomRow.spacing = 6
        bottomRow.heightAnchor.constraint(equalToConstant: 42).isActive = true

        configureButton(
            globeButton,
            title: "切回输入法",
            systemImage: "globe",
            bg: .tertiarySystemFill,
            fg: .label
        )
        globeButton.addTarget(self, action: #selector(handleSwitchKeyboard(_:for:)), for: .allTouchEvents)

        configureButton(
            undoButton,
            title: "撤回",
            systemImage: "arrow.uturn.backward",
            bg: .tertiarySystemFill,
            fg: .label
        )
        undoButton.widthAnchor.constraint(equalToConstant: 78).isActive = true
        undoButton.isEnabled = false
        undoButton.addTarget(self, action: #selector(handleUndoTap), for: .touchUpInside)

        configureButton(
            backspaceButton,
            title: "",
            systemImage: "delete.left",
            bg: .tertiarySystemFill,
            fg: .label
        )
        backspaceButton.widthAnchor.constraint(equalToConstant: 66).isActive = true
        backspaceButton.addTarget(self, action: #selector(handleBackspaceDown), for: .touchDown)
        backspaceButton.addTarget(self, action: #selector(handleBackspaceUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])

        configureButton(
            returnButton,
            title: "换行",
            systemImage: "return",
            bg: .tertiarySystemFill,
            fg: .label
        )
        returnButton.widthAnchor.constraint(equalToConstant: 78).isActive = true
        returnButton.addTarget(self, action: #selector(handleReturnTap), for: .touchUpInside)

        bottomRow.addArrangedSubview(globeButton)
        bottomRow.addArrangedSubview(undoButton)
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
        b.layer.cornerRadius = 9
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

    private func setMainButton(title: String, subtitle: String?, image: String, bg: UIColor) {
        var config = UIButton.Configuration.filled()
        config.baseBackgroundColor = bg
        config.baseForegroundColor = .white
        config.cornerStyle = .large
        config.image = UIImage(systemName: image, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold))
        config.imagePadding = 8
        config.titleAlignment = .center
        var attr = AttributedString(title)
        attr.font = .systemFont(ofSize: 16, weight: .semibold)
        config.attributedTitle = attr
        if let subtitle, !subtitle.isEmpty {
            var subAttr = AttributedString(subtitle)
            subAttr.font = .systemFont(ofSize: 11, weight: .regular)
            config.attributedSubtitle = subAttr
        }
        mainActionButton.configuration = config
    }

    private func setStatus(dot: UIColor, text: String, textColor: UIColor = .secondaryLabel) {
        statusDot.backgroundColor = dot
        statusLabel.text = text
        statusLabel.textColor = textColor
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
        setMainButton(title: "激活离线语音通道", subtitle: "首次需跳转 1 秒，之后免跳转直接说", image: "bolt.fill", bg: .systemBlue)
        setStatus(dot: .systemGray3, text: "语音通道未激活", textColor: .secondaryLabel)
    }

    private func applyBridgePayload(_ payload: BridgePayload, autoInsertIfFresh: Bool) {
        lastBridgeState = payload.state
        isBridgeWarm = (payload.warm ?? false) || payload.state == "recording" || payload.state == "standby"
        sleepButton.isHidden = !isBridgeWarm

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
            setMainButton(title: "正在说话 · 点击结束上屏", subtitle: nil, image: "stop.fill", bg: .systemRed)
            setStatus(dot: .systemRed, text: justInserted ? "已上屏一段，继续聆听中…" : "正在离线录音…", textColor: .systemRed)
        case "transcribing":
            setMainButton(title: "本地离线识别中…", subtitle: nil, image: "waveform", bg: .systemOrange)
            setStatus(dot: .systemOrange, text: "正在转写，即将自动上屏…", textColor: .systemOrange)
        case "standby":
            setMainButton(title: "点击开始说话", subtitle: "免跳转 · 说完自动上屏", image: "mic.fill", bg: .systemBlue)
            if justInserted {
                setStatus(dot: .systemGreen, text: "已自动上屏 · 可继续点击说话", textColor: .systemGreen)
            } else {
                let modelTag = payload.model.isEmpty ? "离线通道就绪" : "\(payload.model) 就绪"
                setStatus(dot: .systemGreen, text: "\(modelTag) · 可点下方按钮或操作按钮", textColor: .systemGreen)
            }
        default:
            if isBridgeWarm {
                setMainButton(title: "点击开始说话", subtitle: "免跳转 · 说完自动上屏", image: "mic.fill", bg: .systemBlue)
                setStatus(dot: .systemGreen, text: justInserted ? "已自动上屏" : "离线通道就绪", textColor: .systemGreen)
            } else {
                setMainButton(title: "激活离线语音通道", subtitle: "首次需跳转 1 秒，之后免跳转直接说", image: "bolt.fill", bg: .systemBlue)
                setStatus(dot: .systemGray3, text: justInserted ? "已自动上屏" : "语音通道休眠中", textColor: justInserted ? .systemGreen : .secondaryLabel)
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
        mediumHaptic.impactOccurred()
        if isBridgeWarm {
            setStatus(dot: .systemOrange, text: lastBridgeState == "recording" ? "正在结束并识别…" : "正在开启离线录音…", textColor: .systemOrange)
            sendBridgeCommand("/toggle", fallbackToWakeApp: true)
        } else {
            setStatus(dot: .systemBlue, text: "正在唤起 LocalVoice 激活通道…", textColor: .systemBlue)
            if let wake = URL(string: "localvoice://warmup") {
                let opened = openHostURL(wake)
                if !opened {
                    setStatus(dot: .systemOrange, text: "请手动切到 LocalVoice 点「预热键盘通道」", textColor: .systemOrange)
                }
            }
        }
    }

    @objc private func handleSleepTap() {
        lightHaptic.impactOccurred()
        sendBridgeCommand("/sleep", fallbackToWakeApp: false)
        setStatus(dot: .systemGray3, text: "已休眠离线语音通道", textColor: .secondaryLabel)
    }

    @objc private func handleUndoTap() {
        guard !lastInsertedText.isEmpty else { return }
        lightHaptic.impactOccurred()
        for _ in 0..<lastInsertedText.count {
            textDocumentProxy.deleteBackward()
        }
        lastInsertedText = ""
        undoButton.isEnabled = false
        setStatus(dot: isBridgeWarm ? .systemGreen : .systemGray3, text: "已撤回上一句", textColor: .secondaryLabel)
    }

    @objc private func handleSwitchKeyboard(_ sender: UIButton, for event: UIEvent) {
        if needsInputModeSwitchKey {
            handleInputModeList(from: sender, with: event)
        } else if event.allTouches?.first?.phase == .ended {
            lightHaptic.impactOccurred()
            advanceToNextInputMode()
        }
    }

    @objc private func handleBackspaceDown() {
        lightHaptic.impactOccurred()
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
        lightHaptic.impactOccurred()
        textDocumentProxy.insertText("\n")
    }

    /// ARM64e PAC-safe host app wake via Objective-C objc_msgSend helper (zero IMP unsafeBitCast).
    @discardableResult
    private func openHostURL(_ url: URL) -> Bool {
        let dispatched = LVKeyboardOpenURL(self, url) { [weak self] success in
            if !success {
                DispatchQueue.main.async {
                    self?.setStatus(dot: .systemOrange, text: "请手动切到 LocalVoice 点「预热键盘通道」", textColor: .systemOrange)
                }
            }
        }
        if !dispatched {
            extensionContext?.open(url, completionHandler: nil)
        }
        return dispatched
    }
}
