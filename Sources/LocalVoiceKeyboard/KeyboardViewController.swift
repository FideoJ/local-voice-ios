import Foundation
import UIKit

private struct BridgePayload: Decodable {
    let state: String
    let id: String
    let text: String
    let model: String
    let ts: TimeInterval
}

/// Ultra-lightweight UIKit Keyboard Extension (<10 MB RAM, zero ML model in extension).
/// Receives offline transcription results directly from the LocalVoice main app via
/// 127.0.0.1 loopback + Darwin notifications and auto-inserts into any app via
/// textDocumentProxy.insertText(...) — no App Group required, works on free Apple ID.
final class KeyboardViewController: UIInputViewController {
    private static let resultReadyNotification = "io.github.fideoj.localvoice.resultReady"
    private static let stateChangedNotification = "io.github.fideoj.localvoice.stateChanged"
    private static let lastInsertedKey = "lv_kb_last_inserted_id_v1"
    private static let bridgeURL = URL(string: "http://127.0.0.1:18923/latest")!

    private let statusLabel = UILabel()
    private let previewLabel = UILabel()
    private let mainActionButton = UIButton(type: .system)
    private let insertLastButton = UIButton(type: .system)
    private let undoButton = UIButton(type: .system)
    private let globeButton = UIButton(type: .system)
    private let backspaceButton = UIButton(type: .system)
    private let returnButton = UIButton(type: .system)

    private var lastInsertedText: String = ""
    private var cachedRemoteText: String = ""
    private var backspaceTimer: Timer?
    private var statusPollTimer: Timer?
    private var lastBridgeState: String = "idle"
    private var hasRegisteredDarwin = false

    private lazy var urlSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 1.2
        cfg.timeoutIntervalForResource = 1.5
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
        updateGlobeVisibility()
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

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        updateGlobeVisibility()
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
            view.heightAnchor.constraint(greaterThanOrEqualToConstant: 212),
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
        statusLabel.text = "按侧边操作按钮说话，说完自动直接上屏"

        previewLabel.font = .systemFont(ofSize: 13, weight: .regular)
        previewLabel.textColor = .label
        previewLabel.numberOfLines = 2
        previewLabel.text = hasFullAccess
            ? "无需跳转 App · 100% 本地离线"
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
            title: " 语音录音（操作按钮免跳转）",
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
        insertLastButton.widthAnchor.constraint(equalToConstant: 74).isActive = true
        insertLastButton.addTarget(self, action: #selector(handleInsertLastTap), for: .touchUpInside)

        configureButton(
            undoButton,
            title: "撤回",
            systemImage: "arrow.uturn.backward",
            bg: .secondarySystemBackground,
            fg: .label
        )
        undoButton.widthAnchor.constraint(equalToConstant: 74).isActive = true
        undoButton.isEnabled = false
        undoButton.addTarget(self, action: #selector(handleUndoTap), for: .touchUpInside)

        actionRow.addArrangedSubview(mainActionButton)
        actionRow.addArrangedSubview(insertLastButton)
        actionRow.addArrangedSubview(undoButton)
        root.addArrangedSubview(actionRow)

        // 4. Bottom system row: Globe / Switch Back | Backspace | Return
        let bottomRow = UIStackView()
        bottomRow.axis = .horizontal
        bottomRow.spacing = 8
        bottomRow.heightAnchor.constraint(equalToConstant: 40).isActive = true

        configureButton(
            globeButton,
            title: "切回输入法",
            systemImage: "globe",
            bg: .tertiarySystemFill,
            fg: .label
        )
        globeButton.addTarget(self, action: #selector(handleSwitchKeyboard(_:for:)), for: .allTouchEvents)

        configureButton(
            backspaceButton,
            title: "",
            systemImage: "delete.left",
            bg: .tertiarySystemFill,
            fg: .label
        )
        backspaceButton.widthAnchor.constraint(equalToConstant: 72).isActive = true
        backspaceButton.addTarget(self, action: #selector(handleBackspaceDown), for: .touchDown)
        backspaceButton.addTarget(self, action: #selector(handleBackspaceUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])

        configureButton(
            returnButton,
            title: "换行",
            systemImage: "return",
            bg: .tertiarySystemFill,
            fg: .label
        )
        returnButton.widthAnchor.constraint(equalToConstant: 86).isActive = true
        returnButton.addTarget(self, action: #selector(handleReturnTap), for: .touchUpInside)

        bottomRow.addArrangedSubview(globeButton)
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

    private func updateGlobeVisibility() {
        // Keep quick switch-back button always available so user can return to Apple keyboard in 1 tap
        globeButton.isHidden = false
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
        guard hasFullAccess else { return }
        let task = urlSession.dataTask(with: Self.bridgeURL) { [weak self] data, _, _ in
            guard let self, let data,
                  let payload = try? JSONDecoder().decode(BridgePayload.self, from: data) else {
                return
            }
            DispatchQueue.main.async {
                self.applyBridgePayload(payload, autoInsertIfFresh: autoInsertIfFresh)
            }
        }
        task.resume()
    }

    private func applyBridgePayload(_ payload: BridgePayload, autoInsertIfFresh: Bool) {
        lastBridgeState = payload.state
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
            statusLabel.text = justInserted ? "🔴 已上屏一段 · 继续聆听中…" : "🔴 正在离线录音中…"
            statusLabel.textColor = .systemRed
            previewLabel.text = justInserted ? payload.text : "说完停顿约 1 秒可自动分段上屏，再按操作按钮结束"
            mainActionButton.configuration?.baseBackgroundColor = .systemRed
        case "transcribing":
            statusLabel.text = "⏳ 本地离线推理中…"
            statusLabel.textColor = .systemOrange
            previewLabel.text = justInserted ? payload.text : "即将自动写入输入框"
            mainActionButton.configuration?.baseBackgroundColor = .systemOrange
        default:
            mainActionButton.configuration?.baseBackgroundColor = .systemBlue
            if justInserted {
                statusLabel.text = "✅ 已自动上屏（\(payload.model.isEmpty ? "LocalVoice" : payload.model)）"
                statusLabel.textColor = .systemGreen
                previewLabel.text = payload.text
            } else if !payload.text.isEmpty {
                statusLabel.text = "按侧边操作按钮直接说话（自动上屏）"
                statusLabel.textColor = .secondaryLabel
                previewLabel.text = "最近：\(payload.text)"
            } else {
                statusLabel.text = "按侧边操作按钮直接说话（自动上屏）"
                statusLabel.textColor = .secondaryLabel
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
        // If user taps the mic button inside keyboard directly, wake LocalVoice via URL scheme
        guard let url = URL(string: "localvoice://record") else { return }
        openHostURL(url)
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
            statusLabel.text = "暂无可插入内容，请按侧边操作按钮说话"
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

    /// Opens main app URL scheme via responder chain without directly referencing UIApplication.shared.
    private func openHostURL(_ url: URL) {
        let selector = NSSelectorFromString("openURL:")
        var responder: UIResponder? = self
        while let r = responder {
            if r.responds(to: selector) {
                _ = r.perform(selector, with: url)
                return
            }
            responder = r.next
        }
    }
}
