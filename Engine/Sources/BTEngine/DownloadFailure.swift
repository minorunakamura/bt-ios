import Foundation

// Why a download failed.
public enum DownloadFailure: Sendable, Equatable {
    case connection, server, storage
    // The whole file came, but it is not the model's.
    case corruptFile

    // status: what the server answered, if it did. Without an error, its answer is what failed.
    // freeSpace, remaining: in bytes, when it failed. A freeSpace of nil is unknown.
    init(error: (any Error)?, status: Int?, freeSpace: Int64?, remaining: Int64) {
        if let status, !(200..<300).contains(status) {
            self = .server
        } else if let error {
            self = isOutOfSpace(error) || freeSpace.map { $0 < remaining } == true ? .storage : .connection
        } else {
            self = .server
        }
    }
}

private func isOutOfSpace(_ error: any Error) -> Bool {
    let error = error as NSError
    switch (error.domain, error.code) {
    case (NSPOSIXErrorDomain, Int(ENOSPC)), (NSCocoaErrorDomain, NSFileWriteOutOfSpaceError): return true
    default: return error.underlyingErrors.contains(where: isOutOfSpace)
    }
}
