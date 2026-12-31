import Foundation
import Testing

@testable import BTEngine

// Remembers what it is told to fetch. The test reports the events.
private final class ManualTransfer: ModelTransfer {
    var started: [TranslationModel] = []
    var report: (@MainActor (TransferEvent) -> Void)!

    func start(_ model: TranslationModel, report: @escaping @MainActor (TransferEvent) -> Void) {
        started.append(model)
        self.report = report
    }
}

@MainActor
struct ModelDownloadTests {
    private let transfer = ManualTransfer()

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
        // The folder is not there yet.
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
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

    private func fetchedFile() throws -> URL {
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try Data("model".utf8).write(to: file)
        return file
    }
}
