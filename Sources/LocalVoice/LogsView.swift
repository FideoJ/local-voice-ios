import SwiftUI
import UIKit

struct LogsView: View {
    @EnvironmentObject private var logger: AppLogger
    @EnvironmentObject private var controller: VoiceController
    @EnvironmentObject private var modelManager: ModelManager
    @Environment(\.dismiss) private var dismiss

    @State private var showShortcutGuide = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("自动复制到剪贴板", isOn: $controller.autoCopyToClipboard)
                    Toggle("去口语润色", isOn: $controller.removeFillers)
                    Toggle("停顿分段上屏（实验性）", isOn: $controller.sentenceStreamingEnabled)
                    Toggle("强制使用 iPhone 内置麦", isOn: $controller.preferBuiltInMic)
                    Toggle("后台完成通知横幅", isOn: $controller.backgroundNotificationsEnabled)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("静音自动停止")
                            Spacer()
                            Text(String(format: "%.1f 秒", controller.silenceTimeoutSec))
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $controller.silenceTimeoutSec, in: 0.8...3.5, step: 0.1)
                    }
                } header: {
                    Text("录音与转写")
                } footer: {
                    Text("佩戴蓝牙耳机听歌时建议开启「强制使用 iPhone 内置麦」，避免触发通话模式降质。")
                }

                Section {
                    Toggle("后台语音通道保活", isOn: $controller.keepAliveEnabled)
                    if controller.keepAliveEnabled {
                        Picker("自动休眠时长", selection: $controller.keepAliveMinutes) {
                            Text("10 分钟").tag(10)
                            Text("30 分钟（推荐）").tag(30)
                            Text("60 分钟").tag(60)
                            Text("仅手动休眠").tag(0)
                        }
                        Toggle("激活通道后尝试返回原 App", isOn: $controller.autoReturnAfterWarmup)
                    }
                } header: {
                    Text("键盘与后台通道")
                }

                Section {
                    ForEach(ASRModelOption.allCases) { option in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(option.displayName)
                                        .font(.subheadline.weight(.medium))
                                    if option == modelManager.selectedModel {
                                        Text("当前")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(.primary)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1)
                                            .background(Color.primary.opacity(0.10), in: Capsule())
                                    }
                                }
                                Text(
                                    modelManager.isInstalled(option)
                                        ? "已下载 · \(modelManager.installedSizeText(for: option))"
                                        : "未下载 · \(option.approxSizeLabel)"
                                )
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            }

                            Spacer()

                            if modelManager.isInstalled(option) {
                                Button("删除", role: .destructive) {
                                    controller.deleteModelAndUnload(option)
                                }
                                .font(.caption.weight(.medium))
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }
                    }
                } header: {
                    Text("本地离线模型")
                }

                Section {
                    DisclosureGroup("操作按钮与语音键盘用法", isExpanded: $showShortcutGuide) {
                        VStack(alignment: .leading, spacing: 10) {
                            guideItem(
                                title: "语音键盘自动上屏",
                                detail: "在系统「设置 → 通用 → 键盘」启用「LocalVoice 语音」并开启「允许完全访问」（仅用于 127.0.0.1 本机通信，不联网）。激活通道后在任意 App 内轻点圆钮即可直接上屏。"
                            )
                            guideItem(
                                title: "操作按钮 · 单键静默听写",
                                detail: "在「设置 → 操作按钮 → 快捷指令」选择「一键静默听写（说完自动停）」，无需切换 App，说完停顿片刻自动复制。"
                            )
                            guideItem(
                                title: "操作按钮 · 双键长口述",
                                detail: "选择「静默录音（不跳转 App · 再按停止）」，按一次开始，边想边说，再按一次立即转写并复制。"
                            )
                        }
                        .padding(.vertical, 6)
                    }
                } header: {
                    Text("使用指南")
                }

                Section {
                    if logger.entries.isEmpty {
                        Text("暂无运行日志")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(logger.entries.reversed().enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.caption2.monospaced())
                                .textSelection(.enabled)
                        }
                    }
                } header: {
                    Text("运行诊断日志")
                }
            }
            .listStyle(.insetGrouped)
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
                    HStack(spacing: 14) {
                        Button("清空") {
                            logger.clear()
                        }
                        .disabled(logger.entries.isEmpty)
                        Button("完成") {
                            dismiss()
                        }
                        .fontWeight(.semibold)
                    }
                }
            }
        }
    }

    private func guideItem(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
