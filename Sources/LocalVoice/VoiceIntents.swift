import AppIntents
import Foundation

/// Recommended for iPhone 15 Pro / 16 Pro Action Button:
/// Runs in the background WITHOUT switching away from WeChat / Feishu / Notes.
/// Press 1 -> start recording (Dynamic Island orange mic lights up).
/// Press 2 -> stop, transcribe offline, copy to clipboard, and show result banner.
struct BackgroundVoiceToggleIntent: AudioRecordingIntent {
    static var title: LocalizedStringResource = "静默录音（不跳转App·再按停止）"
    static var description = IntentDescription(
        "留在当前 App 不跳转界面：按一次操作按钮开始离线录音，说完再按一次自动转写并复制到剪贴板。"
    )
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let outcome = await VoiceController.shared.toggleBackgroundRecording()
        return .result(value: outcome.text, dialog: IntentDialog(stringLiteral: outcome.dialog))
    }
}

/// Single-press hands-free background dictation:
/// Starts recording in background, waits for pause (silence auto-stop), transcribes,
/// copies to clipboard, and returns the recognized text to Shortcuts.
struct BackgroundOneShotVoiceIntent: AudioRecordingIntent {
    static var title: LocalizedStringResource = "一键静默听写（说完自动停）"
    static var description = IntentDescription(
        "不跳转 App：按一下开始录音，说完停顿片刻自动结束转写、复制到剪贴板并返回文本（可串接快捷指令）。"
    )
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let outcome = await VoiceController.shared.recordOneShotInBackground(maxDurationSec: 24.0)
        return .result(value: outcome.text, dialog: IntentDialog(stringLiteral: outcome.dialog))
    }
}

/// Classic foreground intent: opens LocalVoice and immediately starts recording.
/// Best when you want to see waveform / edit text or when RAM is tight.
struct StartLocalVoiceIntent: AppIntent {
    static var title: LocalizedStringResource = "打开 App 立即语音输入"
    static var description = IntentDescription("打开 LocalVoice 前台界面并立即开始本地离线语音转文字。")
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
            intent: BackgroundVoiceToggleIntent(),
            phrases: [
                "用 \(.applicationName) 静默录音",
                "\(.applicationName) 后台语音输入"
            ],
            shortTitle: "静默录音（不跳转）",
            systemImageName: "waveform.circle.fill"
        )
        AppShortcut(
            intent: BackgroundOneShotVoiceIntent(),
            phrases: [
                "用 \(.applicationName) 一键听写",
                "\(.applicationName) 自动听写"
            ],
            shortTitle: "一键静默听写",
            systemImageName: "mic.badge.plus"
        )
        AppShortcut(
            intent: StartLocalVoiceIntent(),
            phrases: [
                "打开 \(.applicationName) 语音输入",
                "Start \(.applicationName)"
            ],
            shortTitle: "打开 App 录音",
            systemImageName: "mic.fill"
        )
    }
}
