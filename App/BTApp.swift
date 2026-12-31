import SwiftUI

@main
struct BTApp: App {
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
