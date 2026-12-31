import Foundation
import Observation

// Fetches a model's file. The only part of a download that is replaced (FakeTransfer in debug builds).
@MainActor
public protocol ModelTransfer {
    func start(_ model: TranslationModel, report: @escaping @MainActor (TransferEvent) -> Void)
}

public enum TransferEvent: Sendable {
    // The bytes so far.
    case received(Int64)
    // The whole file. Whoever gets the event moves it away.
    case finished(URL)
}

// The download of one model, from the start to the file in its folder.
@MainActor
@Observable
public final class ModelDownload {
    public enum State: Sendable, Equatable {
        case notDownloaded
        case downloading(received: Int64)
        case downloaded
    }

    public let model: TranslationModel
    public private(set) var state = State.notDownloaded
    @ObservationIgnored private let transfer: any ModelTransfer
    @ObservationIgnored private let folder: URL

    public init(_ model: TranslationModel, to folder: URL, with transfer: any ModelTransfer) {
        self.model = model
        self.folder = folder
        self.transfer = transfer
    }

    public func start() {
        guard state == .notDownloaded else { return }
        state = .downloading(received: 0)
        transfer.start(model) { self.receive($0) }
    }

    private func receive(_ event: TransferEvent) {
        switch event {
        case .received(let bytes): state = .downloading(received: bytes)
        case .finished(let file):
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: file, to: folder.appending(path: model.url.lastPathComponent))
                state = .downloaded
            } catch {
                try? FileManager.default.removeItem(at: file)
                state = .notDownloaded
            }
        }
    }
}
