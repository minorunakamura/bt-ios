import BTEngine
import Foundation

// Holds the app's one engine: made when the app launches with a model, or when the first one is downloaded.
// Holds that download too: it goes on without a view.
@MainActor
@Observable
final class AppEngine {
    static let shared = AppEngine()

    // nil: there is no model yet.
    private(set) var owner = makeOwner()

    // nil: none was started.
    var download: ModelDownload?
    // Whether `download` has what an earlier launch started. Until then another one must not start.
    private(set) var hasLookedForDownload = false

    func lookForDownload() async {
        if let transfer = modelTransfer as? BackgroundTransfer {
            #if DEBUG
            if DebugLaunch.resetsModels { await transfer.discardAll() }
            #endif
            await transfer.look()
        }
        download = startedDownloads().first
        hasLookedForDownload = true
    }

    func modelDownloaded() {
        owner = Self.makeOwner()
    }

    private static func makeOwner() -> EngineOwner? {
        #if DEBUG
        if let engine = DebugLaunch.engine() { return engine }
        #endif
        guard let model = installedModel() else { return nil }
        return EngineOwner { try LlamaEngine(modelPath: model.path(percentEncoded: false)) }
    }
}

// Where the models are in the app's data (README).
let modelFolder: URL = {
    #if DEBUG
    if DebugLaunch.isDownloadFake { return URL.applicationSupportDirectory.appending(path: "FakeModels") }
    #endif
    return URL.applicationSupportDirectory.appending(path: "Models")
}()

func installedModel() -> URL? {
    let files = try? FileManager.default.contentsOfDirectory(at: modelFolder, includingPropertiesForKeys: nil)
    return files?.first { $0.pathExtension == "gguf" }
}

@MainActor let modelTransfer: any ModelTransfer = {
    #if DEBUG
    if DebugLaunch.isDownloadFake { return DebugLaunch.transfer }
    #endif
    return BackgroundTransfer.shared
}()

// The downloads an earlier launch started: they still run, or can be resumed.
@MainActor func startedDownloads() -> [ModelDownload] {
    [.small, .large].map(modelDownload).filter { $0.state != .notDownloaded }
}

@MainActor func modelDownload(_ model: TranslationModel) -> ModelDownload {
    var model = model
    #if DEBUG
    if DebugLaunch.isDownloadFake { model = FakeTransfer.model(like: model) }
    #endif
    return ModelDownload(
        model, to: modelFolder, with: modelTransfer, freeSpace: currentFreeSpace, isExpensive: currentIsExpensive)
}
