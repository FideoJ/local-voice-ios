import SwiftUI

@main
struct LocalVoiceApp: App {
    @StateObject private var controller = VoiceController.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(controller)
                .environmentObject(controller.modelManager)
                .environmentObject(controller.hotwordStore)
                .environmentObject(AppLogger.shared)
                .task {
                    await controller.warmUpIfReady()
                }
                .onOpenURL { url in
                    // Support URL scheme: localvoice://record
                    if url.scheme == "localvoice" {
                        Task {
                            await controller.toggleRecording()
                        }
                    }
                }
        }
    }
}
