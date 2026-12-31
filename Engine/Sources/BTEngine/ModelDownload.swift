import Foundation
import Observation

// Fetches a model's file. The only part of a download that is replaced (FakeTransfer in debug builds).
@MainActor
public protocol ModelTransfer {
    // resumeData: from an earlier .stopped or .failed, to go on from there. nil: from the beginning.
    // allowsExpensive: whether it may use an expensive connection. If not, it waits while there is no other.
    func start(
        _ model: TranslationModel, resumeData: Data?, allowsExpensive: Bool,
        report: @escaping @MainActor (TransferEvent) -> Void)
    // Ends with .stopped, unless another last event comes first.
    func stop(_ model: TranslationModel)
    // Takes over what an earlier launch started. nil: there is nothing.
    func reconnect(_ model: TranslationModel, report: @escaping @MainActor (TransferEvent) -> Void) -> EarlierTransfer?
    // Deletes the bytes the resume data goes on from.
    func discard(_ resumeData: Data)
}

// A transfer that went on without the app.
public struct EarlierTransfer: Sendable {
    let received: Int64
    let allowsExpensive: Bool
    // nil: it still runs, and its events are reported.
    let last: TransferEvent?

    public init(received: Int64, allowsExpensive: Bool, last: TransferEvent?) {
        self.received = received
        self.allowsExpensive = allowsExpensive
        self.last = last
    }
}

// The last event of a transfer is .finished, .stopped, .failed or .rejected.
public enum TransferEvent: Sendable {
    // The bytes so far, with those from before it was resumed.
    case received(Int64)
    // The whole file. It must stay there after the report returns: it is checked first, then moved away or deleted.
    case finished(URL)
    // nil: it cannot be resumed.
    case stopped(resumeData: Data?)
    // nil: it cannot be resumed.
    case failed(any Error, resumeData: Data?)
    // The server answered with an error, or the resume data is of no use (nil).
    case rejected(status: Int?)
}

// Not in the device's backups: a model is large and can be downloaded again.
public func makeModelFolder(_ folder: URL) throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var folder = folder
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try folder.setResourceValues(values)
}

// The download of one model, from the start to the file in its folder.
@MainActor
@Observable
public final class ModelDownload {
    public enum State: Sendable, Equatable {
        case notDownloaded
        case downloading(received: Int64)
        case paused(received: Int64)
        case failed(DownloadFailure, received: Int64)
        // The whole file came. Is it the model's?
        case checking
        case downloaded
    }

    // What keeps a download from starting.
    public enum Obstacle: Sendable {
        case notEnoughSpace
        // Until allowExpensiveConnection().
        case expensiveConnection
    }

    public let model: TranslationModel
    public private(set) var state = State.notDownloaded
    @ObservationIgnored private let transfer: any ModelTransfer
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let freeSpace: @MainActor () -> Int64?
    @ObservationIgnored private let isExpensive: @MainActor () -> Bool

    // What the running or stopped download goes on from. nil: the beginning.
    @ObservationIgnored private var partial: Partial?

    // Whether the user agreed to use an expensive connection.
    @ObservationIgnored private var allowsExpensive = false

    // Whether the latest download was told to stop.
    @ObservationIgnored private var isStopping = false

    // What is kept in a file, so that the next launch can go on too.
    private struct Partial: Codable {
        let resumeData: Data
        let received: Int64
        var allowsExpensive: Bool
    }

    // freeSpace: in bytes, nil if unknown. isExpensive: whether the connection is.
    public init(
        _ model: TranslationModel, to folder: URL, with transfer: any ModelTransfer,
        freeSpace: @escaping @MainActor () -> Int64?, isExpensive: @escaping @MainActor () -> Bool
    ) {
        self.model = model
        self.folder = folder
        self.transfer = transfer
        self.freeSpace = freeSpace
        self.isExpensive = isExpensive
        // One that cannot be read is like none.
        partial = (try? Data(contentsOf: partialFile)).flatMap { try? JSONDecoder().decode(Partial.self, from: $0) }
        allowsExpensive = partial?.allowsExpensive ?? false
        if let partial { state = .paused(received: partial.received) }
        // Before the stopped one: what it was resumed from is still there.
        if let earlier = transfer.reconnect(model, report: { self.receive($0) }) {
            allowsExpensive = earlier.allowsExpensive
            // A resumed one counts from 0 until the server answers.
            state = .downloading(received: max(earlier.received, partial?.received ?? 0))
            if let last = earlier.last { receive(last) }
        }
    }

    // In bytes, what a start or a resume would fetch.
    public var remaining: Int64 {
        switch state {
        case .notDownloaded: model.size
        case .downloading(let received), .paused(let received), .failed(_, let received): model.size - received
        case .checking, .downloaded: 0
        }
    }

    // Must not look like a model: the app takes any .gguf for one.
    private var partialFile: URL { folder.appending(path: model.url.lastPathComponent + ".partial") }

    // The user agrees to use one, until the download is discarded.
    public func allowExpensiveConnection() {
        allowsExpensive = true
        partial?.allowsExpensive = true
        save()
    }

    // Whether only an expensive connection is there for a download that may not use it.
    public var isWaitingForWiFi: Bool {
        guard case .downloading = state else { return false }
        return !allowsExpensive && isExpensive()
    }

    // nil: nothing keeps it from starting.
    @discardableResult public func start() -> Obstacle? {
        guard state == .notDownloaded else { return nil }
        return fetchUnlessBlocked(from: 0)
    }

    public func stop() {
        guard case .downloading = state else { return }
        isStopping = true
        transfer.stop(model)
    }

    // Also tries a failed one again.
    @discardableResult public func resume() -> Obstacle? {
        switch state {
        case .paused(let received), .failed(_, let received): return fetchUnlessBlocked(from: received)
        default: return nil
        }
    }

    // Gives up what has come so far.
    public func discard() {
        switch state {
        case .paused, .failed:
            if let partial { transfer.discard(partial.resumeData) }
            keep(nil)
            allowsExpensive = false
            state = .notDownloaded
        default: return
        }
    }

    private func fetchUnlessBlocked(from received: Int64) -> Obstacle? {
        if let freeSpace = freeSpace(), freeSpace < remaining { return .notEnoughSpace }
        if isExpensive(), !allowsExpensive { return .expensiveConnection }
        fetch(from: received)
        return nil
    }

    private func fetch(from received: Int64) {
        isStopping = false
        state = .downloading(received: received)
        transfer.start(model, resumeData: partial?.resumeData, allowsExpensive: allowsExpensive) { self.receive($0) }
    }

    // Without the file, it can still be resumed until the app ends.
    private func keep(_ resumeData: Data?) {
        if let resumeData, case .downloading(let received) = state {
            partial = Partial(resumeData: resumeData, received: received, allowsExpensive: allowsExpensive)
        } else {
            partial = nil
        }
        save()
    }

    private func save() {
        try? FileManager.default.removeItem(at: partialFile)
        guard let partial else { return }
        try? makeModelFolder(folder)
        try? JSONEncoder().encode(partial).write(to: partialFile)
    }

    private func finish(with file: URL, isTheModels: Bool) {
        guard isTheModels else {
            try? FileManager.default.removeItem(at: file)
            return fail(.corruptFile, resumeData: nil)
        }
        do {
            try makeModelFolder(folder)
            try FileManager.default.moveItem(at: file, to: folder.appending(path: model.url.lastPathComponent))
            state = .downloaded
        } catch {
            try? FileManager.default.removeItem(at: file)
            state = .notDownloaded
        }
    }

    private func fail(_ failure: DownloadFailure, resumeData: Data?) {
        keep(resumeData)
        let received = partial?.received ?? 0
        // Whoever stopped it is not told of a failure.
        state = isStopping ? .paused(received: received) : .failed(failure, received: received)
    }

    private func receive(_ event: TransferEvent) {
        switch event {
        case .received(let bytes): state = .downloading(received: bytes)
        case .finished(let file):
            keep(nil)
            state = .checking
            Task {
                let isTheModels = await Task.detached { [model] in model.matches(file) }.value
                finish(with: file, isTheModels: isTheModels)
            }
        case .stopped(let resumeData):
            keep(resumeData)
            state = .paused(received: partial?.received ?? 0)
        case .failed(let error, let resumeData):
            fail(DownloadFailure(error: error, status: nil, freeSpace: freeSpace(), remaining: remaining), resumeData: resumeData)
        case .rejected(let status):
            // Whoever stopped it does not want it started again.
            if isStopping { return receive(.stopped(resumeData: nil)) }
            guard partial != nil else {
                return fail(DownloadFailure(error: nil, status: status, freeSpace: freeSpace(), remaining: remaining), resumeData: nil)
            }
            keep(nil)
            fetch(from: 0)
        }
    }
}
