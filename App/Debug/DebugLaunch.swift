#if DEBUG
import BTEngine
import Foundation

// What the launch arguments of a debug build ask for (README). UserDefaults reads "-name value" arguments.
enum DebugLaunch {
    static var article: (html: String, url: URL)? {
        guard UserDefaults.standard.bool(forKey: "checkArticle") else { return nil }
        return (resource("html"), URL(string: "https://en.wikipedia.org/wiki/Git")!)
    }

    @concurrent static func engine() async -> (any TranslationEngine)? {
        switch UserDefaults.standard.string(forKey: "engine") {
        case "fake":
            return FakeEngine(
                recorded: try! recordedTranslations(resource("jsonl")),
                characterDelay: .milliseconds(UserDefaults.standard.integer(forKey: "fakeDelay")))
        case "record":
            let support = URL.applicationSupportDirectory
            let models = support.appending(path: "Models")
            let files = (try? FileManager.default.contentsOfDirectory(at: models, includingPropertiesForKeys: nil)) ?? []
            guard let model = files.first(where: { $0.pathExtension == "gguf" }) else { fatalError("no .gguf in \(models.path())") }
            return try! RecordingEngine(
                LlamaEngine(modelPath: model.path(percentEncoded: false)), to: support.appending(path: "recorded.jsonl"))
        default:
            return nil
        }
    }

    private static func resource(_ type: String) -> String {
        try! String(contentsOf: Bundle.main.url(forResource: "check-article", withExtension: type)!, encoding: .utf8)
    }
}
#endif
