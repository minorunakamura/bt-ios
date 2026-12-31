#if DEBUG
import Foundation

// Stands in for a real transfer without the network: the model's size goes by in `duration`, then comes a file of zeros.
// A stopped one goes on from its bytes so far, which are all its resume data.
@MainActor
public final class FakeTransfer: ModelTransfer {
    // connection and storage fail halfway, server right after the start. corrupt ends with a file that is not the model's.
    public enum Result: String {
        case success, connection, server, storage, corrupt
    }

    private let duration: Duration
    private let result: Result
    // How many more times it fails before it succeeds.
    private var failures: Int
    private let isExpensive: @MainActor () -> Bool
    private let reachedHalf: @MainActor () -> Void
    // By the model's name.
    private var running: [String: Task<Void, Never>] = [:]

    public init(
        duration: Duration, result: Result = .success, failures: Int = .max,
        isExpensive: @escaping @MainActor () -> Bool = { false }, reachedHalf: @escaping @MainActor () -> Void = {}
    ) {
        self.duration = duration
        self.result = result
        self.failures = failures
        self.isExpensive = isExpensive
        self.reachedHalf = reachedHalf
    }

    // The model with the SHA-256 of as many zeros, which need no space on the disk.
    public static func model(like model: TranslationModel) -> TranslationModel {
        let sha256 = [
            "0.8B": "7bca3f2943e2bab1233367e42bd3fc50a3391f685d8c108b1690fd4370a43c9d",
            "2B": "a8e85c7382c18868264c4979ad4c5e8d1f15036ba97721c0168671f1b7c712a0",
        ][model.name]!
        return TranslationModel(name: model.name, url: model.url, size: model.size, sha256: sha256)
    }

    public func start(
        _ model: TranslationModel, resumeData: Data?, allowsExpensive: Bool,
        report: @escaping @MainActor (TransferEvent) -> Void
    ) {
        running[model.name] = Task {
            let steps = 20
            var received = resumeData.map { Int64(String(decoding: $0, as: UTF8.self))! } ?? 0
            var rest: Data { Data(String(received).utf8) }
            while received < model.size {
                do {
                    try await Task.sleep(for: duration / steps)
                    while isExpensive(), !allowsExpensive { try await Task.sleep(for: .milliseconds(100)) }
                } catch {
                    return report(.stopped(resumeData: rest))
                }
                let isPastHalf = received >= model.size / 2
                if result == .server, fails() { return report(.rejected(status: 503)) }
                if result == .connection, isPastHalf, fails() {
                    return report(.failed(URLError(.networkConnectionLost), resumeData: rest))
                }
                if result == .storage, isPastHalf, fails() {
                    return report(.failed(CocoaError(.fileWriteOutOfSpace), resumeData: rest))
                }
                received = min(received + model.size / Int64(steps) + 1, model.size)
                report(.received(received))
                if !isPastHalf, received >= model.size / 2 { reachedHalf() }
            }
            report(.finished(file(of: model.size, isCorrupt: result == .corrupt && fails())))
        }
    }

    public func stop(_ model: TranslationModel) { running[model.name]?.cancel() }

    // It ends with the app.
    public func reconnect(_ model: TranslationModel, report: @escaping @MainActor (TransferEvent) -> Void) -> EarlierTransfer? { nil }

    // There are no bytes.
    public func discard(_ resumeData: Data) {}

    private func fails() -> Bool {
        guard failures > 0 else { return false }
        failures -= 1
        return true
    }

    private func file(of size: Int64, isCorrupt: Bool) -> URL {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try! Data(isCorrupt ? [1] : []).write(to: url)
        let file = try! FileHandle(forWritingTo: url)
        try! file.truncate(atOffset: UInt64(size))
        try! file.close()
        return url
    }
}
#endif
