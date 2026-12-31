#if DEBUG
import Foundation

// Stands in for a real transfer without the network: the model's size goes by in `duration`, then comes a tiny file.
// A stopped one goes on from its bytes so far, which are all its resume data.
@MainActor
public final class FakeTransfer: ModelTransfer {
    private let duration: Duration
    // By the model's name.
    private var running: [String: Task<Void, Never>] = [:]

    public init(duration: Duration) { self.duration = duration }

    public func start(_ model: TranslationModel, resumeData: Data?, report: @escaping @MainActor (TransferEvent) -> Void) {
        running[model.name] = Task {
            let steps = 20
            var received = resumeData.map { Int64(String(decoding: $0, as: UTF8.self))! } ?? 0
            while received < model.size {
                do {
                    try await Task.sleep(for: duration / steps)
                } catch {
                    return report(.stopped(resumeData: Data(String(received).utf8)))
                }
                received = min(received + model.size / Int64(steps) + 1, model.size)
                report(.received(received))
            }
            let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
            try! Data("fake model".utf8).write(to: file)
            report(.finished(file))
        }
    }

    public func stop(_ model: TranslationModel) { running[model.name]?.cancel() }
}
#endif
