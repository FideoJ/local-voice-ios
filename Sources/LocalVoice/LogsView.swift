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
                    Toggle("自动复制到剪贴板", isOn: $controller.autoCopyToClipboard)
                    Toggle("去口语润色（去嗯啊/哎/多余停顿）", isOn: $controller.removeFillers)
                    Toggle("实验性：停顿分段上屏（关闭更准）", isOn: $controller.sentenceStreamingEnabled)
                    Toggle("后台语音通道保活", isOn: $controller.keepAliveEnabled)
                    if controller.keepAliveEnabled {
                        Picker("保活自动休眠时长", selection: $controller.keepAliveMinutes) {
                            Text("10 分钟").tag(10)
                            Text("30 分钟（推荐）").tag(30)
                            Text("60 分钟").tag(60)
                            Text("不自动休眠（手动点休眠）").tag(0)
                        }
                        Toggle("激活通道后自动跳回原 App", isOn: $controller.autoReturnAfterWarmup)
                    }
                    Toggle("强制使用 iPhone 内置麦", isOn: $controller.preferBuiltInMic)
                    Toggle("后台完成时发送通知横幅", isOn: $controller.backgroundNotificationsEnabled)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("静音自动停止等待时长")
                            Spacer()
                            Text(String(format: "%.1f 秒", controller.silenceTimeoutSec))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $controller.silenceTimeoutSec, in: 0.8...3.5, step: 0.1)
                    }
                } header: {
                    Text("录音与交互设置")
                } footer: {
                    Text("戴头戴式蓝牙耳机（如 Sony XM5）听歌时建议开启「强制使用 iPhone 内置麦」，防止录音触发蓝牙通话模式降质。")
                }

                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("方式 A（推荐 · 零跳转单键）：")
                            .font(.caption.weight(.semibold))
                        Text("在「设置 → 操作按钮 → 快捷指令」中选择 LocalVoice 的「一键静默听写（说完自动停）」。留在微信/飞书按一下按钮直接说话，停顿片刻即自动复制，直接粘贴。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("方式 B（零跳转双键 · 适合长口述）：")
                            .font(.caption.weight(.semibold))
                            .padding(.top, 4)
                        Text("选择「静默录音（不跳转App·再按停止）」。按一下开始、边想边说，说完再按一下立即转写并复制。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("小技巧（100% 稳写剪贴板）：")
                            .font(.caption.weight(.semibold))
                            .padding(.top, 4)
                        Text("如果遇到 iOS 后台剪贴板未更新，可在「快捷指令」里建一个 2 步指令：① 运行 LocalVoice 静默听写 → ② 拷贝结果至剪贴板，然后把该快捷指令绑到操作按钮。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("方式 C（免粘贴自动上屏 · 语音键盘扩展）：")
                            .font(.caption.weight(.semibold))
                            .padding(.top, 4)
                        Text("1) SideStore 安装时选「Keep App Extensions」；2) 到 iPhone「设置 → 通用 → 键盘 → 键盘 → 添加新键盘」启用「LocalVoice 语音」并开启「允许完全访问」（仅用于本机 127.0.0.1 通信，不联网）；3) 在微信/小红书切到该键盘后按操作按钮说话，文字将直接自动上屏，无需按粘贴。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                } header: {
                    Text("不跳转 App 的操作按钮用法")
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
