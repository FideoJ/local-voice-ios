import SwiftUI

struct LogsView: View {
    @EnvironmentObject private var logger: AppLogger
    @EnvironmentObject private var controller: VoiceController
    @EnvironmentObject private var modelManager: ModelManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("强制使用 iPhone 内置麦", isOn: $controller.preferBuiltInMic)
                } header: {
                    Text("录音设置")
                } footer: {
                    Text("戴头戴式蓝牙耳机（如 Sony XM5）听歌时建议开启：避免录音把蓝牙耳机切到低音质通话模式，同时拾音更清晰。")
                }

                Section("本地离线模型管理") {
                    ForEach(ASRModelOption.allCases) { option in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(option.displayName)
                                        .font(.subheadline.weight(.medium))
                                    if option == modelManager.selectedModel {
                                        Text("当前")
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(Color.accentColor.opacity(0.15), in: Capsule())
                                    }
                                }
                                Text(modelManager.isInstalled(option) ? "已下载 · \(modelManager.installedSizeText(for: option))" : "未下载 · \(option.approxSizeLabel)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if modelManager.isInstalled(option) {
                                Button("删除", role: .destructive) {
                                    controller.deleteModelAndUnload(option)
                                }
                                .font(.caption)
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }
                    }
                }

                Section("运行日志（查看拾音电平、耗时与原始识别文本）") {
                    if logger.entries.isEmpty {
                        Text("暂无日志")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(logger.entries.reversed().enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.caption2.monospaced())
                                .textSelection(.enabled)
                        }
                    }
                }
            }
            .navigationTitle("设置与诊断")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("复制日志") {
                        UIPasteboard.general.string = logger.fullText
                    }
                    .disabled(logger.entries.isEmpty)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack {
                        Button("清空") {
                            logger.clear()
                        }
                        Button("完成") {
                            dismiss()
                        }
                    }
                }
            }
        }
    }
}
