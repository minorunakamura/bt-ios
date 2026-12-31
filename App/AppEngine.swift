import BTEngine
import Foundation

// The app's one engine, decided when it launches. nil: there is no model.
let appEngine: EngineOwner? = {
    #if DEBUG
    if let engine = DebugLaunch.engine() { return engine }
    #endif
    guard let model = installedModel() else { return nil }
    return EngineOwner { try LlamaEngine(modelPath: model.path(percentEncoded: false)) }
}()

// The .gguf in the app's data (README).
func installedModel() -> URL? {
    let models = URL.applicationSupportDirectory.appending(path: "Models")
    let files = try? FileManager.default.contentsOfDirectory(at: models, includingPropertiesForKeys: nil)
    return files?.first { $0.pathExtension == "gguf" }
}
