import Foundation
import Testing

@testable import BTEngine

// Remembers what it is told to fetch and stop. The test reports the events.
private final class ManualTransfer: ModelTransfer {
    var started: [TranslationModel] = []
    // What each start went on from.
    var resumeData: [Data?] = []
    var stopped: [TranslationModel] = []
    var report: (@MainActor (TransferEvent) -> Void)!

    func start(_ model: TranslationModel, resumeData: Data?, report: @escaping @MainActor (TransferEvent) -> Void) {
        started.append(model)
        self.resumeData.append(resumeData)
        self.report = report
    }

    func stop(_ model: TranslationModel) { stopped.append(model) }
}

@MainActor
struct ModelDownloadTests {
    private let transfer = ManualTransfer()
    // Not there until something is put in it.
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)

    @Test func startingFetchesTheModel() {
        let download = ModelDownload(.large, to: .temporaryDirectory, with: transfer)
        #expect(download.state == .notDownloaded)
        download.start()
        #expect(download.state == .downloading(received: 0))
        #expect(transfer.started == [.large])
    }

    @Test func startingAgainWhileItRunsFetchesNothingMore() {
        let download = ModelDownload(.small, to: .temporaryDirectory, with: transfer)
        download.start()
        transfer.report(.received(1000))
        download.start()
        #expect(download.state == .downloading(received: 1000))
        #expect(transfer.started == [.small])
    }

    @Test func showsHowMuchHasCome() {
        let download = ModelDownload(.small, to: .temporaryDirectory, with: transfer)
        download.start()
        transfer.report(.received(1000))
        #expect(download.state == .downloading(received: 1000))
        transfer.report(.received(2500))
        #expect(download.state == .downloading(received: 2500))
    }

    @Test func finishedFileIsPutInTheFolder() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let download = ModelDownload(.small, to: folder, with: transfer)
        download.start()
        let fetched = try fetchedFile()
        transfer.report(.finished(fetched))
        #expect(download.state == .downloaded)
        #expect(try String(contentsOf: folder.appending(path: "plamo-3-translate-0.8b-Q4_K_M.gguf"), encoding: .utf8) == "model")
        #expect(!FileManager.default.fileExists(atPath: fetched.path))
    }

    @Test func fileThatCannotBePutInTheFolderCanBeDownloadedAgain() throws {
        // A file is where the folder should be.
        let blocked = try fetchedFile()
        defer { try? FileManager.default.removeItem(at: blocked) }
        let download = ModelDownload(.small, to: blocked, with: transfer)
        download.start()
        let fetched = try fetchedFile()
        transfer.report(.finished(fetched))
        #expect(download.state == .notDownloaded)
        // Nothing would ever use it.
        #expect(!FileManager.default.fileExists(atPath: fetched.path))
        download.start()
        #expect(download.state == .downloading(received: 0))
        #expect(transfer.started == [.small, .small])
    }

    @Test func stoppingPausesTheDownload() {
        defer { try? FileManager.default.removeItem(at: folder) }
        let download = ModelDownload(.small, to: folder, with: transfer)
        download.start()
        transfer.report(.received(1000))
        download.stop()
        #expect(transfer.stopped == [.small])
        transfer.report(.stopped(resumeData: Data("rest".utf8)))
        #expect(download.state == .paused(received: 1000))
    }

    @Test func resumingGoesOnFromWhereItStopped() {
        defer { try? FileManager.default.removeItem(at: folder) }
        let download = pausedDownload()
        download.resume()
        #expect(download.state == .downloading(received: 1000))
        #expect(transfer.resumeData == [nil, Data("rest".utf8)])
        transfer.report(.received(1500))
        #expect(download.state == .downloading(received: 1500))
    }

    @Test func stoppedDownloadCanBeResumedByTheNextLaunch() {
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = pausedDownload()
        let next = ModelDownload(.small, to: folder, with: transfer)
        #expect(next.state == .paused(received: 1000))
        #expect(ModelDownload(.large, to: folder, with: transfer).state == .notDownloaded)
        next.resume()
        #expect(next.state == .downloading(received: 1000))
        #expect(transfer.resumeData == [nil, Data("rest".utf8)])
        // The app may end before the download does.
        #expect(ModelDownload(.small, to: folder, with: transfer).state == .paused(received: 1000))
    }

    @Test func discardedDownloadStartsFromTheBeginning() {
        defer { try? FileManager.default.removeItem(at: folder) }
        let download = pausedDownload()
        download.discard()
        #expect(download.state == .notDownloaded)
        #expect(ModelDownload(.small, to: folder, with: transfer).state == .notDownloaded)
        download.start()
        #expect(download.state == .downloading(received: 0))
        #expect(transfer.resumeData == [nil, nil])
    }

    @Test func finishedDownloadLeavesOnlyTheModel() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let download = pausedDownload()
        download.resume()
        transfer.report(.finished(try fetchedFile()))
        #expect(download.state == .downloaded)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["plamo-3-translate-0.8b-Q4_K_M.gguf"])
    }

    @Test func downloadRejectedFromTheBeginningIsNotStartedAgain() {
        let download = ModelDownload(.small, to: folder, with: transfer)
        download.start()
        transfer.report(.rejected)
        #expect(download.state == .notDownloaded)
        #expect(transfer.started == [.small])
    }

    @Test func rejectedResumeStartsFromTheBeginningOnce() {
        defer { try? FileManager.default.removeItem(at: folder) }
        let download = pausedDownload()
        download.resume()
        transfer.report(.rejected)
        #expect(download.state == .downloading(received: 0))
        #expect(transfer.resumeData == [nil, Data("rest".utf8), nil])
        #expect(ModelDownload(.small, to: folder, with: transfer).state == .notDownloaded)
        transfer.report(.rejected)
        #expect(download.state == .notDownloaded)
        #expect(transfer.started == [.small, .small, .small])
    }

    @Test func downloadStoppedWithoutResumeDataStartsFromTheBeginning() {
        defer { try? FileManager.default.removeItem(at: folder) }
        let download = pausedDownload()
        download.resume()
        download.stop()
        transfer.report(.stopped(resumeData: nil))
        #expect(download.state == .paused(received: 0))
        // Nothing is left of the first stop.
        #expect(ModelDownload(.small, to: folder, with: transfer).state == .notDownloaded)
        download.resume()
        #expect(download.state == .downloading(received: 0))
        #expect(transfer.resumeData == [nil, Data("rest".utf8), nil])
    }

    @Test func downloadRejectedBeforeItStopsIsNotStartedAgain() {
        defer { try? FileManager.default.removeItem(at: folder) }
        let download = pausedDownload()
        download.resume()
        download.stop()
        transfer.report(.rejected)
        #expect(download.state == .paused(received: 0))
        #expect(transfer.started == [.small, .small])
        #expect(ModelDownload(.small, to: folder, with: transfer).state == .notDownloaded)
    }

    @Test func downloadThatFinishesBeforeItStopsIsDownloaded() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let download = ModelDownload(.small, to: folder, with: transfer)
        download.start()
        download.stop()
        transfer.report(.finished(try fetchedFile()))
        #expect(download.state == .downloaded)
    }

    @Test func unreadableFileOfAStoppedDownloadIsLikeNone() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = pausedDownload()
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
            try Data("broken".utf8).write(to: file)
        }
        #expect(ModelDownload(.small, to: folder, with: transfer).state == .notDownloaded)
    }

    @Test func ignoresWhatDoesNotFitTheState() {
        let download = ModelDownload(.small, to: folder, with: transfer)
        download.stop()
        download.resume()
        #expect(download.state == .notDownloaded)
        download.start()
        download.discard()
        download.resume()
        #expect(download.state == .downloading(received: 0))
        #expect(transfer.started == [.small])
        #expect(transfer.stopped == [])
    }

    // Stopped after 1000 bytes.
    private func pausedDownload() -> ModelDownload {
        let download = ModelDownload(.small, to: folder, with: transfer)
        download.start()
        transfer.report(.received(1000))
        download.stop()
        transfer.report(.stopped(resumeData: Data("rest".utf8)))
        return download
    }

    private func fetchedFile() throws -> URL {
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try Data("model".utf8).write(to: file)
        return file
    }
}
