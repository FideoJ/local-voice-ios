import SwiftUI
import UIKit

struct ContentView: View {
    @EnvironmentObject private var controller: VoiceController
    @EnvironmentObject private var modelManager: ModelManager
    @EnvironmentObject private var hotwordStore: HotwordStore
    @EnvironmentObject private var logger: AppLogger

    @Environment(\.colorScheme) private var colorScheme

    @State private var showHotwords = false
    @State private var showLogs = false
    @State private var isPressingHoldButton = false
    @State private var isCancellingHold = false
    @FocusState private var isEditorFocused: Bool

    var body: some View {
        NavigationStack {
            ZStack {
                LiquidCanvasBackground()

                ScrollView {
                    VStack(spacing: 14) {
                        statusOrModelSection
                        transcriptCard
                        historySection
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 24)
                }
                .scrollDismissesKeyboard(.interactively)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if !isEditorFocused {
                        floatingVoiceStage
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showLogs = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("设置与诊断")
                }

                ToolbarItem(placement: .principal) {
                    modelSelectorPill
                }

                ToolbarItem(placement: .topBarTrailing) {
                    if isEditorFocused {
                        Button("完成") {
                            isEditorFocused = false
                        }
                        .fontWeight(.semibold)
                    } else {
                        Button {
                            showHotwords = true
                        } label: {
                            Image(systemName: "text.badge.checkmark")
                        }
                        .accessibilityLabel("热词与术语纠错")
                    }
                }
            }
            .overlay(alignment: .top) {
                if let toast = controller.toastMessage {
                    Text(toast)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .liquidGlassSurface(in: Capsule(), shadowRadius: 12)
                        .padding(.top, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.86), value: controller.toastMessage)
            .animation(.spring(response: 0.3, dampingFraction: 0.88), value: isEditorFocused)
            .sheet(isPresented: $showHotwords) {
                HotwordsView()
                    .environmentObject(hotwordStore)
                    .environmentObject(modelManager)
            }
            .sheet(isPresented: $showLogs) {
                LogsView()
                    .environmentObject(logger)
                    .environmentObject(controller)
                    .environmentObject(modelManager)
            }
        }
        .overlay {
            if controller.showWarmupOverlay {
                WarmupGlassOverlay(isPresented: $controller.showWarmupOverlay)
            }
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.86), value: controller.showWarmupOverlay)
    }

    // MARK: - Top Model Selector

    private var modelSelectorPill: some View {
        Menu {
            ForEach(ASRModelOption.allCases) { option in
                Button {
                    Task { await controller.selectModel(option) }
                } label: {
                    let installed = modelManager.isInstalled(option)
                    let suffix = installed ? "已下载" : option.approxSizeLabel
                    Label(
                        "\(option.displayName) · \(suffix)",
                        systemImage: option == modelManager.selectedModel ? "checkmark" : "circle"
                    )
                }
            }
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(topStatusDotColor)
                    .frame(width: 6, height: 6)
                Text(modelManager.selectedModel.displayName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(
                Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05),
                in: Capsule()
            )
        }
        .disabled(isRecording || isBusy)
    }

    // MARK: - Channel Status / Model Download Section

    @ViewBuilder
    private var statusOrModelSection: some View {
        switch modelManager.state {
        case .ready:
            readyChannelBar

        case .notDownloaded, .failed:
            modelDownloadCard

        case .downloading(let progress, let detail):
            modelDownloadingCard(progress: progress, detail: detail)
        }
    }

    private var readyChannelBar: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(controller.isChannelWarm ? LiquidGlassTheme.readyGreen : Color(.tertiaryLabel))
                .frame(width: 7, height: 7)

            VStack(alignment: .leading, spacing: 1) {
                Text(controller.isChannelWarm ? "键盘语音通道已就绪" : "本地离线就绪")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.primary)

                Text(readyMetaSubtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            if controller.isChannelWarm {
                Button {
                    triggerLightHaptic()
                    controller.stopKeepAliveSession()
                } label: {
                    Label("休眠", systemImage: "moon.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    triggerLightHaptic()
                    Task { await controller.activateWarmChannel() }
                } label: {
                    Label("预热通道", systemImage: "bolt.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(Color.primary.opacity(0.08), in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isRecording || isBusy)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .cleanContentCard(cornerRadius: 18)
    }

    private var readyMetaSubtitle: String {
        var parts: [String] = []
        if modelManager.selectedModel.supportsNativeHotwords {
            parts.append("热词 \(hotwordStore.promptHotwords.count)")
        } else {
            parts.append("轻量模式")
        }
        if modelManager.isModelInstalled, !modelManager.installedSizeText.isEmpty {
            parts.append(modelManager.installedSizeText)
        }
        parts.append("100% 离线")
        return parts.joined(separator: " · ")
    }

    private var modelDownloadCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.primary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("下载 \(modelManager.selectedModel.displayName)")
                        .font(.subheadline.weight(.semibold))
                    Text(modelManager.selectedModel.badge)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(modelManager.selectedModel.approxSizeLabel)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Text(modelManager.selectedModel.summary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if case .failed(let msg) = modelManager.state {
                Text("下载失败：\(msg)")
                    .font(.caption)
                    .foregroundStyle(LiquidGlassTheme.coralRed)
            }

            Picker("下载源", selection: $modelManager.selectedMirror) {
                ForEach(ModelMirror.allCases) { mirror in
                    Text(mirror.label).tag(mirror)
                }
            }
            .pickerStyle(.segmented)

            Button {
                triggerLightHaptic()
                Task {
                    await modelManager.downloadSelectedModel()
                    await controller.warmUpIfReady()
                }
            } label: {
                Text("开始下载")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(
                        colorScheme == .dark ? Color.white : Color(white: 0.11),
                        in: Capsule()
                    )
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .cleanContentCard()
    }

    private func modelDownloadingCard(progress: Double, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(detail)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Spacer()
                Text("\(Int(progress * 100))%")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            ProgressView(value: progress)
                .tint(.primary)

            HStack {
                Text("支持按文件续传 · 完成后永久离线")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("取消", role: .destructive) {
                    modelManager.cancelDownload()
                }
                .font(.caption.weight(.medium))
            }
        }
        .padding(16)
        .cleanContentCard()
    }

    // MARK: - Transcript Result Card

    private var transcriptCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("转写")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)

                if !controller.latestText.isEmpty {
                    Text("\(controller.latestText.count) 字")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }

                Spacer()

                Button {
                    triggerLightHaptic()
                    controller.appendMode.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: controller.appendMode ? "plus.circle.fill" : "plus.circle")
                            .font(.caption)
                        Text("追加")
                            .font(.caption.weight(.medium))
                    }
                    .foregroundStyle(controller.appendMode ? Color.primary : Color.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        controller.appendMode
                            ? Color.primary.opacity(colorScheme == .dark ? 0.18 : 0.11)
                            : Color.primary.opacity(0.05),
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)

                if !controller.latestText.isEmpty {
                    Button {
                        triggerLightHaptic()
                        controller.clearLatestText()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 26, height: 26)
                            .background(Color.primary.opacity(0.06), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清空文本")

                    Button {
                        triggerLightHaptic()
                        controller.copyText(controller.latestText)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 11, weight: .semibold))
                            Text("复制")
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(
                            colorScheme == .dark ? Color.white : Color(white: 0.11),
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            ZStack(alignment: .topLeading) {
                TextEditor(text: $controller.latestText)
                    .font(.body)
                    .lineSpacing(4)
                    .focused($isEditorFocused)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 96, maxHeight: 168)

                if controller.latestText.isEmpty {
                    Text(controller.holdToTalkMode ? "按住下方圆钮开始说话…" : "轻点下方圆钮开始说话…")
                        .font(.body)
                        .foregroundStyle(.tertiary)
                        .padding(.top, 8)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
            }

            if case .error(let msg) = controller.status {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.caption)
                    Text(msg)
                        .font(.caption)
                        .lineLimit(2)
                }
                .foregroundStyle(LiquidGlassTheme.coralRed)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    LiquidGlassTheme.coralRed.opacity(0.10),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
            }

            let quickApps = controller.installedQuickReturnApps
            if (!controller.latestText.isEmpty || controller.isChannelWarm) && !quickApps.isEmpty {
                Divider()
                    .opacity(0.45)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Text(controller.latestText.isEmpty ? "返回" : "复制并返回")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.tertiary)

                        ForEach(quickApps) { app in
                            Button {
                                triggerLightHaptic()
                                controller.openQuickReturnApp(app, copyLatestFirst: !controller.latestText.isEmpty)
                            } label: {
                                Label(app.title, systemImage: app.icon)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Color.primary.opacity(0.06), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(16)
        .cleanContentCard()
    }

    // MARK: - History Section

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("最近记录")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)

                if !controller.history.isEmpty {
                    Text("\(controller.history.count)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }

                Spacer()

                if !controller.history.isEmpty {
                    Button("清空") {
                        triggerLightHaptic()
                        controller.clearHistory()
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 4)

            if controller.history.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "waveform")
                        .font(.title3)
                        .foregroundStyle(.quaternary)
                    Text("转写记录会保存在这里")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 34)
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(controller.history) { item in
                        historyRowCard(item)
                    }
                }
            }
        }
    }

    private func historyRowCard(_ item: TranscriptEntry) -> some View {
        Button {
            triggerLightHaptic()
            controller.copyText(item.text)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 10) {
                    Text(item.text)
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Image(systemName: "doc.on.doc")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .padding(.top, 2)
                }

                HStack(spacing: 6) {
                    if let m = item.modelName {
                        Text(m)
                        Text("·")
                    }
                    Text(item.timestamp, style: .time)
                    Text("·")
                    Text(String(format: "%.1fs", item.durationSec))
                    Text("·")
                    Text("\(item.inferenceMs)ms")
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .cleanContentCard(cornerRadius: 18)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                controller.copyText(item.text)
            } label: {
                Label("复制文本", systemImage: "doc.on.doc")
            }
            Button {
                controller.latestText = item.text
            } label: {
                Label("填入编辑区", systemImage: "square.and.pencil")
            }
        }
    }

    // MARK: - Floating Liquid Glass Voice Stage

    private var floatingVoiceStage: some View {
        VStack(spacing: 12) {
            stageStatusHeader

            LiquidGlassGroup(spacing: 26) {
                HStack(spacing: 28) {
                    leftStageControl
                    centerMicOrb
                    rightStageControl
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity)
        .background(
            LinearGradient(
                stops: [
                    .init(color: Color(.systemGroupedBackground).opacity(0.0), location: 0.0),
                    .init(color: Color(.systemGroupedBackground).opacity(0.76), location: 0.34),
                    .init(color: Color(.systemGroupedBackground).opacity(0.95), location: 1.0),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea(edges: .bottom)
        )
    }

    @ViewBuilder
    private var stageStatusHeader: some View {
        VStack(spacing: 6) {
            if isRecording {
                HStack(spacing: 3) {
                    ForEach(Array(controller.waveformBars.enumerated()), id: \.offset) { _, bar in
                        Capsule()
                            .fill(isCancellingHold ? Color.secondary.opacity(0.5) : LiquidGlassTheme.coralRed.opacity(0.9))
                            .frame(width: 3.5, height: max(4, CGFloat(bar) * 26))
                    }
                }
                .frame(height: 26)
                .animation(.easeOut(duration: 0.08), value: controller.waveformBars)

                if controller.autoStopOnSilence && controller.silenceProgress > 0.05 {
                    ProgressView(value: controller.silenceProgress)
                        .tint(LiquidGlassTheme.coralRed.opacity(0.75))
                        .frame(maxWidth: 140)
                }
            }

            Text(stageSubtitle)
                .font(.caption.weight(.medium).monospacedDigit())
                .foregroundStyle(isCancellingHold ? LiquidGlassTheme.coralRed : Color.secondary)
                .contentTransition(.numericText())
        }
        .frame(minHeight: 20)
    }

    @ViewBuilder
    private var leftStageControl: some View {
        if isRecording && !controller.holdToTalkMode {
            stageSideButton(
                symbol: "xmark",
                label: "取消",
                isActive: false,
                tint: LiquidGlassTheme.coralRed,
                iconColor: LiquidGlassTheme.coralRed
            ) {
                triggerLightHaptic()
                controller.cancelRecording()
            }
        } else {
            stageSideButton(
                symbol: controller.holdToTalkMode ? "hand.point.up.left.fill" : "hand.tap",
                label: controller.holdToTalkMode ? "按住" : "点按",
                isActive: controller.holdToTalkMode,
                tint: nil,
                iconColor: .primary
            ) {
                triggerLightHaptic()
                controller.holdToTalkMode.toggle()
            }
            .disabled(isRecording || isBusy)
            .opacity((isRecording || isBusy) ? 0.42 : 1.0)
        }
    }

    private var rightStageControl: some View {
        stageSideButton(
            symbol: controller.autoStopOnSilence ? "waveform.badge.minus" : "waveform",
            label: "静音停",
            isActive: controller.autoStopOnSilence,
            tint: controller.autoStopOnSilence ? LiquidGlassTheme.readyGreen : nil,
            iconColor: controller.autoStopOnSilence ? LiquidGlassTheme.readyGreen : .secondary
        ) {
            triggerLightHaptic()
            controller.autoStopOnSilence.toggle()
        }
        .disabled(isRecording || isBusy)
        .opacity((isRecording || isBusy) ? 0.42 : 1.0)
    }

    private func stageSideButton(
        symbol: String,
        label: String,
        isActive: Bool,
        tint: Color?,
        iconColor: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(iconColor)
                    .frame(
                        width: LiquidGlassTheme.sideControlSize,
                        height: LiquidGlassTheme.sideControlSize
                    )
                    .liquidGlassSurface(
                        in: Circle(),
                        tint: tint,
                        interactive: true,
                        shadowRadius: 8
                    )

                Text(label)
                    .font(.system(size: 10, weight: isActive ? .semibold : .regular))
                    .foregroundStyle(isActive ? Color.primary : Color.secondary)
            }
        }
        .buttonStyle(OrbPressButtonStyle())
    }

    @ViewBuilder
    private var centerMicOrb: some View {
        if controller.holdToTalkMode {
            holdToTalkOrb
        } else {
            tapToggleOrb
        }
    }

    private var tapToggleOrb: some View {
        Button {
            isEditorFocused = false
            triggerSoftHaptic()
            Task {
                await controller.toggleRecording()
            }
        } label: {
            micOrbVisual
        }
        .buttonStyle(OrbPressButtonStyle())
        .disabled(!modelManager.isModelInstalled || isBusy)
        .accessibilityLabel(isRecording ? "停止录音" : "开始录音")
    }

    private var holdToTalkOrb: some View {
        micOrbVisual
            .scaleEffect(isPressingHoldButton ? 0.94 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.72), value: isPressingHoldButton)
            .opacity((!modelManager.isModelInstalled || isBusy) ? 0.45 : 1.0)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard modelManager.isModelInstalled && !isBusy else { return }
                        if !isPressingHoldButton {
                            isEditorFocused = false
                            isPressingHoldButton = true
                            isCancellingHold = false
                            triggerSoftHaptic()
                            Task { _ = await controller.startRecording(allowAutoStop: false) }
                        }
                        let nowCancel = value.translation.height < -65
                        if nowCancel != isCancellingHold {
                            isCancellingHold = nowCancel
                            triggerLightHaptic()
                        }
                    }
                    .onEnded { _ in
                        guard isPressingHoldButton else { return }
                        let shouldCancel = isCancellingHold
                        isPressingHoldButton = false
                        isCancellingHold = false
                        Task {
                            if shouldCancel {
                                controller.cancelRecording()
                            } else {
                                await controller.stopAndTranscribe()
                            }
                        }
                    }
            )
            .accessibilityLabel("按住说话")
    }

    private var micOrbVisual: some View {
        ZStack {
            if isRecording {
                Circle()
                    .fill((isCancellingHold ? Color.gray : LiquidGlassTheme.coralRed).opacity(0.20))
                    .frame(
                        width: 90 + CGFloat(controller.audioLevel) * 28,
                        height: 90 + CGFloat(controller.audioLevel) * 28
                    )
                    .animation(.easeOut(duration: 0.08), value: controller.audioLevel)
            }

            ZStack {
                orbSymbol
            }
            .frame(width: LiquidGlassTheme.orbSize, height: LiquidGlassTheme.orbSize)
            .liquidGlassSurface(
                in: Circle(),
                tint: orbGlassTint,
                prominentFallbackTint: orbGlassTint != nil,
                interactive: true,
                shadowRadius: isRecording ? 18 : 14
            )
        }
        .frame(width: 98, height: 98)
    }

    @ViewBuilder
    private var orbSymbol: some View {
        if isBusy {
            ProgressView()
                .tint(orbIconColor)
        } else if isCancellingHold {
            Image(systemName: "trash.fill")
                .font(.system(size: 25, weight: .semibold))
                .foregroundStyle(.white)
        } else {
            Image(systemName: isRecording ? "stop.fill" : "mic.fill")
                .font(.system(size: isRecording ? 24 : 27, weight: .medium))
                .foregroundStyle(orbIconColor)
                .contentTransition(.symbolEffect(.replace))
        }
    }

    // MARK: - Derived Visual State

    private var isRecording: Bool {
        if case .recording = controller.status { return true }
        return false
    }

    private var isBusy: Bool {
        switch controller.status {
        case .loadingModel, .starting, .transcribing: return true
        default: return false
        }
    }

    private var topStatusDotColor: Color {
        if !modelManager.isModelInstalled { return .orange }
        if isRecording { return LiquidGlassTheme.coralRed }
        if controller.isChannelWarm { return LiquidGlassTheme.readyGreen }
        return Color(.tertiaryLabel)
    }

    private var orbGlassTint: Color? {
        if !modelManager.isModelInstalled { return nil }
        if isCancellingHold { return .gray }
        if isRecording { return LiquidGlassTheme.coralRed }
        if isBusy { return nil }
        return colorScheme == .dark ? Color.white : Color(white: 0.11)
    }

    private var orbIconColor: Color {
        if !modelManager.isModelInstalled { return .secondary }
        if isCancellingHold || isRecording { return .white }
        if isBusy { return .primary }
        return colorScheme == .dark ? .black : .white
    }

    private var stageSubtitle: String {
        if isCancellingHold {
            return "松开手指取消录音"
        }
        switch controller.status {
        case .idle:
            if !modelManager.isModelInstalled { return "请先下载离线模型" }
            return controller.holdToTalkMode ? "按住说话 · 上滑取消" : "轻点开始说话"
        case .loadingModel:
            return "正在预热模型…"
        case .starting:
            return "正在启动麦克风…"
        case .recording:
            let sec = Int(controller.recordingSeconds)
            let formatted = String(format: "%d:%02d", sec / 60, sec % 60)
            return controller.holdToTalkMode
                ? "聆听中 \(formatted) · 上滑取消"
                : "聆听中 \(formatted)"
        case .transcribing:
            return "本地推理中…"
        case .error:
            return "发生错误 · 可轻点重试"
        }
    }

    private func triggerSoftHaptic() {
        let gen = UIImpactFeedbackGenerator(style: .soft)
        gen.impactOccurred()
    }

    private func triggerLightHaptic() {
        let gen = UIImpactFeedbackGenerator(style: .light)
        gen.impactOccurred()
    }
}

private struct OrbPressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.72), value: configuration.isPressed)
    }
}
