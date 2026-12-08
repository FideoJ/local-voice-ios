import SwiftUI

struct LogsView: View {
    @EnvironmentObject private var logger: AppLogger
    @EnvironmentObject private var controller: VoiceController
    @EnvironmentObject private var modelManager: ModelManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("模型与存储") {
                    HStack {
                        Text("模型状态")
                        Spacer()
                        Text(modelManager.installedSizeText)
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("历史记录")
                        Spacer()
                        Text("\(controller.history.count) 条")
                            .foregroundStyle(.secondary)
                    }
                    if modelManager.isModelInstalled {
                        Button("删除本地模型文件", role: .destructive) {
                            controller.deleteModelAndUnload()
                        }
                    }
                }

                Section("运行日志（用于无 Xcode 排障）") {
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
            .navigationTitle("诊断与日志")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("复制全部") {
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
