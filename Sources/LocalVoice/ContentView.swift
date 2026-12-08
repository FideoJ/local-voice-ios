import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var controller: VoiceController
    @EnvironmentObject private var modelManager: ModelManager
    @EnvironmentObject private var hotwordStore: HotwordStore
    @EnvironmentObject private var logger: AppLogger

    @State private var showHotwords = false
    @State private var showLogs = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                modelBanner
                resultCard
                recordControls
                historySection
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .navigationTitle("LocalVoice")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showLogs = true
                    } label: {
                        Image(systemName: "doc.text.magnifyingglass")
                    }
                    .accessibilityLabel("诊断日志")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showHotwords = true
                    } label: {
                        Label("热词", systemImage: "text.badge.checkmark")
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
            }
            .sheet(isPresented: $showLogs) {
                LogsView()
                    .environmentObject(logger)
                    .environmentObject(controller)
                    .environmentObject(modelManager)
            }
        }
    }

    @ViewBuilder
    private var modelBanner: some View {
        switch modelManager.state {
        case .ready:
            HStack(spacing: 8) {
                Image(systemName: "checkmark.shield.fill")
                    .foregroundStyle(.green)
                Text("SenseVoice-Small 已就绪（纯本地离线 · \(modelManager.installedSizeText)）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))

        case .notDownloaded, .failed:
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: "arrow.down.circle.fill")
                        .foregroundStyle(.blue)
                    Text("首次使用需下载离线语音模型（~228 MB）")
                        .font(.subheadline.weight(.semibold))
                }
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
                        await modelManager.downloadModel()
                        await controller.warmUpIfReady()
                    }
                } label: {
                    Text("下载 SenseVoice-Small 模型")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(12)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))

        case .downloading(let progress, let detail):
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(detail)
                        .font(.caption.weight(.medium))
                    Spacer()
                    Text("\(Int(progress * 100))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                ProgressView(value: progress)
                Button("取消下载", role: .destructive) {
                    modelManager.cancelDownload()
                }
                .font(.caption)
            }
            .padding(12)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private var resultCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("最新识别结果")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !controller.latestText.isEmpty {
                    Button {
                        controller.copyText(controller.latestText)
                    } label: {
                        Label("复制", systemImage: "doc.on.doc")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }

            ScrollView {
                Text(controller.latestText.isEmpty ? "点击下方按钮（或按 iPhone 侧边操作按钮）开始离线语音输入…" : controller.latestText)
                    .font(.body)
                    .foregroundStyle(controller.latestText.isEmpty ? .tertiary : .primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .frame(minHeight: 84, maxHeight: 150)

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
        VStack(spacing: 12) {
            HStack(spacing: 16) {
                Toggle("自动复制", isOn: $controller.autoCopyToClipboard)
                    .font(.caption)
                Toggle("静音自动停", isOn: $controller.autoStopOnSilence)
                    .font(.caption)
            }
            .padding(.horizontal, 4)

            Button {
                Task {
                    await controller.toggleRecording()
                }
            } label: {
                ZStack {
                    if case .recording = controller.status {
                        Circle()
                            .fill(Color.red.opacity(0.22))
                            .frame(width: 96 + CGFloat(controller.audioLevel) * 28,
                                   height: 96 + CGFloat(controller.audioLevel) * 28)
                            .animation(.easeOut(duration: 0.08), value: controller.audioLevel)
                    }

                    Circle()
                        .fill(buttonColor)
                        .frame(width: 84, height: 84)
                        .shadow(color: buttonColor.opacity(0.35), radius: 8, y: 4)

                    if case .loadingModel = controller.status {
                        ProgressView().tint(.white)
                    } else if case .transcribing = controller.status {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: isRecording ? "stop.fill" : "mic.fill")
                            .font(.system(size: 32, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }
                .frame(height: 124)
            }
            .disabled(!modelManager.isModelInstalled || isBusy)

            Text(statusSubtitle)
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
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
                Text("暂无记录 · 可在「设置 → 操作按钮 → 快捷指令」绑定「开始离线语音输入」")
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
        case .loadingModel, .transcribing: return true
        default: return false
        }
    }

    private var buttonColor: Color {
        if !modelManager.isModelInstalled { return .gray }
        switch controller.status {
        case .recording: return .red
        case .loadingModel, .transcribing: return .orange
        default: return .accentColor
        }
    }

    private var statusSubtitle: String {
        switch controller.status {
        case .idle:
            return modelManager.isModelInstalled ? "点击开始录音，说完再点一次完成" : "请先下载模型"
        case .loadingModel:
            return "正在加载离线模型…"
        case .recording:
            return String(format: "录音中 %.1f s · 点击停止并转写", controller.recordingSeconds)
        case .transcribing:
            return "本地离线识别中…"
        case .error:
            return "发生错误，可点击重试或查看左上角日志"
        }
    }
}
