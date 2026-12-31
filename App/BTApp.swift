import SwiftUI

@main
struct BTApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate

    init() {
        #if DEBUG
        // Before anything looks for a model.
        DebugLaunch.resetModels()
        #endif
    }

    var body: some Scene {
        WindowGroup { RootView() }
    }
}

// The system may launch the app without a view, to tell what became of a download.
private final class AppDelegate: NSObject, UIApplicationDelegate {
    private var lookingForDownload: Task<Void, Never>?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        lookingForDownload = Task { await AppEngine.shared.lookForDownload() }
        return true
    }

    func application(
        _ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void
    ) {
        // A fake download leaves the real one to the next launch.
        guard let transfer = modelTransfer as? BackgroundTransfer else { return completionHandler() }
        transfer.onEventsFinished = { [lookingForDownload] in
            Task {
                // The app may end after the completion: what came has to be saved.
                await lookingForDownload?.value
                completionHandler()
            }
        }
    }
}

let introductionSeenKey = "introductionSeen"

// The browser once there is an engine. Until then the introduction, shown once, and the download.
private struct RootView: View {
    @AppStorage(introductionSeenKey) private var introductionSeen = false

    var body: some View {
        if let engine = AppEngine.shared.owner {
            BrowserView(engine: engine)
        } else if introductionSeen {
            DownloadView()
        } else {
            IntroductionView { introductionSeen = true }
        }
    }
}
