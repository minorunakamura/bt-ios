#if DEBUG
import BTEngine
import UIKit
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

    // nil: the real one.
    static var freeSpace: Int64? {
        UserDefaults.standard.object(forKey: "fakeFreeSpace") == nil
            ? nil : Int64(UserDefaults.standard.integer(forKey: "fakeFreeSpace")) * 1_000_000
    }

    @MainActor static let connection = FakeConnection(UserDefaults.standard.string(forKey: "fakeExpensive"))

    // With any value: a misspelled one must not lead to the real models, which resetModels() deletes.
    static var isDownloadFake: Bool { ProcessInfo.processInfo.arguments.contains("-fakeDownload") }

    @MainActor static var transfer: FakeTransfer {
        let value = UserDefaults.standard.string(forKey: "fakeDownload") ?? ""
        guard let result = FakeTransfer.Result(rawValue: value) else { fatalError("unknown -fakeDownload: \(value)") }
        return FakeTransfer(
            duration: .milliseconds(UserDefaults.standard.integer(forKey: "fakeDownloadTime")), result: result,
            failures: times("fakeDownloadFailTimes"), isExpensive: currentIsExpensive, reachedHalf: connection.reachedHalf)
    }

    static var resetsModels: Bool { UserDefaults.standard.bool(forKey: "resetModels") }

    // Deletes the models and the stopped downloads in the folder this launch uses, and that the introduction was seen.
    @MainActor static func resetModels() {
        guard resetsModels else { return }
        let files = (try? FileManager.default.contentsOfDirectory(at: modelFolder, includingPropertiesForKeys: nil)) ?? []
        // The stopped downloads need their files to delete what has come.
        for file in files where file.pathExtension != "partial" { try! FileManager.default.removeItem(at: file) }
        startedDownloads().forEach { $0.discard() }
        UserDefaults.standard.removeObject(forKey: introductionSeenKey)
    }

    // nil: no engine is asked for, or there is no model to record with. The fake one needs a model only when the download
    // is fake too.
    static func engine() -> EngineOwner? {
        switch UserDefaults.standard.string(forKey: "engine") {
        case "fake":
            if isDownloadFake, installedModel() == nil { return nil }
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
            faults.append(.init(.computation, text: text, times: times("fakeFailTimes")))
        }
        if let text = defaults.string(forKey: "fakeMismatch") { faults.append(.init(.tagMismatch, text: text)) }
        return faults
    }

    // Every time without the argument.
    private static func times(_ name: String) -> Int {
        UserDefaults.standard.object(forKey: name) == nil ? .max : UserDefaults.standard.integer(forKey: name)
    }

    private static func resource(_ type: String) -> String {
        try! String(contentsOf: Bundle.main.url(forResource: "check-article", withExtension: type)!, encoding: .utf8)
    }
}

// The connection -fakeExpensive asks for.
@MainActor
@Observable
final class FakeConnection {
    // nil: the real one.
    private(set) var isExpensive: Bool?
    @ObservationIgnored private let changesHalfway: Bool

    init(_ value: String?) {
        isExpensive = value.map { $0 == "YES" }
        changesHalfway = value == "halfway"
        guard changesHalfway else { return }
        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { self.isExpensive = false }
        }
    }

    // Expensive from half of a download until the app comes back from the background.
    func reachedHalf() {
        if changesHalfway { isExpensive = true }
    }
}
#endif
