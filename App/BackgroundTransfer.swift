import BTEngine
import Foundation

// The real transfer: the system downloads, also while the app is in the background or not running.
@MainActor
final class BackgroundTransfer: NSObject, ModelTransfer {
    // The system may have only one session of this name.
    static let shared = BackgroundTransfer()

    // Called when the system has told all it launched or woke the app for.
    var onEventsFinished: (() -> Void)?

    private var session: URLSession!
    // By the model's name, until the last event is reported.
    private var transfers: [String: Transfer] = [:]
    // Whether all transfers of earlier launches are in `transfers`.
    private var hasLooked = false

    private struct Transfer {
        let task: URLSessionDownloadTask
        // nil: nobody is there to be told yet. The last event is kept for whoever reconnects.
        var report: (@MainActor (TransferEvent) -> Void)?
        var last: TransferEvent?
        // Why the whole file could not be kept.
        var fileError: (any Error)?
    }

    private override init() {
        super.init()
        session = URLSession(
            configuration: .background(withIdentifier: "io.github.minorunakamura.bt.models"), delegate: self, delegateQueue: .main)
    }

    // Finds what earlier launches started. Before this, reconnect() misses it.
    func look() async {
        // Asking for its name adds it.
        for task in await session.allTasks { _ = name(of: task) }
        hasLooked = true
    }

    func reconnect(_ model: TranslationModel, report: @escaping @MainActor (TransferEvent) -> Void) -> EarlierTransfer? {
        let file = uncheckedFile(model.name)
        if FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) {
            // Its task may still have to tell that it is done.
            transfers[model.name] = nil
            return EarlierTransfer(received: model.size, allowsExpensive: false, last: .finished(file))
        }
        guard let transfer = transfers[model.name] else { return nil }
        transfers[model.name]?.report = report
        if transfer.last != nil { transfers[model.name] = nil }
        return EarlierTransfer(
            received: transfer.task.countOfBytesReceived,
            allowsExpensive: transfer.task.originalRequest?.allowsExpensiveNetworkAccess ?? false, last: transfer.last)
    }

    func start(
        _ model: TranslationModel, resumeData: Data?, allowsExpensive: Bool,
        report: @escaping @MainActor (TransferEvent) -> Void
    ) {
        let task: URLSessionDownloadTask
        if let resumeData {
            guard let resumed = self.task(resuming: resumeData, allowsExpensive: allowsExpensive) else {
                return report(.rejected(status: nil))
            }
            task = resumed
        } else {
            var request = URLRequest(url: model.url)
            request.allowsExpensiveNetworkAccess = allowsExpensive
            task = session.downloadTask(with: request)
        }
        task.taskDescription = model.name
        transfers[model.name] = Transfer(task: task, report: report)
        task.resume()
    }

    func stop(_ model: TranslationModel) {
        // The resume data also comes with the task's error.
        transfers[model.name]?.task.cancel { _ in }
    }

    func discard(_ resumeData: Data) {
        // The bytes are in a file of the system's naming, which goes with a task made to resume it.
        task(resuming: resumeData, allowsExpensive: false)?.cancel()
    }

    #if DEBUG
    // Ends and deletes what earlier launches started.
    func discardAll() async {
        for task in await session.allTasks { task.cancel() }
        transfers = [:]
        hasLooked = true
        for model in [TranslationModel.small, .large] { try? FileManager.default.removeItem(at: uncheckedFile(model.name)) }
    }
    #endif

    // nil: the data is of no use.
    private func task(resuming data: Data, allowsExpensive: Bool) -> URLSessionDownloadTask? {
        // Anything but a property list would crash the app.
        guard (try? PropertyListSerialization.propertyList(from: data, format: nil)) is [String: Any],
            let data = allowsExpensive ? allowingExpensive(data) : data
        else { return nil }
        let task = session.downloadTask(withResumeData: data)
        // Without one the system could not read the data.
        return task.originalRequest == nil ? nil : task
    }

    // The name of the task's model. nil: the task is none of `transfers`.
    private func name(of task: URLSessionTask) -> String? {
        guard let name = task.taskDescription, let task = task as? URLSessionDownloadTask else { return nil }
        if !hasLooked, transfers[name] == nil { transfers[name] = Transfer(task: task) }
        return transfers[name]?.task.taskIdentifier == task.taskIdentifier ? name : nil
    }

    // The whole file until it is checked, also by the next launch. Must not look like a model: the app takes any .gguf for one.
    private func uncheckedFile(_ name: String) -> URL { modelFolder.appending(path: name + ".unchecked") }

    private func received(_ bytes: Int64, by task: URLSessionTask) {
        guard let name = name(of: task), isAccepted(task) else { return }
        transfers[name]?.report?(.received(bytes))
    }

    private func keep(_ location: URL, of task: URLSessionTask) {
        // The server's answer to a request it rejects comes as a file too.
        guard let name = name(of: task), isAccepted(task) else { return }
        let file = uncheckedFile(name)
        do {
            try makeModelFolder(modelFolder)
            try? FileManager.default.removeItem(at: file)
            try FileManager.default.moveItem(at: location, to: file)
        } catch {
            transfers[name]?.fileError = error
        }
    }

    private func complete(_ task: URLSessionTask, _ error: (any Error)?) {
        guard let name = name(of: task), let transfer = transfers[name] else { return }
        let last: TransferEvent
        if let error = error ?? transfer.fileError {
            let resumeData = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data
            // Also when the user ended the app in the app switcher. Only the next launch is told then.
            let isStopped = (error as? URLError)?.code == .cancelled
            last = isStopped ? .stopped(resumeData: resumeData) : .failed(error, resumeData: resumeData)
        } else if isAccepted(task) {
            last = .finished(uncheckedFile(name))
        } else {
            last = .rejected(status: (task.response as? HTTPURLResponse)?.statusCode)
        }
        guard let report = transfer.report else {
            transfers[name]?.last = last
            return
        }
        transfers[name] = nil
        report(last)
    }

    private func isAccepted(_ task: URLSessionTask) -> Bool {
        (task.response as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false
    }
}

// On the main queue, as the session was told.
extension BackgroundTransfer: URLSessionDownloadDelegate {
    nonisolated func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        MainActor.assumeIsolated { received(totalBytesWritten, by: downloadTask) }
    }

    // The system deletes the file when this returns.
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        MainActor.assumeIsolated { keep(location, of: downloadTask) }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        MainActor.assumeIsolated { complete(task, error) }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        MainActor.assumeIsolated {
            onEventsFinished?()
            onEventsFinished = nil
        }
    }
}

// A resumed task keeps the requests in its resume data, with what they were allowed. No API changes that, so this changes
// the data, whose form is not documented: archives of the two requests in an archived dictionary. nil: not of that form.
private func allowingExpensive(_ resumeData: Data) -> Data? {
    guard var values = unarchived([NSDictionary.self, NSString.self, NSNumber.self, NSData.self], from: resumeData) as? [String: Any]
    else { return nil }
    for key in ["NSURLSessionResumeOriginalRequest", "NSURLSessionResumeCurrentRequest"] {
        guard let data = values[key] as? Data, var request = unarchived([NSURLRequest.self], from: data) as? URLRequest
        else { return nil }
        request.allowsExpensiveNetworkAccess = true
        values[key] = archived(request)
    }
    return archived(values)
}

// Not NSKeyedArchiver's own key, "root".
private let archiveKey = "NSKeyedArchiveRootObjectKey"

private func unarchived(_ classes: [AnyClass], from data: Data) -> Any? {
    guard let unarchiver = try? NSKeyedUnarchiver(forReadingFrom: data) else { return nil }
    return try? unarchiver.decodeTopLevelObject(of: classes, forKey: archiveKey)
}

private func archived(_ value: Any) -> Data {
    let archiver = NSKeyedArchiver(requiringSecureCoding: true)
    archiver.encode(value, forKey: archiveKey)
    return archiver.encodedData
}
