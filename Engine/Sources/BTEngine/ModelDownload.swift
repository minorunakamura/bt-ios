import Foundation
import Observation

// Fetches a model's file. The only part of a download that is replaced (FakeTransfer in debug builds).
@MainActor
public protocol ModelTransfer {
    // resumeData: from an earlier .stopped, to go on from there. nil: from the beginning.
    func start(_ model: TranslationModel, resumeData: Data?, report: @escaping @MainActor (TransferEvent) -> Void)
    // Ends with .stopped, unless another last event comes first.
    func stop(_ model: TranslationModel)
}

// The last event of a transfer is .finished, .stopped or .rejected.
public enum TransferEvent: Sendable {
    // The bytes so far, with those from before it was resumed.
    case received(Int64)
    // The whole file. Whoever gets the event moves it away.
    case finished(URL)
    // nil: it cannot be resumed.
    case stopped(resumeData: Data?)
    // The server answered with an error, or the resume data is of no use.
    case rejected
}

// The download of one model, from the start to the file in its folder.
@MainActor
@Observable
public final class ModelDownload {
    public enum State: Sendable, Equatable {
        case notDownloaded
        case downloading(received: Int64)
        case paused(received: Int64)
        case downloaded
    }

    public let model: TranslationModel
    public private(set) var state = State.notDownloaded
    @ObservationIgnored private let transfer: any ModelTransfer
    @ObservationIgnored private let folder: URL

    // What the running or stopped download goes on from. nil: the beginning.
    @ObservationIgnored private var partial: Partial?

    // Whether the latest download was told to stop.
    @ObservationIgnored private var isStopping = false

    // What is kept in a file, so that the next launch can go on too.
    private struct Partial: Codable {
        let resumeData: Data
        let received: Int64
    }

    public init(_ model: TranslationModel, to folder: URL, with transfer: any ModelTransfer) {
        self.model = model
        self.folder = folder
        self.transfer = transfer
        // One that cannot be read is like none.
        partial = (try? Data(contentsOf: partialFile)).flatMap { try? JSONDecoder().decode(Partial.self, from: $0) }
        if let partial { state = .paused(received: partial.received) }
    }

    // Must not look like a model: the app takes any .gguf for one.
    private var partialFile: URL { folder.appending(path: model.url.lastPathComponent + ".partial") }

    public func start() {
        guard state == .notDownloaded else { return }
        fetch(from: 0)
    }

    public func stop() {
        guard case .downloading = state else { return }
        isStopping = true
        transfer.stop(model)
    }

    public func resume() {
        guard case .paused(let received) = state else { return }
        fetch(from: received)
    }

    // Gives up what has come so far.
    public func discard() {
        guard case .paused = state else { return }
        keep(nil)
        state = .notDownloaded
    }

    private func fetch(from received: Int64) {
        isStopping = false
        state = .downloading(received: received)
        transfer.start(model, resumeData: partial?.resumeData) { self.receive($0) }
    }

    // Without the file, it can still be resumed until the app ends.
    private func keep(_ partial: Partial?) {
        self.partial = partial
        try? FileManager.default.removeItem(at: partialFile)
        guard let partial else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(partial).write(to: partialFile)
    }

    private func receive(_ event: TransferEvent) {
        switch event {
        case .received(let bytes): state = .downloading(received: bytes)
        case .finished(let file):
            keep(nil)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: file, to: folder.appending(path: model.url.lastPathComponent))
                state = .downloaded
            } catch {
                try? FileManager.default.removeItem(at: file)
                state = .notDownloaded
            }
        case .stopped(let resumeData):
            guard case .downloading(let received) = state else { return }
            keep(resumeData.map { Partial(resumeData: $0, received: received) })
            state = .paused(received: partial?.received ?? 0)
        case .rejected:
            // Whoever stopped it does not want it started again.
            if isStopping { return receive(.stopped(resumeData: nil)) }
            guard partial != nil else { return state = .notDownloaded }
            keep(nil)
            fetch(from: 0)
        }
    }
}
