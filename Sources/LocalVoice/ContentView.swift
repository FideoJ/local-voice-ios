import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var controller: VoiceController
    @EnvironmentObject private var modelManager: ModelManager
    @EnvironmentObject private var hotwordStore: HotwordStore
    @EnvironmentObject private var logger: AppLogger

    @State private var showHotwords = false
    @State private var showLogs = false
    @State private var isPressingHoldButton = false
    @State private var isCancellingHold = false
    @FocusState private var isEditorFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                modelBanner
                resultCard
                recordControls
                historySection
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .navigationTitle("LocalVoice")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showLogs = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("设置与日志")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 12) {
                        if isEditorFocused {
                            Button("完成") {
                                isEditorFocused = false
                            }
                        }
                        Button {
                            showHotwords = true
                        } label: {
                            Label("热词", systemImage: "text.badge.checkmark")
                        }
                    }
                }
            }
            .overlay(alignment: .top) {
                if let toast = controller.toastMessage {
                    Text(toast)
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                        .shadow(radius: 4)
                        .padding(.top, 6)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.2), value: controller.toastMessage)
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

    private var modelPickerRow: some View {
        HStack(spacing: 8) {
            Image(systemName: modelManager.isModelInstalled ? "checkmark.shield.fill" : "cpu")
                .foregroundStyle(modelManager.isModelInstalled ? .green : .blue)
            Menu {
                ForEach(ASRModelOption.allCases) { option in
                    Button {
                        Task { await controller.selectModel(option) }
                    } label: {
                        let installed = modelManager.isInstalled(option)
                        let suffix = installed ? "（已下载）" : "（\(option.approxSizeLabel)）"
                        Label(
                            "\(option.displayName) · \(option.badge) \(suffix)",
                            systemImage: option == modelManager.selectedModel ? "checkmark" : "circle"
                        )
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(modelManager.selectedModel.displayName)
                        .font(.subheadline.weight(.semibold))
                    Text(modelManager.selectedModel.badge)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(isRecording || isBusy)
            Spacer()
            if modelManager.isModelInstalled {
                Text(modelManager.installedSizeText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var modelBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            modelPickerRow

            switch modelManager.state {
            case .ready:
                if controller.isChannelWarm {
                    HStack(spacing: 8) {
                        Text("🟢 通道已就绪 · 点左上角 ◀ 或右划小白条返回")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.green)
                        Spacer()
                        Button("休眠") {
                            controller.stopKeepAliveSession()
                        }
                        .font(.caption2)
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                } else if modelManager.selectedModel.supportsNativeHotwords {
                    HStack(spacing: 8) {
                        Text("原生热词 \(hotwordStore.promptHotwords.count) 个 · 100% 离线")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("预热键盘通道") {
                            Task { await controller.activateWarmChannel() }
                        }
                        .font(.caption2)
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .disabled(isRecording || isBusy)
                    }
                } else {
                    Text("轻量离线模式 · 建议切换为 Qwen3-ASR 0.6B 获得更高准确率")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

            case .notDownloaded, .failed:
                Text(modelManager.selectedModel.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if case .failed(let msg) = modelManager.state {
                    Text("下载失败：\(msg)")
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                Picker("下载源", selection: $modelManager.selectedMirror) {
                    ForEach(ModelMirror.allCases) { mirror in
                        Text(mirror.label).tag(mirror)
                    }
                }
                .pickerStyle(.segmented)

                Button {
                    Task {
                        await modelManager.downloadSelectedModel()
                        await controller.warmUpIfReady()
                    }
                } label: {
                    Text("下载 \(modelManager.selectedModel.displayName)（\(modelManager.selectedModel.approxSizeLabel)）")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)

            case .downloading(let progress, let detail):
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(detail)
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                        Spacer()
                        Text("\(Int(progress * 100))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    ProgressView(value: progress)
                    HStack {
                        Text("支持断点按文件续传，下载完成后永久离线")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("取消", role: .destructive) {
                            modelManager.cancelDownload()
                        }
                        .font(.caption)
                    }
                }
            }
        }
        .padding(10)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    private var resultCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("最新识别结果（可直接编辑）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    controller.appendMode.toggle()
                } label: {
                    Label(controller.appendMode ? "追加中" : "追加", systemImage: controller.appendMode ? "plus.circle.fill" : "plus.circle")
                        .font(.caption2)
                }
                .buttonStyle(.bordered)
                .tint(controller.appendMode ? .accentColor : .secondary)
                .controlSize(.mini)

                if !controller.latestText.isEmpty {
                    Button {
                        controller.clearLatestText()
                    } label: {
                        Image(systemName: "xmark.circle")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .accessibilityLabel("清空文本")

                    Button {
                        controller.copyText(controller.latestText)
                    } label: {
                        Label("复制", systemImage: "doc.on.doc")
                            .font(.caption)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                }
            }

            ZStack(alignment: .topLeading) {
                TextEditor(text: $controller.latestText)
                    .font(.body)
                    .focused($isEditorFocused)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 74, maxHeight: 126)
                if controller.latestText.isEmpty {
                    Text("按住/点按下方按钮说话，或绑定 iPhone 侧边操作按钮实现「不跳转静默听写」…")
                        .font(.subheadline)
                        .foregroundStyle(.tertiary)
                        .padding(.top, 8)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
            }

            // Quick return pills: jump straight back to WeChat / Feishu / Notes when text ready or warm channel active
            let quickApps = controller.installedQuickReturnApps
            if (!controller.latestText.isEmpty || controller.isChannelWarm) && !quickApps.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Text(controller.latestText.isEmpty ? "返回原App:" : "复制并跳回:")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        ForEach(quickApps) { app in
                            Button {
                                controller.openQuickReturnApp(app, copyLatestFirst: !controller.latestText.isEmpty)
                            } label: {
                                Label(app.title, systemImage: app.icon)
                                    .font(.caption2.weight(.medium))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                }
            }

            if case .error(let msg) = controller.status {
                Text(msg)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .padding(12)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private var recordControls: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                Picker("录音方式", selection: $controller.holdToTalkMode) {
                    Text("点按开关").tag(false)
                    Text("按住说话").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 168)
                .disabled(isRecording || isBusy)

                Spacer()

                Toggle("静音停", isOn: $controller.autoStopOnSilence)
                    .labelsHidden()
                    .scaleEffect(0.82)
                Text("静音停")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            // Live 24-bar audio waveform when recording
            if isRecording {
                HStack(spacing: 3) {
                    ForEach(Array(controller.waveformBars.enumerated()), id: \.offset) { _, bar in
                        Capsule()
                            .fill(isCancellingHold ? Color.gray : Color.red.opacity(0.85))
                            .frame(width: 4, height: max(5, CGFloat(bar) * 30))
                    }
                }
                .frame(height: 30)
                .animation(.easeOut(duration: 0.08), value: controller.waveformBars)
            }

            HStack(spacing: 24) {
                if isRecording && !controller.holdToTalkMode {
                    Button(role: .destructive) {
                        controller.cancelRecording()
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: "xmark")
                                .font(.system(size: 18, weight: .semibold))
                                .frame(width: 46, height: 46)
                                .background(Color(.tertiarySystemFill), in: Circle())
                            Text("取消")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if controller.holdToTalkMode {
                    holdToTalkButton
                } else {
                    tapToggleButton
                }
            }
            .frame(height: 108)

            if isRecording && controller.autoStopOnSilence && controller.silenceProgress > 0.05 {
                ProgressView(value: controller.silenceProgress)
                    .tint(.orange)
                    .frame(maxWidth: 180)
            }

            Text(statusSubtitle)
                .font(.footnote.monospacedDigit())
                .foregroundStyle(isCancellingHold ? .red : .secondary)
        }
    }

    private var tapToggleButton: some View {
        Button {
            isEditorFocused = false
            Task {
                await controller.toggleRecording()
            }
        } label: {
            micButtonVisual
        }
        .disabled(!modelManager.isModelInstalled || isBusy)
    }

    private var holdToTalkButton: some View {
        micButtonVisual
            .opacity((!modelManager.isModelInstalled || isBusy) ? 0.45 : 1.0)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard modelManager.isModelInstalled && !isBusy else { return }
                        if !isPressingHoldButton {
                            isEditorFocused = false
                            isPressingHoldButton = true
                            isCancellingHold = false
                            Task { await controller.startRecording(allowAutoStop: false) }
                        }
                        let nowCancel = value.translation.height < -65
                        if nowCancel != isCancellingHold {
                            isCancellingHold = nowCancel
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
    }

    private var micButtonVisual: some View {
        ZStack {
            if isRecording {
                Circle()
                    .fill((isCancellingHold ? Color.gray : Color.red).opacity(0.20))
                    .frame(
                        width: 92 + CGFloat(controller.audioLevel) * 26,
                        height: 92 + CGFloat(controller.audioLevel) * 26
                    )
                    .animation(.easeOut(duration: 0.08), value: controller.audioLevel)
            }

            Circle()
                .fill(buttonColor)
                .frame(width: 78, height: 78)
                .shadow(color: buttonColor.opacity(0.35), radius: 8, y: 4)

            if case .loadingModel = controller.status {
                ProgressView().tint(.white)
            } else if case .transcribing = controller.status {
                ProgressView().tint(.white)
            } else if isCancellingHold {
                Image(systemName: "trash.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
            } else {
                Image(systemName: isRecording ? "stop.fill" : "mic.fill")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(.white)
            }
        }
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("历史记录（点按复制）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !controller.history.isEmpty {
                    Button("清空", role: .destructive) {
                        controller.clearHistory()
                    }
                    .font(.caption)
                }
            }

            if controller.history.isEmpty {
                Spacer()
                Text("推荐绑定操作按钮为「一键静默听写」或「静默录音（不跳转）」，在微信/飞书里无需切换 App 即可语音输入")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                Spacer()
            } else {
                List {
                    ForEach(controller.history) { item in
                        Button {
                            controller.copyText(item.text)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.text)
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                                    .lineLimit(3)
                                HStack {
                                    if let m = item.modelName {
                                        Text(m)
                                        Text("·")
                                    }
                                    Text(item.timestamp, style: .time)
                                    Text("·")
                                    Text(String(format: "%.1fs", item.durationSec))
                                    Text("·")
                                    Text("\(item.inferenceMs) ms")
                                }
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
    }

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

    private var buttonColor: Color {
        if !modelManager.isModelInstalled { return .gray }
        if isCancellingHold { return .gray }
        switch controller.status {
        case .recording: return .red
        case .loadingModel, .starting, .transcribing: return .orange
        default: return .accentColor
        }
    }

    private var statusSubtitle: String {
        if isCancellingHold {
            return "松开手指取消录音"
        }
        switch controller.status {
        case .idle:
            if !modelManager.isModelInstalled { return "请先下载上方所选模型" }
            return controller.holdToTalkMode ? "按住说话，松手转写，上滑取消" : "点击开始录音，说完再点一次完成"
        case .loadingModel:
            return "正在预热 \(modelManager.selectedModel.displayName)…"
        case .starting:
            return "正在启动麦克风…"
        case .recording:
            let sec = String(format: "%.1f", controller.recordingSeconds)
            return controller.holdToTalkMode ? "录音中 \(sec) s · 松手转写 · 上滑取消" : "录音中 \(sec) s · 点击停止并转写"
        case .transcribing:
            return "\(modelManager.selectedModel.displayName) 本地推理中…"
        case .error:
            return "发生错误，可点击重试或查看左上角日志"
        }
    }
}
