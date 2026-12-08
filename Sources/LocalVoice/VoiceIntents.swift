import AppIntents
import Foundation

struct StartLocalVoiceIntent: AppIntent {
    static var title: LocalizedStringResource = "开始离线语音输入"
    static var description = IntentDescription("打开 LocalVoice 并立即开始本地 SenseVoice 离线语音转文字（适合绑定 iPhone 操作按钮）。")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        await VoiceController.shared.toggleRecording()
        return .result()
    }
}

struct LocalVoiceShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartLocalVoiceIntent(),
            phrases: [
                "用 \(.applicationName) 语音输入",
                "打开 \(.applicationName) 录音",
                "Start \(.applicationName)"
            ],
            shortTitle: "离线语音输入",
            systemImageName: "mic.fill"
        )
    }
}
