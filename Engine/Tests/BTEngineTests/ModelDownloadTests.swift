import Foundation
import Testing

@testable import BTEngine

// Remembers what it is told to fetch and stop. The test reports the events.
private final class ManualTransfer: ModelTransfer {
    var started: [TranslationModel] = []
    // What each start went on from.
    var resumeData: [Data?] = []
    // Whether each start may use an expensive connection.
    var allowsExpensive: [Bool] = []
    var stopped: [TranslationModel] = []
    // What an earlier launch left, by the model's name.
    var earlier: [String: EarlierTransfer] = [:]
    var discarded: [Data] = []
    var report: (@MainActor (TransferEvent) -> Void)!

    func start(
        _ model: TranslationModel, resumeData: Data?, allowsExpensive: Bool,
        report: @escaping @MainActor (TransferEvent) -> Void
    ) {
        started.append(model)
        self.resumeData.append(resumeData)
        self.allowsExpensive.append(allowsExpensive)
        self.report = report
    }

    func stop(_ model: TranslationModel) { stopped.append(model) }

    func reconnect(_ model: TranslationModel, report: @escaping @MainActor (TransferEvent) -> Void) -> EarlierTransfer? {
        guard let transfer = earlier.removeValue(forKey: model.name) else { return nil }
        self.report = report
        return transfer
    }

    func discard(_ resumeData: Data) { discarded.append(resumeData) }
}

// What the device says of itself, as the test sets it.
@MainActor
private final class Device {
    var freeSpace: Int64?
    var isExpensive = false
}

private extension ModelDownload {
    convenience init(_ model: TranslationModel, to folder: URL, with transfer: any ModelTransfer, on device: Device = Device()) {
        self.init(
            model, to: folder, with: transfer,
            freeSpace: { device.freeSpace }, isExpensive: { device.isExpensive })
    }
}

@MainActor
struct ModelDownloadTests {
    private let transfer = ManualTransfer()
    private let small = model(like: .small)
    private let large = model(like: .large)
    private let device = Device()
    // Not there until something is put in it.
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)

    @Test func startingFetchesTheModel() {
        let download = ModelDownload(large, to: .temporaryDirectory, with: transfer)
        #expect(download.state == .notDownloaded)
        download.start()
        #expect(download.state == .downloading(received: 0))
        #expect(transfer.started == [large])
    }

    @Test func startingAgainWhileItRunsFetchesNothingMore() {
        let download = ModelDownload(small, to: .temporaryDirectory, with: transfer)
        download.start()
        transfer.report(.received(1000))
        download.start()
        #expect(download.state == .downloading(received: 1000))
        #expect(transfer.started == [small])
    }

    @Test func showsHowMuchHasCome() {
        let download = ModelDownload(small, to: .temporaryDirectory, with: transfer)
        download.start()
        transfer.report(.received(1000))
        #expect(download.state == .downloading(received: 1000))
        transfer.report(.received(2500))
        #expect(download.state == .downloading(received: 2500))
    }

    @Test func finishedFileIsPutInTheFolder() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let download = ModelDownload(small, to: folder, with: transfer)
        download.start()
        let fetched = try fetchedFile()
        transfer.report(.finished(fetched))
        #expect(download.state == .checking)
        await check(of: download)
        #expect(download.state == .downloaded)
        #expect(try Data(contentsOf: folder.appending(path: "plamo-3-translate-0.8b-Q4_K_M.gguf")).count == 5000)
        #expect(!FileManager.default.fileExists(atPath: fetched.path))
        #expect(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    }

    @Test func fileThatCannotBePutInTheFolderCanBeDownloadedAgain() async throws {
        // A file is where the folder should be.
        let blocked = try fetchedFile()
        defer { try? FileManager.default.removeItem(at: blocked) }
        let download = ModelDownload(small, to: blocked, with: transfer)
        download.start()
        let fetched = try fetchedFile()
        transfer.report(.finished(fetched))
        await check(of: download)
        #expect(download.state == .notDownloaded)
        // Nothing would ever use it.
        #expect(!FileManager.default.fileExists(atPath: fetched.path))
        download.start()
        #expect(download.state == .downloading(received: 0))
        #expect(transfer.started == [small, small])
    }

    @Test func stoppingPausesTheDownload() {
        defer { try? FileManager.default.removeItem(at: folder) }
        let download = ModelDownload(small, to: folder, with: transfer)
        download.start()
        transfer.report(.received(1000))
        download.stop()
        #expect(transfer.stopped == [small])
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
        let next = ModelDownload(small, to: folder, with: transfer)
        #expect(next.state == .paused(received: 1000))
        #expect(ModelDownload(large, to: folder, with: transfer).state == .notDownloaded)
        next.resume()
        #expect(next.state == .downloading(received: 1000))
        #expect(transfer.resumeData == [nil, Data("rest".utf8)])
        // The app may end before the download does.
        #expect(ModelDownload(small, to: folder, with: transfer).state == .paused(received: 1000))
    }

    @Test func discardedDownloadStartsFromTheBeginning() {
        defer { try? FileManager.default.removeItem(at: folder) }
        let download = pausedDownload()
        download.discard()
        #expect(download.state == .notDownloaded)
        #expect(transfer.discarded == [Data("rest".utf8)])
        #expect(ModelDownload(small, to: folder, with: transfer).state == .notDownloaded)
        download.start()
        #expect(download.state == .downloading(received: 0))
        #expect(transfer.resumeData == [nil, nil])
    }

    @Test func finishedDownloadLeavesOnlyTheModel() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let download = pausedDownload()
        download.resume()
        transfer.report(.finished(try fetchedFile()))
        await check(of: download)
        #expect(download.state == .downloaded)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["plamo-3-translate-0.8b-Q4_K_M.gguf"])
    }

    @Test(arguments: [503, nil]) func downloadRejectedFromTheBeginningFailsAndCanBeTriedAgain(status: Int?) {
        let download = ModelDownload(small, to: folder, with: transfer)
        download.start()
        transfer.report(.rejected(status: status))
        #expect(download.state == .failed(.server, received: 0))
        #expect(transfer.started == [small])
        download.resume()
        #expect(download.state == .downloading(received: 0))
        #expect(transfer.resumeData == [nil, nil])
    }

    @Test func rejectedResumeStartsFromTheBeginningOnce() {
        defer { try? FileManager.default.removeItem(at: folder) }
        let download = pausedDownload()
        download.resume()
        transfer.report(.rejected(status: 503))
        #expect(download.state == .downloading(received: 0))
        #expect(transfer.resumeData == [nil, Data("rest".utf8), nil])
        #expect(ModelDownload(small, to: folder, with: transfer).state == .notDownloaded)
        transfer.report(.rejected(status: 503))
        #expect(download.state == .failed(.server, received: 0))
        #expect(transfer.started == [small, small, small])
    }

    @Test func downloadStoppedWithoutResumeDataStartsFromTheBeginning() {
        defer { try? FileManager.default.removeItem(at: folder) }
        let download = pausedDownload()
        download.resume()
        download.stop()
        transfer.report(.stopped(resumeData: nil))
        #expect(download.state == .paused(received: 0))
        // Nothing is left of the first stop.
        #expect(ModelDownload(small, to: folder, with: transfer).state == .notDownloaded)
        download.resume()
        #expect(download.state == .downloading(received: 0))
        #expect(transfer.resumeData == [nil, Data("rest".utf8), nil])
    }

    @Test func downloadRejectedBeforeItStopsIsNotStartedAgain() {
        defer { try? FileManager.default.removeItem(at: folder) }
        let download = pausedDownload()
        download.resume()
        download.stop()
        transfer.report(.rejected(status: 503))
        #expect(download.state == .paused(received: 0))
        #expect(transfer.started == [small, small])
        #expect(ModelDownload(small, to: folder, with: transfer).state == .notDownloaded)
    }

    @Test func downloadThatFinishesBeforeItStopsIsDownloaded() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let download = ModelDownload(small, to: folder, with: transfer)
        download.start()
        download.stop()
        transfer.report(.finished(try fetchedFile()))
        await check(of: download)
        #expect(download.state == .downloaded)
    }

    @Test func unreadableFileOfAStoppedDownloadIsLikeNone() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = pausedDownload()
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
            try Data("broken".utf8).write(to: file)
        }
        #expect(ModelDownload(small, to: folder, with: transfer).state == .notDownloaded)
    }

    @Test func failedDownloadShowsWhyAndGoesOnFromWhereItEnded() {
        defer { try? FileManager.default.removeItem(at: folder) }
        let download = ModelDownload(small, to: folder, with: transfer)
        download.start()
        transfer.report(.received(1000))
        transfer.report(.failed(URLError(.networkConnectionLost), resumeData: Data("rest".utf8)))
        #expect(download.state == .failed(.connection, received: 1000))
        // The next launch can go on too. It does not know of the failure.
        #expect(ModelDownload(small, to: folder, with: transfer).state == .paused(received: 1000))
        download.resume()
        #expect(download.state == .downloading(received: 1000))
        #expect(transfer.resumeData == [nil, Data("rest".utf8)])
    }

    @Test func failedDownloadCanBeDiscarded() {
        defer { try? FileManager.default.removeItem(at: folder) }
        let download = ModelDownload(small, to: folder, with: transfer)
        download.start()
        transfer.report(.received(1000))
        transfer.report(.failed(URLError(.networkConnectionLost), resumeData: Data("rest".utf8)))
        download.discard()
        #expect(download.state == .notDownloaded)
        #expect(ModelDownload(small, to: folder, with: transfer).state == .notDownloaded)
    }

    @Test func failedDownloadWithoutResumeDataStartsFromTheBeginning() {
        let download = ModelDownload(small, to: folder, with: transfer)
        download.start()
        transfer.report(.received(1000))
        transfer.report(.failed(URLError(.networkConnectionLost), resumeData: nil))
        #expect(download.state == .failed(.connection, received: 0))
        download.resume()
        #expect(download.state == .downloading(received: 0))
        #expect(transfer.resumeData == [nil, nil])
    }

    // Whoever stopped it is not told of a failure.
    @Test func downloadThatFailsBeforeItStopsIsPaused() {
        defer { try? FileManager.default.removeItem(at: folder) }
        let download = ModelDownload(small, to: folder, with: transfer)
        download.start()
        transfer.report(.received(1000))
        download.stop()
        transfer.report(.failed(URLError(.networkConnectionLost), resumeData: Data("rest".utf8)))
        #expect(download.state == .paused(received: 1000))
        download.resume()
        #expect(transfer.resumeData == [nil, Data("rest".utf8)])
    }

    @Test func fileThatIsNotTheModelsIsDeletedAndFetchedFromTheBeginning() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let download = pausedDownload()
        download.resume()
        transfer.report(.received(5000))
        let fetched = try fetchedFile(Data(count: 5000))
        transfer.report(.finished(fetched))
        await check(of: download)
        #expect(download.state == .failed(.corruptFile, received: 0))
        #expect(!FileManager.default.fileExists(atPath: fetched.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == [])
        download.resume()
        #expect(download.state == .downloading(received: 0))
        #expect(transfer.resumeData == [nil, Data("rest".utf8), nil])
    }

    @Test func fileThatIsNotTheModelsAfterStoppingIsPaused() async throws {
        let download = ModelDownload(small, to: folder, with: transfer)
        download.start()
        download.stop()
        transfer.report(.finished(try fetchedFile(Data(count: 5000))))
        await check(of: download)
        #expect(download.state == .paused(received: 0))
    }

    @Test(arguments: [(3999, .storage), (4000, .connection)] as [(Int64, DownloadFailure)])
    func downloadThatFailsWithoutSpaceForTheRestFailsForTheStorage(freeSpace: Int64, failure: DownloadFailure) {
        let download = ModelDownload(small, to: folder, with: transfer, on: device)
        download.start()
        transfer.report(.received(1000))
        device.freeSpace = freeSpace
        transfer.report(.failed(URLError(.unknown), resumeData: nil))
        #expect(download.state == .failed(failure, received: 0))
    }

    @Test func downloadWithoutTheSpaceForItDoesNotStart() {
        let download = ModelDownload(small, to: folder, with: transfer, on: device)
        device.freeSpace = 4999
        #expect(download.start() == .notEnoughSpace)
        #expect(download.state == .notDownloaded)
        #expect(transfer.started == [])
        device.freeSpace = 5000
        #expect(download.start() == nil)
        #expect(transfer.started == [small])
    }

    @Test func resumingNeedsSpaceForTheRestOnly() {
        defer { try? FileManager.default.removeItem(at: folder) }
        let download = pausedDownload()
        device.freeSpace = 3999
        #expect(download.resume() == .notEnoughSpace)
        #expect(download.state == .paused(received: 1000))
        device.freeSpace = 4000
        #expect(download.resume() == nil)
        transfer.report(.failed(URLError(.networkConnectionLost), resumeData: Data("rest".utf8)))
        device.freeSpace = 3999
        #expect(download.resume() == .notEnoughSpace)
        #expect(download.state == .failed(.connection, received: 1000))
        #expect(transfer.started == [small, small])
    }

    @Test func expensiveConnectionIsAskedAboutOnce() {
        defer { try? FileManager.default.removeItem(at: folder) }
        let download = ModelDownload(small, to: folder, with: transfer, on: device)
        device.isExpensive = true
        #expect(download.start() == .expensiveConnection)
        #expect(download.start() == .expensiveConnection)
        #expect(download.state == .notDownloaded)
        #expect(transfer.started == [])

        download.allowExpensiveConnection()
        #expect(download.start() == nil)
        // Not even after the server made it start again.
        download.stop()
        transfer.report(.stopped(resumeData: Data("rest".utf8)))
        #expect(download.resume() == nil)
        transfer.report(.rejected(status: 503))
        #expect(transfer.allowsExpensive == [true, true, true])
    }

    @Test func littleSpaceComesBeforeAnExpensiveConnection() {
        let download = ModelDownload(small, to: folder, with: transfer, on: device)
        device.isExpensive = true
        device.freeSpace = 4999
        #expect(download.start() == .notEnoughSpace)
    }

    @Test func downloadStartedWithoutAskingIsAskedAboutWhenItGoesOn() {
        defer { try? FileManager.default.removeItem(at: folder) }
        let download = pausedDownload()
        device.isExpensive = true
        #expect(download.resume() == .expensiveConnection)
        #expect(download.state == .paused(received: 1000))
        download.allowExpensiveConnection()
        #expect(download.resume() == nil)
        #expect(transfer.allowsExpensive == [false, true])
        // The app may end before the download does.
        let next = ModelDownload(small, to: folder, with: transfer, on: device)
        #expect(next.resume() == nil)
        #expect(transfer.allowsExpensive == [false, true, true])
        // What is stopped again is still allowed.
        transfer.report(.failed(URLError(.networkConnectionLost), resumeData: Data("rest".utf8)))
        #expect(ModelDownload(small, to: folder, with: transfer, on: device).resume() == nil)
    }

    @Test func discardingForgetsWhatWasAllowed() {
        defer { try? FileManager.default.removeItem(at: folder) }
        let download = pausedDownload()
        download.allowExpensiveConnection()
        download.discard()
        device.isExpensive = true
        #expect(download.start() == .expensiveConnection)
    }

    @Test func onlyADownloadThatIsNotAllowedWaitsForWiFi() {
        defer { try? FileManager.default.removeItem(at: folder) }
        let download = ModelDownload(small, to: folder, with: transfer, on: device)
        download.start()
        #expect(!download.isWaitingForWiFi)
        device.isExpensive = true
        #expect(download.isWaitingForWiFi)
        device.isExpensive = false
        #expect(!download.isWaitingForWiFi)
        device.isExpensive = true
        download.stop()
        transfer.report(.stopped(resumeData: Data("rest".utf8)))
        #expect(!download.isWaitingForWiFi)
        download.allowExpensiveConnection()
        download.resume()
        #expect(!download.isWaitingForWiFi)
    }

    @Test func runningTransferOfAnEarlierLaunchIsTakenOver() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        transfer.earlier["0.8B"] = EarlierTransfer(received: 2000, allowsExpensive: false, last: nil)
        let download = ModelDownload(small, to: folder, with: transfer)
        #expect(download.state == .downloading(received: 2000))
        #expect(ModelDownload(large, to: folder, with: transfer).state == .notDownloaded)
        download.start()
        #expect(transfer.started == [])
        transfer.report(.received(2500))
        #expect(download.state == .downloading(received: 2500))
        transfer.report(.finished(try fetchedFile()))
        await check(of: download)
        #expect(download.state == .downloaded)
    }

    @Test(arguments: [false, true]) func transferThatIsTakenOverKeepsWhatWasAllowed(allowsExpensive: Bool) {
        defer { try? FileManager.default.removeItem(at: folder) }
        device.isExpensive = true
        transfer.earlier["0.8B"] = EarlierTransfer(received: 2000, allowsExpensive: allowsExpensive, last: nil)
        let download = ModelDownload(small, to: folder, with: transfer, on: device)
        #expect(download.isWaitingForWiFi == !allowsExpensive)
        download.stop()
        #expect(transfer.stopped == [small])
        transfer.report(.stopped(resumeData: Data("rest".utf8)))
        #expect(download.resume() == (allowsExpensive ? nil : .expensiveConnection))
    }

    // A resumed transfer that still runs leaves the file it was resumed from.
    @Test func runningTransferComesBeforeTheStoppedDownload() {
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = pausedDownload()
        transfer.earlier["0.8B"] = EarlierTransfer(received: 2000, allowsExpensive: false, last: nil)
        let download = ModelDownload(small, to: folder, with: transfer)
        #expect(download.state == .downloading(received: 2000))
        // It can still be rejected, and is fetched from the beginning then.
        transfer.report(.rejected(status: 503))
        #expect(download.state == .downloading(received: 0))
        #expect(transfer.resumeData == [nil, nil])
    }

    // As while it waits for Wi-Fi.
    @Test func resumedTransferWithoutAnAnswerKeepsWhatHadCome() {
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = pausedDownload()
        transfer.earlier["0.8B"] = EarlierTransfer(received: 0, allowsExpensive: false, last: nil)
        let download = ModelDownload(small, to: folder, with: transfer)
        #expect(download.state == .downloading(received: 1000))
        transfer.report(.stopped(resumeData: Data("rest".utf8)))
        #expect(download.state == .paused(received: 1000))
    }

    @Test func resumedTransferRejectedWithoutTheAppStartsFromTheBeginning() {
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = pausedDownload()
        transfer.earlier["0.8B"] = EarlierTransfer(received: 0, allowsExpensive: false, last: .rejected(status: 403))
        let download = ModelDownload(small, to: folder, with: transfer)
        #expect(download.state == .downloading(received: 0))
        #expect(transfer.resumeData == [nil, nil])
    }

    @Test func wholeFileOfAnEarlierLaunchIsChecked() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let fetched = try fetchedFile()
        transfer.earlier["0.8B"] = EarlierTransfer(received: 5000, allowsExpensive: false, last: .finished(fetched))
        let download = ModelDownload(small, to: folder, with: transfer)
        #expect(download.state == .checking)
        await check(of: download)
        #expect(download.state == .downloaded)
        #expect(!FileManager.default.fileExists(atPath: fetched.path))
        #expect(transfer.started == [])
    }

    // As when the user ends the app in the app switcher.
    @Test(arguments: [("rest", 2000), (nil, 0)] as [(String?, Int64)])
    func transferThatStoppedWithoutTheAppIsPaused(rest: String?, received: Int64) {
        defer { try? FileManager.default.removeItem(at: folder) }
        let resumeData = rest.map { Data($0.utf8) }
        transfer.earlier["0.8B"] = EarlierTransfer(received: 2000, allowsExpensive: true, last: .stopped(resumeData: resumeData))
        let download = ModelDownload(small, to: folder, with: transfer, on: device)
        #expect(download.state == .paused(received: received))
        device.isExpensive = true
        #expect(download.resume() == nil)
        #expect(transfer.resumeData == [resumeData])
        #expect(transfer.allowsExpensive == [true])
    }

    @Test func transferThatFailedWithoutTheAppShowsWhy() {
        defer { try? FileManager.default.removeItem(at: folder) }
        transfer.earlier["0.8B"] = EarlierTransfer(
            received: 2000, allowsExpensive: false, last: .failed(URLError(.networkConnectionLost), resumeData: Data("rest".utf8)))
        #expect(ModelDownload(small, to: folder, with: transfer).state == .failed(.connection, received: 2000))
        // The next launch can go on.
        #expect(ModelDownload(small, to: folder, with: transfer).state == .paused(received: 2000))
    }

    @Test func ignoresWhatDoesNotFitTheState() {
        let download = ModelDownload(small, to: folder, with: transfer)
        download.stop()
        download.resume()
        #expect(download.state == .notDownloaded)
        download.start()
        download.discard()
        download.resume()
        #expect(download.state == .downloading(received: 0))
        #expect(transfer.started == [small])
        #expect(transfer.stopped == [])
    }

    private func check(of download: ModelDownload) async {
        for await state in Observations({ download.state }) where state != .checking { return }
    }

    // Stopped after 1000 bytes.
    private func pausedDownload() -> ModelDownload {
        let download = ModelDownload(small, to: folder, with: transfer, on: device)
        download.start()
        transfer.report(.received(1000))
        download.stop()
        transfer.report(.stopped(resumeData: Data("rest".utf8)))
        return download
    }

    private func fetchedFile(_ contents: Data = Data(repeating: UInt8(ascii: "m"), count: 5000)) throws -> URL {
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try contents.write(to: file)
        return file
    }

    // With a file of 5000 "m", its SHA-256 from shasum.
    private static func model(like model: TranslationModel) -> TranslationModel {
        TranslationModel(
            name: model.name, url: model.url, size: 5000, sha256: "287a37218b439c358f60e339ea02b94a30c3aded166421bb4774b31b25688d1b")
    }
}
