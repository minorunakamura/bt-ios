#if DEBUG
import BTEngine
import Foundation
import os

// What the launch arguments of a debug build ask for (README). UserDefaults reads "-name value" arguments.
enum DebugLaunch {
    static var article: (html: String, url: URL)? {
        guard UserDefaults.standard.bool(forKey: "checkArticle") else { return nil }
        return (resource("html"), URL(string: "https://en.wikipedia.org/wiki/Git")!)
    }

    @concurrent static func engine() async -> EngineOwner? {
        switch UserDefaults.standard.string(forKey: "engine") {
        case "fake":
            // Loaded again it is the same one, or its faults would start over.
            let fake = FakeEngine(
                recorded: try! recordedTranslations(resource("jsonl")),
                characterDelay: .milliseconds(UserDefaults.standard.integer(forKey: "fakeDelay")), faults: faults)
            let log = Logger(subsystem: "io.github.minorunakamura.bt", category: "FakeEngine")
            return EngineOwner {
                log.notice("load")
                return fake
            }
        case "record":
            let support = URL.applicationSupportDirectory
            let models = support.appending(path: "Models")
            let files = (try? FileManager.default.contentsOfDirectory(at: models, includingPropertiesForKeys: nil)) ?? []
            guard let model = files.first(where: { $0.pathExtension == "gguf" }) else { fatalError("no .gguf in \(models.path())") }
            // Every launch starts a new recording.
            let recording = support.appending(path: "recorded.jsonl")
            try! Data().write(to: recording)
            return EngineOwner {
                try RecordingEngine(LlamaEngine(modelPath: model.path(percentEncoded: false)), to: recording)
            }
        default:
            return nil
        }
    }

    private static var faults: [FakeEngine.Fault] {
        let defaults = UserDefaults.standard
        var faults: [FakeEngine.Fault] = []
        if let text = defaults.string(forKey: "fakeFail") {
            let times = defaults.object(forKey: "fakeFailTimes") == nil ? .max : defaults.integer(forKey: "fakeFailTimes")
            faults.append(.init(.computation, text: text, times: times))
        }
        if let text = defaults.string(forKey: "fakeMismatch") { faults.append(.init(.tagMismatch, text: text)) }
        return faults
    }

    private static func resource(_ type: String) -> String {
        try! String(contentsOf: Bundle.main.url(forResource: "check-article", withExtension: type)!, encoding: .utf8)
    }
}
#endif
