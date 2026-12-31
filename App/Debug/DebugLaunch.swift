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

    // nil: the real one.
    static var thermalState: ProcessInfo.ThermalState? {
        switch UserDefaults.standard.string(forKey: "thermal") {
        case "nominal": .nominal
        case "fair": .fair
        case "serious": .serious
        case "critical": .critical
        default: nil
        }
    }

    // nil: the real one.
    static var isLowPowerMode: Bool? {
        UserDefaults.standard.object(forKey: "lowPower") == nil ? nil : UserDefaults.standard.bool(forKey: "lowPower")
    }

    // nil: no engine is asked for, or there is no model to record with.
    static func engine() -> EngineOwner? {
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
            guard let model = installedModel() else { return nil }
            // Every launch starts a new recording.
            let recording = URL.applicationSupportDirectory.appending(path: "recorded.jsonl")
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
