import Foundation
import Testing

@testable import BTEngine

struct DownloadFailureTests {
    @Test(arguments: [404, 503, 301]) func anotherStatusThanSuccessIsTheServers(status: Int) {
        // Also with little space.
        #expect(DownloadFailure(error: nil, status: status, freeSpace: 10, remaining: 1000) == .server)
    }

    @Test func connectionThatEndsIsTheConnections() {
        #expect(DownloadFailure(error: URLError(.networkConnectionLost), status: 206, freeSpace: 1000, remaining: 1000) == .connection)
        #expect(DownloadFailure(error: URLError(.notConnectedToInternet), status: nil, freeSpace: 5000, remaining: 1000) == .connection)
    }

    @Test(arguments: [
        POSIXError(.ENOSPC),
        CocoaError(.fileWriteOutOfSpace),
        URLError(.cannotWriteToFile, userInfo: [NSUnderlyingErrorKey: POSIXError(.ENOSPC)]),
    ] as [any Error])
    func errorOfAFullDiskIsTheStorages(error: any Error) {
        #expect(DownloadFailure(error: error, status: 200, freeSpace: 5000, remaining: 1000) == .storage)
        #expect(DownloadFailure(error: error, status: nil, freeSpace: nil, remaining: 1000) == .storage)
    }

    @Test func lessSpaceThanWhatRemainsIsTheStorages() {
        #expect(DownloadFailure(error: URLError(.unknown), status: 200, freeSpace: 999, remaining: 1000) == .storage)
    }

    @Test func unknownSpaceIsNotTakenForTooLittle() {
        #expect(DownloadFailure(error: URLError(.timedOut), status: nil, freeSpace: nil, remaining: 1000) == .connection)
    }
}
