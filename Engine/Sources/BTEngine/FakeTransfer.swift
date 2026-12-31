#if DEBUG
import Foundation

// Stands in for a real transfer without the network: the model's size goes by in `duration`, then comes a tiny file.
public struct FakeTransfer: ModelTransfer {
    private let duration: Duration

    public init(duration: Duration) { self.duration = duration }

    public func start(_ model: TranslationModel, report: @escaping @MainActor (TransferEvent) -> Void) {
        Task {
            let steps = 20
            for step in 1...steps {
                try! await Task.sleep(for: duration / steps)
                report(.received(model.size * Int64(step) / Int64(steps)))
            }
            let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
            try! Data("fake model".utf8).write(to: file)
            report(.finished(file))
        }
    }
}
#endif
