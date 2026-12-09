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

/// Tactile concentric full-capsule key button with dynamic Light/Dark glass-friendly elevation.
private final class CapsuleKeyButton: UIButton {
    private let isSecondary: Bool

    init(title: String?, symbol: String?, weight: UIFont.Weight, isSecondary: Bool = false) {
        self.isSecondary = isSecondary
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        if let title {
            setTitle(title, for: .normal)
            titleLabel?.font = .systemFont(ofSize: 16, weight: weight)
        }
        if let symbol {
            let cfg = UIImage.SymbolConfiguration(font: .systemFont(ofSize: 15, weight: weight))
            setImage(UIImage(systemName: symbol, withConfiguration: cfg), for: .normal)
        }

        tintColor = .label
        setTitleColor(.label, for: .normal)
        layer.cornerCurve = .continuous
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOffset = CGSize(width: 0, height: 1)
        layer.shadowRadius = 1.5

        applyAppearance()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: CapsuleKeyButton, _) in
            self.applyAppearance()
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2.0
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(
                withDuration: 0.12,
                delay: 0,
                options: [.allowUserInteraction, .beginFromCurrentState]
            ) {
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.94, y: 0.94) : .identity
                self.alpha = self.isHighlighted ? 0.78 : 1.0
            }
        }
    }

    private func applyAppearance() {
        let isDark = traitCollection.userInterfaceStyle == .dark
        if isSecondary {
            backgroundColor = isDark
                ? UIColor.white.withAlphaComponent(0.11)
                : UIColor.black.withAlphaComponent(0.07)
            layer.shadowOpacity = isDark ? 0.0 : 0.04
            layer.borderWidth = 0.5
            layer.borderColor = (isDark ? UIColor.white.withAlphaComponent(0.10) : UIColor.white.withAlphaComponent(0.45)).cgColor
        } else {
            backgroundColor = isDark
                ? UIColor.white.withAlphaComponent(0.18)
                : UIColor.white.withAlphaComponent(0.84)
            layer.shadowOpacity = isDark ? 0.14 : 0.09
            layer.borderWidth = 0.5
            layer.borderColor = (isDark ? UIColor.white.withAlphaComponent(0.16) : UIColor.white.withAlphaComponent(0.75)).cgColor
        }
    }
}

/// Center-stage floating voice orb: 76pt visual circle with an invisible 140x96pt blind-tap hit zone.
/// Adheres to Apple Liquid Glass layering: uses native UIGlassEffect on iOS 26 SDK and a crisp
/// single-backdrop specular frosted surface on iOS 18 (avoiding double-blur Glass-on-Glass artifacts).
private final class LiquidVoiceOrbButton: UIControl {
    private let pulseLayer = CAShapeLayer()
    private let shadowContainer = UIView()
    private let surfaceContainer = UIView()
    private let tintOverlay = UIView()
    private let sheenLayer = CAGradientLayer()
    private let rimLayer = CAGradientLayer()
    private let rimMaskLayer = CAShapeLayer()
    private let iconView = UIImageView()
    private var glassEffectView: UIVisualEffectView?

    enum VisualMode: Equatable {
        case cold       // Dormant: quiet frosted surface + outline mic
        case ready      // Ready: elevated luminous frosted glass + crisp filled mic
        case recording  // Listening: Apple coral red #FF453A + soft expanding pulse halo
        case busy       // Transcribing: frosted glass + gentle breathing waveform
    }

    private var currentMode: VisualMode = .cold

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupLayers()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: LiquidVoiceOrbButton, _) in
            self.apply(mode: self.currentMode)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Blind-tap ergonomics: 76x76pt visual orb with an expanded 140x96pt touch target.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: -32, dy: -10).contains(point)
    }

    private func setupLayers() {
        backgroundColor = .clear
        isAccessibilityElement = true
        accessibilityTraits = .button

        // Soft outer pulse halo for active recording state
        pulseLayer.fillColor = UIColor(red: 1.0, green: 0.27, blue: 0.23, alpha: 0.22).cgColor
        pulseLayer.opacity = 0
        layer.addSublayer(pulseLayer)

        // Unclipped elevation shadow container
        shadowContainer.isUserInteractionEnabled = false
        shadowContainer.layer.shadowColor = UIColor.black.cgColor
        shadowContainer.layer.shadowOpacity = 0.12
        shadowContainer.layer.shadowRadius = 14
        shadowContainer.layer.shadowOffset = CGSize(width: 0, height: 5)
        addSubview(shadowContainer)

        // Circular clipped surface container
        surfaceContainer.isUserInteractionEnabled = false
        surfaceContainer.clipsToBounds = true
        shadowContainer.addSubview(surfaceContainer)

        // Native iOS 26 Liquid Glass when compiled with Xcode 26+ SDK; on iOS 18/Xcode 16.4 we
        // intentionally keep a clean translucent specular surface above the single chrome backdrop
        // (no stacked UIBlurEffect Glass-on-Glass).
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            let glass = UIGlassEffect(style: .regular)
            glass.isInteractive = true
            let effectView = UIVisualEffectView(effect: glass)
            effectView.isUserInteractionEnabled = false
            surfaceContainer.addSubview(effectView)
            glassEffectView = effectView
        }
        #endif

        tintOverlay.isUserInteractionEnabled = false
        surfaceContainer.addSubview(tintOverlay)

        // Subtle top-down glass sheen
        sheenLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        sheenLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        surfaceContainer.layer.addSublayer(sheenLayer)

        // 1px specular highlight rim around the circular contour
        rimLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        rimLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        rimLayer.mask = rimMaskLayer
        surfaceContainer.layer.addSublayer(rimLayer)

        iconView.isUserInteractionEnabled = false
        iconView.contentMode = .scaleAspectFit
        surfaceContainer.addSubview(iconView)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        shadowContainer.frame = bounds
        surfaceContainer.frame = bounds
        surfaceContainer.layer.cornerRadius = bounds.height / 2.0
        shadowContainer.layer.shadowPath = UIBezierPath(ovalIn: bounds).cgPath

        glassEffectView?.frame = surfaceContainer.bounds
        tintOverlay.frame = surfaceContainer.bounds
        sheenLayer.frame = surfaceContainer.bounds
        rimLayer.frame = surfaceContainer.bounds

        let outer = UIBezierPath(ovalIn: surfaceContainer.bounds)
        let inner = UIBezierPath(ovalIn: surfaceContainer.bounds.insetBy(dx: 1.0, dy: 1.0))
        outer.append(inner.reversing())
        rimMaskLayer.path = outer.cgPath

        iconView.frame = CGRect(
            x: (bounds.width - 30) / 2.0,
            y: (bounds.height - 30) / 2.0,
            width: 30,
            height: 30
        )
        pulseLayer.frame = bounds
        pulseLayer.path = UIBezierPath(ovalIn: bounds.insetBy(dx: -8, dy: -8)).cgPath
    }

    func apply(mode: VisualMode) {
        currentMode = mode
        let isDark = traitCollection.userInterfaceStyle == .dark

        let mediumCfg = UIImage.SymbolConfiguration(pointSize: 25, weight: .medium)
        let regularCfg = UIImage.SymbolConfiguration(pointSize: 25, weight: .regular)

        switch mode {
        case .cold:
            stopPulse()
            stopIconBreath()
            accessibilityLabel = "激活离线语音通道"
            iconView.image = UIImage(systemName: "mic", withConfiguration: regularCfg)
            iconView.tintColor = .secondaryLabel
            tintOverlay.backgroundColor = isDark
                ? UIColor.white.withAlphaComponent(0.08)
                : UIColor.white.withAlphaComponent(0.42)
            sheenLayer.colors = [
                UIColor.white.withAlphaComponent(isDark ? 0.08 : 0.35).cgColor,
                UIColor.clear.cgColor,
            ]
            rimLayer.colors = [
                UIColor.white.withAlphaComponent(isDark ? 0.24 : 0.72).cgColor,
                UIColor.white.withAlphaComponent(isDark ? 0.06 : 0.18).cgColor,
            ]
            shadowContainer.layer.shadowOpacity = isDark ? 0.12 : 0.06
            shadowContainer.layer.shadowRadius = 10
            updateGlassTint(nil)

        case .ready:
            stopPulse()
            stopIconBreath()
            accessibilityLabel = "开始离线语音输入"
            iconView.image = UIImage(systemName: "mic.fill", withConfiguration: mediumCfg)
            iconView.tintColor = isDark ? .white : UIColor(white: 0.10, alpha: 1.0)
            // Luminous frosted Liquid Glass pill floating cleanly over the chrome backdrop
            tintOverlay.backgroundColor = isDark
                ? UIColor.white.withAlphaComponent(0.18)
                : UIColor.white.withAlphaComponent(0.76)
            sheenLayer.colors = [
                UIColor.white.withAlphaComponent(isDark ? 0.18 : 0.55).cgColor,
                UIColor.white.withAlphaComponent(0.0).cgColor,
                UIColor.black.withAlphaComponent(isDark ? 0.08 : 0.03).cgColor,
            ]
            rimLayer.colors = [
                UIColor.white.withAlphaComponent(isDark ? 0.48 : 0.96).cgColor,
                UIColor.white.withAlphaComponent(isDark ? 0.14 : 0.32).cgColor,
                UIColor.black.withAlphaComponent(isDark ? 0.05 : 0.07).cgColor,
            ]
            shadowContainer.layer.shadowOpacity = isDark ? 0.26 : 0.14
            shadowContainer.layer.shadowRadius = 16
            updateGlassTint(isDark ? UIColor.white.withAlphaComponent(0.14) : UIColor.white.withAlphaComponent(0.35))

        case .recording:
            stopIconBreath()
            accessibilityLabel = "停止说话并识别上屏"
            let coralRed = UIColor(red: 1.0, green: 0.27, blue: 0.23, alpha: 1.0)
            iconView.image = UIImage(systemName: "stop.fill", withConfiguration: mediumCfg)
            iconView.tintColor = .white
            tintOverlay.backgroundColor = coralRed.withAlphaComponent(0.88)
            sheenLayer.colors = [
                UIColor.white.withAlphaComponent(0.24).cgColor,
                UIColor.clear.cgColor,
            ]
            rimLayer.colors = [
                UIColor.white.withAlphaComponent(0.55).cgColor,
                UIColor.white.withAlphaComponent(0.12).cgColor,
            ]
            shadowContainer.layer.shadowOpacity = 0.22
            shadowContainer.layer.shadowRadius = 16
            updateGlassTint(coralRed)
            startPulse()

        case .busy:
            stopPulse()
            accessibilityLabel = "正在离线转写"
            iconView.image = UIImage(systemName: "waveform", withConfiguration: mediumCfg)
            iconView.tintColor = .systemOrange
            tintOverlay.backgroundColor = isDark
                ? UIColor.white.withAlphaComponent(0.14)
                : UIColor.white.withAlphaComponent(0.68)
            sheenLayer.colors = [
                UIColor.white.withAlphaComponent(isDark ? 0.14 : 0.45).cgColor,
                UIColor.clear.cgColor,
            ]
            rimLayer.colors = [
                UIColor.white.withAlphaComponent(isDark ? 0.36 : 0.85).cgColor,
                UIColor.systemOrange.withAlphaComponent(0.25).cgColor,
            ]
            shadowContainer.layer.shadowOpacity = isDark ? 0.20 : 0.10
            shadowContainer.layer.shadowRadius = 12
            updateGlassTint(UIColor.systemOrange.withAlphaComponent(0.18))
            startIconBreath()
        }
    }

    private func updateGlassTint(_ tint: UIColor?) {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), let effectView = glassEffectView {
            let glass = UIGlassEffect(style: .regular)
            glass.isInteractive = true
            glass.tintColor = tint
            effectView.effect = glass
        }
        #endif
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(
                withDuration: 0.18,
                delay: 0,
                usingSpringWithDamping: 0.72,
                initialSpringVelocity: 0.5,
                options: [.allowUserInteraction, .beginFromCurrentState]
            ) {
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.93, y: 0.93) : .identity
            }
        }
    }

    private func startPulse() {
        guard pulseLayer.animation(forKey: "pulse") == nil else { return }
        pulseLayer.opacity = 1
        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 0.96
        scale.toValue = 1.20
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.85
        fade.toValue = 0.0
        let group = CAAnimationGroup()
        group.animations = [scale, fade]
        group.duration = 1.25
        group.repeatCount = .infinity
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        pulseLayer.add(group, forKey: "pulse")
    }

    private func stopPulse() {
        pulseLayer.removeAnimation(forKey: "pulse")
        pulseLayer.opacity = 0
    }

    private func startIconBreath() {
        guard iconView.layer.animation(forKey: "breath") == nil else { return }
        let anim = CABasicAnimation(keyPath: "opacity")
        anim.fromValue = 1.0
        anim.toValue = 0.38
        anim.duration = 0.7
        anim.autoreverses = true
        anim.repeatCount = .infinity
        anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        iconView.layer.add(anim, forKey: "breath")
    }

    private func stopIconBreath() {
        iconView.layer.removeAnimation(forKey: "breath")
        iconView.layer.opacity = 1.0
    }
}

/// Ultra-lightweight UIKit Keyboard Extension (<10 MB RAM, zero ML model in extension).
/// Three-layer center-stage Liquid Glass layout with progressive disclosure and concentric capsule keys.
final class KeyboardViewController: UIInputViewController {
    private static let baseURL = "http://127.0.0.1:18923"
    private static let resultReadyNotification = "io.github.fideoj.localvoice.resultReady"
    private static let stateChangedNotification = "io.github.fideoj.localvoice.stateChanged"
    private static let lastInsertedKey = "lv_kb_last_inserted_id_v1"

    private let backdropView = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    private let statusDot = UIView()
    private let statusLabel = UILabel()
    private let insertButton = UIButton(type: .system)
    private let undoButton = UIButton(type: .system)
    private let sleepButton = UIButton(type: .system)

    private let micOrb = LiquidVoiceOrbButton()
    private let hintLabel = UILabel()
    private var globeButton: CapsuleKeyButton?

    private let softHaptic = UIImpactFeedbackGenerator(style: .soft)
    private let lightHaptic = UIImpactFeedbackGenerator(style: .light)

    private var pollTimer: Timer?
    private var currentPollInterval: TimeInterval = 0
    private var backspaceRepeatTimer: Timer?
    private var recordingTimer: Timer?
    private var recordingStartDate: Date?
    private var flashStatusWorkItem: DispatchWorkItem?

    private var lastInsertedText: String = ""
    private var cachedRemoteText: String = ""
    private var isBridgeWarm: Bool = false
    private var lastBridgeState: String = "offline"
    private var isKeyboardVisible: Bool = false
    private var keyboardAppearDate: Date = .distantPast
    private var hasRegisteredDarwin = false
    private var isPollInFlight = false

    private lazy var urlSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 2.0
        cfg.timeoutIntervalForResource = 2.5
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: cfg)
    }()

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        setupUI()
        registerDarwinObservers()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        isKeyboardVisible = true
        keyboardAppearDate = Date()
        globeButton?.isHidden = !needsInputModeSwitchKey
        softHaptic.prepare()
        lightHaptic.prepare()
        // Query state right away; auto-insert waits for the 250ms host focus handshake
        pollBridge(autoInsertIfFresh: false, force: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, self.isKeyboardVisible else { return }
            self.pollBridge(autoInsertIfFresh: true, force: true)
        }
        ensurePolling(interval: 2.5)
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        globeButton?.isHidden = !needsInputModeSwitchKey
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isKeyboardVisible = false
        pollTimer?.invalidate()
        pollTimer = nil
        currentPollInterval = 0
        stopBackspaceRepeat()
        stopRecordingTicker()
        flashStatusWorkItem?.cancel()
        flashStatusWorkItem = nil
    }

    deinit {
        unregisterDarwinObservers()
        pollTimer?.invalidate()
        backspaceRepeatTimer?.invalidate()
        recordingTimer?.invalidate()
    }

    // MARK: - Three-Layer Center-Stage UI

    private func setupUI() {
        view.backgroundColor = .clear

        // Single frosted backdrop: strictly avoid Glass-on-Glass stacking
        backdropView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(backdropView)

        let root = UIView()
        root.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(root)

        // 1. Top bar (32pt, borderless, progressive disclosure icons)
        let topBar = UIView()
        topBar.translatesAutoresizingMaskIntoConstraints = false

        statusDot.translatesAutoresizingMaskIntoConstraints = false
        statusDot.layer.cornerRadius = 3
        statusDot.backgroundColor = .tertiaryLabel

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        statusLabel.textColor = .secondaryLabel
        statusLabel.text = hasFullAccess ? "待激活" : "需开启完全访问"

        let actionIcons = UIStackView(arrangedSubviews: [insertButton, undoButton, sleepButton])
        actionIcons.translatesAutoresizingMaskIntoConstraints = false
        actionIcons.axis = .horizontal
        actionIcons.spacing = 6

        configureTopIconButton(
            insertButton,
            symbol: "text.insert",
            tint: .label,
            accessibilityLabel: "插入最近识别文本",
            action: #selector(handleFallbackInsert)
        )
        configureTopIconButton(
            undoButton,
            symbol: "arrow.uturn.backward",
            tint: .label,
            accessibilityLabel: "撤回上一句",
            action: #selector(handleUndoLast)
        )
        configureTopIconButton(
            sleepButton,
            symbol: "moon.fill",
            tint: .secondaryLabel,
            accessibilityLabel: "休眠离线语音通道",
            action: #selector(handleSleepChannel)
        )
        insertButton.isHidden = true
        undoButton.isHidden = true
        sleepButton.isHidden = true

        topBar.addSubview(statusDot)
        topBar.addSubview(statusLabel)
        topBar.addSubview(actionIcons)

        // 2. Center stage (76pt visual orb at ~54% vertical thumb sweet spot + 140x96pt hit zone)
        let centerStage = UIView()
        centerStage.translatesAutoresizingMaskIntoConstraints = false

        micOrb.translatesAutoresizingMaskIntoConstraints = false
        micOrb.addTarget(self, action: #selector(handleMainActionTap), for: .touchUpInside)
        micOrb.apply(mode: .cold)

        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        hintLabel.font = .systemFont(ofSize: 11, weight: .regular)
        hintLabel.textColor = .tertiaryLabel
        hintLabel.textAlignment = .center
        hintLabel.text = hasFullAccess ? "轻点激活" : "请在键盘设置开启允许完全访问"

        centerStage.addSubview(micOrb)
        centerStage.addSubview(hintLabel)

        // 3. Bottom bar (40pt concentric full-capsule utility row)
        let bottomRow = UIStackView()
        bottomRow.translatesAutoresizingMaskIntoConstraints = false
        bottomRow.axis = .horizontal
        bottomRow.spacing = 6
        bottomRow.distribution = .fill

        let globeBtn = CapsuleKeyButton(title: nil, symbol: "globe", weight: .medium, isSecondary: true)
        globeBtn.accessibilityLabel = "切换输入法"
        globeBtn.addTarget(self, action: #selector(handleSwitchKeyboard(_:for:)), for: .allTouchEvents)
        globeBtn.isHidden = !needsInputModeSwitchKey
        globeButton = globeBtn

        let commaBtn = makeCapsuleKey(title: "，", symbol: nil, weight: .regular) { [weak self] in
            self?.insertCharacter("，")
        }
        let periodBtn = makeCapsuleKey(title: "。", symbol: nil, weight: .regular) { [weak self] in
            self?.insertCharacter("。")
        }
        let questionBtn = makeCapsuleKey(title: "？", symbol: nil, weight: .regular) { [weak self] in
            self?.insertCharacter("？")
        }
        let spaceBtn = makeCapsuleKey(title: nil, symbol: "space", weight: .regular) { [weak self] in
            self?.insertCharacter(" ")
        }
        spaceBtn.accessibilityLabel = "空格"
        spaceBtn.setContentHuggingPriority(.defaultLow, for: .horizontal)
        spaceBtn.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let deleteBtn = makeCapsuleKey(title: nil, symbol: "delete.left", weight: .medium, isSecondary: true) { [weak self] in
            self?.handleBackspaceTap()
        }
        deleteBtn.accessibilityLabel = "退格"
        let longDelete = UILongPressGestureRecognizer(target: self, action: #selector(handleBackspaceLongPress(_:)))
        longDelete.minimumPressDuration = 0.35
        deleteBtn.addGestureRecognizer(longDelete)

        let returnBtn = makeCapsuleKey(title: nil, symbol: "return", weight: .medium, isSecondary: true) { [weak self] in
            self?.insertCharacter("\n")
        }
        returnBtn.accessibilityLabel = "换行"

        [globeBtn, commaBtn, periodBtn, questionBtn, spaceBtn, deleteBtn, returnBtn].forEach {
            bottomRow.addArrangedSubview($0)
        }

        root.addSubview(topBar)
        root.addSubview(centerStage)
        root.addSubview(bottomRow)

        let rootHeight = root.heightAnchor.constraint(equalToConstant: 214)
        rootHeight.priority = UILayoutPriority(999)

        NSLayoutConstraint.activate([
            backdropView.topAnchor.constraint(equalTo: view.topAnchor),
            backdropView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            backdropView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backdropView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            root.topAnchor.constraint(equalTo: view.topAnchor, constant: 6),
            root.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -6),
            root.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
            root.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),
            rootHeight,

            // Top bar
            topBar.topAnchor.constraint(equalTo: root.topAnchor),
            topBar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 4),
            topBar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -4),
            topBar.heightAnchor.constraint(equalToConstant: 32),

            statusDot.leadingAnchor.constraint(equalTo: topBar.leadingAnchor),
            statusDot.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            statusDot.widthAnchor.constraint(equalToConstant: 6),
            statusDot.heightAnchor.constraint(equalToConstant: 6),

            statusLabel.leadingAnchor.constraint(equalTo: statusDot.trailingAnchor, constant: 6),
            statusLabel.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: actionIcons.leadingAnchor, constant: -8),

            actionIcons.trailingAnchor.constraint(equalTo: topBar.trailingAnchor),
            actionIcons.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),

            // Center stage
            centerStage.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            centerStage.bottomAnchor.constraint(equalTo: bottomRow.topAnchor),
            centerStage.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            centerStage.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            micOrb.centerXAnchor.constraint(equalTo: centerStage.centerXAnchor),
            micOrb.centerYAnchor.constraint(equalTo: centerStage.centerYAnchor, constant: 4),
            micOrb.widthAnchor.constraint(equalToConstant: 76),
            micOrb.heightAnchor.constraint(equalToConstant: 76),

            hintLabel.topAnchor.constraint(equalTo: micOrb.bottomAnchor, constant: 6),
            hintLabel.centerXAnchor.constraint(equalTo: centerStage.centerXAnchor),

            // Bottom capsule row
            bottomRow.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            bottomRow.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bottomRow.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bottomRow.heightAnchor.constraint(equalToConstant: 40),

            globeBtn.widthAnchor.constraint(equalToConstant: 42),
            commaBtn.widthAnchor.constraint(equalToConstant: 42),
            periodBtn.widthAnchor.constraint(equalToConstant: 42),
            questionBtn.widthAnchor.constraint(equalToConstant: 42),
            deleteBtn.widthAnchor.constraint(equalToConstant: 52),
            returnBtn.widthAnchor.constraint(equalToConstant: 56),
        ])
    }

    private func configureTopIconButton(
        _ button: UIButton,
        symbol: String,
        tint: UIColor,
        accessibilityLabel: String,
        action: Selector
    ) {
        button.translatesAutoresizingMaskIntoConstraints = false
        let cfg = UIImage.SymbolConfiguration(pointSize: 12.5, weight: .semibold)
        button.setImage(UIImage(systemName: symbol, withConfiguration: cfg), for: .normal)
        button.tintColor = tint
        button.accessibilityLabel = accessibilityLabel
        button.backgroundColor = UIColor.label.withAlphaComponent(0.06)
        button.layer.cornerRadius = 14
        button.layer.cornerCurve = .continuous
        button.addTarget(self, action: action, for: .touchUpInside)
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 28),
            button.heightAnchor.constraint(equalToConstant: 28),
        ])
    }

    private func makeCapsuleKey(
        title: String?,
        symbol: String?,
        weight: UIFont.Weight,
        isSecondary: Bool = false,
        handler: @escaping () -> Void
    ) -> CapsuleKeyButton {
        let button = CapsuleKeyButton(title: title, symbol: symbol, weight: weight, isSecondary: isSecondary)
        button.addAction(UIAction { [weak self] _ in
            self?.lightHaptic.impactOccurred(intensity: 0.45)
            handler()
        }, for: .touchUpInside)
        return button
    }

    // MARK: - Darwin Notifications & Polling

    private func registerDarwinObservers() {
        guard !hasRegisteredDarwin else { return }
        hasRegisteredDarwin = true
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let observer = Unmanaged.passUnretained(self).toOpaque()
        let callback: CFNotificationCallback = { _, observerPtr, name, _, _ in
            guard let observerPtr else { return }
            let vc = Unmanaged<KeyboardViewController>.fromOpaque(observerPtr).takeUnretainedValue()
            let eventName = (name?.rawValue as String?) ?? ""
            DispatchQueue.main.async {
                vc.handleDarwinEvent(eventName)
            }
        }
        for name in [Self.resultReadyNotification, Self.stateChangedNotification] {
            CFNotificationCenterAddObserver(
                center,
                observer,
                callback,
                name as CFString,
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
        guard isKeyboardVisible else { return }
        if name == Self.resultReadyNotification {
            pollBridge(autoInsertIfFresh: true, force: true)
        } else {
            pollBridge(autoInsertIfFresh: false, force: true)
        }
    }

    private func ensurePolling(interval: TimeInterval) {
        guard isKeyboardVisible else { return }
        if let existing = pollTimer, existing.isValid, abs(currentPollInterval - interval) < 0.05 {
            return
        }
        pollTimer?.invalidate()
        currentPollInterval = interval
        pollTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.pollBridge(autoInsertIfFresh: true, force: false)
        }
    }

    private func pollBridge(autoInsertIfFresh: Bool, force: Bool) {
        guard hasFullAccess, let url = URL(string: "\(Self.baseURL)/latest") else { return }
        if isPollInFlight && !force { return }
        isPollInFlight = true
        let task = urlSession.dataTask(with: url) { [weak self] data, _, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isPollInFlight = false
                if let data, let payload = try? JSONDecoder().decode(BridgePayload.self, from: data) {
                    self.applyBridgePayload(payload, autoInsertIfFresh: autoInsertIfFresh)
                } else if error != nil {
                    self.showColdState()
                }
            }
        }
        task.resume()
    }

    private func applyBridgePayload(_ payload: BridgePayload, autoInsertIfFresh: Bool) {
        lastBridgeState = payload.state
        if !payload.text.isEmpty {
            cachedRemoteText = payload.text
            insertButton.isHidden = false
        }

        var justInserted = false
        if isKeyboardVisible, autoInsertIfFresh, !payload.id.isEmpty, !payload.text.isEmpty {
            let lastId = UserDefaults.standard.string(forKey: Self.lastInsertedKey) ?? ""
            let age = Date().timeIntervalSince1970 - payload.ts
            if payload.id != lastId, age < 120.0 {
                UserDefaults.standard.set(payload.id, forKey: Self.lastInsertedKey)
                scheduleVerifiedInsert(payload.text)
                justInserted = true
            }
        }

        let warm = (payload.warm ?? false)
            || payload.state == "standby"
            || payload.state == "recording"
            || payload.state == "transcribing"
        isBridgeWarm = warm
        sleepButton.isHidden = !warm

        switch payload.state {
        case "recording":
            flashStatusWorkItem?.cancel()
            micOrb.apply(mode: .recording)
            startRecordingTicker()
            hintLabel.text = "再点结束"
            ensurePolling(interval: 0.35)

        case "transcribing":
            flashStatusWorkItem?.cancel()
            stopRecordingTicker()
            micOrb.apply(mode: .busy)
            setStatus(dot: .systemOrange, text: "识别中", textColor: .systemOrange)
            hintLabel.text = "离线转写中"
            ensurePolling(interval: 0.35)

        default:
            stopRecordingTicker()
            if warm {
                micOrb.apply(mode: .ready)
                hintLabel.text = "轻点说话"
                if justInserted {
                    flashTemporaryStatus(dot: .systemGreen, text: "已上屏", textColor: .systemGreen)
                } else if flashStatusWorkItem == nil {
                    setStatus(dot: .systemGreen, text: "就绪", textColor: .secondaryLabel)
                }
            } else {
                micOrb.apply(mode: .cold)
                hintLabel.text = hasFullAccess ? "轻点激活" : "请在键盘设置开启允许完全访问"
                if justInserted {
                    flashTemporaryStatus(dot: .systemGreen, text: "已上屏", textColor: .systemGreen)
                } else if flashStatusWorkItem == nil {
                    setStatus(dot: .tertiaryLabel, text: "待激活", textColor: .secondaryLabel)
                }
            }
            ensurePolling(interval: 2.5)
        }
    }

    private func showColdState() {
        stopRecordingTicker()
        isBridgeWarm = false
        lastBridgeState = "offline"
        micOrb.apply(mode: .cold)
        if flashStatusWorkItem == nil {
            setStatus(dot: .tertiaryLabel, text: hasFullAccess ? "待激活" : "需开启完全访问", textColor: .secondaryLabel)
        }
        hintLabel.text = hasFullAccess ? "轻点激活" : "请在键盘设置开启允许完全访问"
        sleepButton.isHidden = true
        ensurePolling(interval: 3.0)
    }

    private func setStatus(dot: UIColor, text: String, textColor: UIColor) {
        statusDot.backgroundColor = dot
        statusLabel.text = text
        statusLabel.textColor = textColor
    }

    private func flashTemporaryStatus(dot: UIColor, text: String, textColor: UIColor, duration: TimeInterval = 1.5) {
        flashStatusWorkItem?.cancel()
        setStatus(dot: dot, text: text, textColor: textColor)
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.flashStatusWorkItem = nil
            if self.lastBridgeState != "recording" && self.lastBridgeState != "transcribing" {
                if self.isBridgeWarm {
                    self.setStatus(dot: .systemGreen, text: "就绪", textColor: .secondaryLabel)
                } else {
                    self.setStatus(dot: .tertiaryLabel, text: "待激活", textColor: .secondaryLabel)
                }
            }
        }
        flashStatusWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    private func startRecordingTicker() {
        if recordingStartDate == nil {
            recordingStartDate = Date()
        }
        guard recordingTimer == nil else { return }
        updateRecordingLabel()
        recordingTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.updateRecordingLabel()
        }
    }

    private func updateRecordingLabel() {
        let elapsed = max(0, Int(Date().timeIntervalSince(recordingStartDate ?? Date())))
        let text = String(format: "聆听 %d:%02d", elapsed / 60, elapsed % 60)
        setStatus(dot: UIColor(red: 1.0, green: 0.27, blue: 0.23, alpha: 1.0), text: text, textColor: .label)
    }

    private func stopRecordingTicker() {
        recordingTimer?.invalidate()
        recordingTimer = nil
        recordingStartDate = nil
    }

    // MARK: - Verified Auto-Insert

    private func scheduleVerifiedInsert(_ text: String) {
        let elapsedSinceAppear = Date().timeIntervalSince(keyboardAppearDate)
        let delay = max(0.0, 0.25 - elapsedSinceAppear)
        if delay <= 0.01 {
            insertTextReliably(text)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.isKeyboardVisible else { return }
                self.insertTextReliably(text)
            }
        }
    }

    /// Inserts text and verifies via documentContextBeforeInput in case a host app dropped an early-focus insert.
    /// Safely skips retry when the host field does not expose context readback (prevents duplicate insertion).
    private func insertTextReliably(_ text: String) {
        guard !text.isEmpty else { return }
        let before = textDocumentProxy.documentContextBeforeInput
        textDocumentProxy.insertText(text)
        lastInsertedText = text
        undoButton.isHidden = false
        softHaptic.impactOccurred(intensity: 0.7)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { [weak self] in
            guard let self, self.isKeyboardVisible else { return }
            guard let after = self.textDocumentProxy.documentContextBeforeInput else { return }
            let tailCheck = String(text.suffix(min(6, text.count)))
            if after == before && !after.hasSuffix(tailCheck) {
                self.textDocumentProxy.insertText(text)
            }
        }
    }

    private func insertCharacter(_ text: String) {
        guard !text.isEmpty else { return }
        textDocumentProxy.insertText(text)
    }

    private func insertTranscriptAndRemember(_ text: String) {
        guard !text.isEmpty else { return }
        textDocumentProxy.insertText(text)
        lastInsertedText = text
        undoButton.isHidden = false
        softHaptic.impactOccurred(intensity: 0.7)
    }

    // MARK: - Actions

    @objc private func handleMainActionTap() {
        softHaptic.impactOccurred()
        if isBridgeWarm {
            setStatus(
                dot: .systemOrange,
                text: lastBridgeState == "recording" ? "识别中" : "启动中",
                textColor: .systemOrange
            )
            sendBridgeCommand("/toggle", fallbackToWakeApp: true)
        } else if let wake = makeWarmupURL() {
            setStatus(dot: .systemBlue, text: "激活中", textColor: .systemBlue)
            let opened = openHostURL(wake)
            if !opened {
                setStatus(dot: .systemOrange, text: "请点开 App 预热", textColor: .systemOrange)
            }
        }
    }

    @objc private func handleSleepChannel() {
        lightHaptic.impactOccurred()
        isBridgeWarm = false
        lastBridgeState = "idle"
        sleepButton.isHidden = true
        micOrb.apply(mode: .cold)
        hintLabel.text = hasFullAccess ? "轻点激活" : "请在键盘设置开启允许完全访问"
        sendBridgeCommand("/sleep", fallbackToWakeApp: false)
        flashTemporaryStatus(dot: .tertiaryLabel, text: "已休眠", textColor: .secondaryLabel)
    }

    @objc private func handleFallbackInsert() {
        lightHaptic.impactOccurred()
        if !cachedRemoteText.isEmpty {
            insertTranscriptAndRemember(cachedRemoteText)
            flashTemporaryStatus(dot: .systemGreen, text: "已插入", textColor: .systemGreen)
            return
        }
        if hasFullAccess, let clip = UIPasteboard.general.string, !clip.isEmpty {
            insertTranscriptAndRemember(clip)
            flashTemporaryStatus(dot: .systemGreen, text: "已粘贴", textColor: .systemGreen)
        } else {
            pollBridge(autoInsertIfFresh: true, force: true)
        }
    }

    @objc private func handleUndoLast() {
        guard !lastInsertedText.isEmpty else { return }
        lightHaptic.impactOccurred()
        for _ in 0..<lastInsertedText.count {
            textDocumentProxy.deleteBackward()
        }
        lastInsertedText = ""
        undoButton.isHidden = true
        flashTemporaryStatus(dot: isBridgeWarm ? .systemGreen : .tertiaryLabel, text: "已撤回", textColor: .secondaryLabel)
    }

    @objc private func handleSwitchKeyboard(_ sender: UIButton, for event: UIEvent) {
        if needsInputModeSwitchKey {
            handleInputModeList(from: sender, with: event)
        } else if event.allTouches?.first?.phase == .ended {
            lightHaptic.impactOccurred()
            advanceToNextInputMode()
        }
    }

    private func handleBackspaceTap() {
        textDocumentProxy.deleteBackward()
    }

    @objc private func handleBackspaceLongPress(_ gesture: UILongPressGestureRecognizer) {
        switch gesture.state {
        case .began:
            lightHaptic.impactOccurred(intensity: 0.4)
            textDocumentProxy.deleteBackward()
            backspaceRepeatTimer?.invalidate()
            backspaceRepeatTimer = Timer.scheduledTimer(withTimeInterval: 0.085, repeats: true) { [weak self] _ in
                self?.textDocumentProxy.deleteBackward()
            }
        case .ended, .cancelled, .failed:
            stopBackspaceRepeat()
        default:
            break
        }
    }

    private func stopBackspaceRepeat() {
        backspaceRepeatTimer?.invalidate()
        backspaceRepeatTimer = nil
    }

    // MARK: - Bridge Helpers

    private func makeWarmupURL() -> URL? {
        var comps = URLComponents()
        comps.scheme = "localvoice"
        comps.host = "warmup"
        if let hostBundle = LVKeyboardHostBundleIdentifier(self), !hostBundle.isEmpty {
            comps.queryItems = [URLQueryItem(name: "from", value: hostBundle)]
        }
        return comps.url
    }

    private func sendBridgeCommand(_ path: String, fallbackToWakeApp: Bool) {
        guard hasFullAccess, let url = URL(string: "\(Self.baseURL)\(path)") else {
            if fallbackToWakeApp, let wake = makeWarmupURL() {
                _ = openHostURL(wake)
            }
            return
        }
        urlSession.dataTask(with: url) { [weak self] data, _, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let data, let payload = try? JSONDecoder().decode(BridgePayload.self, from: data) {
                    let isAlive = (payload.warm ?? false)
                        || payload.state == "recording"
                        || payload.state == "standby"
                        || payload.state == "transcribing"
                    if isAlive || !fallbackToWakeApp {
                        if path == "/sleep" {
                            self.ensurePolling(interval: 2.5)
                        } else {
                            self.ensurePolling(interval: 0.35)
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { [weak self] in
                            self?.pollBridge(autoInsertIfFresh: true, force: true)
                        }
                    } else if fallbackToWakeApp, let wake = self.makeWarmupURL() {
                        _ = self.openHostURL(wake)
                    }
                } else if error != nil, fallbackToWakeApp, let wake = self.makeWarmupURL() {
                    _ = self.openHostURL(wake)
                }
            }
        }.resume()
    }

    /// ARM64e PAC-safe host app wake via Objective-C objc_msgSend helper (zero IMP unsafeBitCast).
    @discardableResult
    private func openHostURL(_ url: URL) -> Bool {
        let dispatched = LVKeyboardOpenURL(self, url) { [weak self] success in
            if !success {
                DispatchQueue.main.async {
                    self?.setStatus(dot: .systemOrange, text: "请点开 App 预热", textColor: .systemOrange)
                }
            }
        }
        if !dispatched {
            extensionContext?.open(url, completionHandler: nil)
        }
        return dispatched
    }
}
