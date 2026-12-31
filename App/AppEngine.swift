import BTEngine
import Foundation

// Holds the app's one engine: made when the app launches with a model, or when the first one is downloaded.
@MainActor
@Observable
final class AppEngine {
    static let shared = AppEngine()

    // nil: there is no model yet.
    private(set) var owner = makeOwner()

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

// nil: nothing can be downloaded. shortcut: only debug builds have one, a fake, until the real transfer is made (#23).
@MainActor let modelTransfer: (any ModelTransfer)? = {
    #if DEBUG
    if DebugLaunch.isDownloadFake { return DebugLaunch.transfer }
    #endif
    return nil
}()

// The downloads that were stopped, in this launch or an earlier one, and can be resumed.
@MainActor func pausedDownloads() -> [ModelDownload] {
    [.small, .large].compactMap(modelDownload).filter { $0.state != .notDownloaded }
}

// nil: nothing can be downloaded.
@MainActor func modelDownload(_ model: TranslationModel) -> ModelDownload? {
    guard let modelTransfer else { return nil }
    var model = model
    #if DEBUG
    if DebugLaunch.isDownloadFake { model = FakeTransfer.model(like: model) }
    #endif
    return ModelDownload(
        model, to: modelFolder, with: modelTransfer, freeSpace: currentFreeSpace, isExpensive: currentIsExpensive)
}
