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
                    // Support URL schemes: localvoice://warmup?from=<bundleId>, localvoice://record, localvoice://stop, localvoice://cancel
                    guard url.scheme == "localvoice" else { return }
                    let host = (url.host ?? "").lowercased()
                    let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
                    let fromBundle = comps?.queryItems?.first(where: { $0.name == "from" })?.value
                    Task {
                        switch host {
                        case "warmup":
                            await controller.activateWarmChannel(returnToBundleId: fromBundle)
                        case "cancel":
                            controller.cancelRecording()
                        case "stop":
                            await controller.stopAndTranscribe()
                        default:
                            await controller.toggleRecording()
                        }
                    }
                }
        }
    }
}
