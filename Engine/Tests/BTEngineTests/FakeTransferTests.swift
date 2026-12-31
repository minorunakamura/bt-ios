import Foundation
import Testing

@testable import BTEngine

@MainActor
struct FakeTransferTests {
    @Test func stoppedTransferGoesOnFromItsBytes() async throws {
        let transfer = FakeTransfer(duration: .milliseconds(400))
        var received: [Int64] = []
        var resumeData: Data?
        for await event in events(of: transfer, resumeData: nil) {
            switch event {
            case .received(let bytes):
                received.append(bytes)
                if received.count == 3 { transfer.stop(.small) }
            case .stopped(let data): resumeData = data
            default: Issue.record("\(event)")
            }
        }
        #expect(received.count == 3)

        var file: URL?
        for await event in events(of: transfer, resumeData: resumeData) {
            switch event {
            case .received(let bytes): received.append(bytes)
            case .finished(let url): file = url
            default: Issue.record("\(event)")
            }
        }
        // All steps once: none again, none left out.
        #expect(received.count == 20)
        #expect(received == received.sorted())
        #expect(received.last == 573_126_848)
        try FileManager.default.removeItem(at: #require(file))
    }

    @Test func onlyACorruptFileDoesNotMatchTheModel() async throws {
        let transfer = FakeTransfer(duration: .zero, result: .corrupt, failures: 1)
        for isCorrupt in [true, false] {
            for await event in events(of: transfer, resumeData: nil) {
                guard case .finished(let file) = event else { continue }
                #expect(FakeTransfer.model(like: .small).matches(file) == !isCorrupt)
                try FileManager.default.removeItem(at: file)
            }
        }
    }

    // Ends after the last event.
    private func events(of transfer: FakeTransfer, resumeData: Data?) -> AsyncStream<TransferEvent> {
        AsyncStream { events in
            transfer.start(.small, resumeData: resumeData, allowsExpensive: false) {
                events.yield($0)
                if case .received = $0 { return }
                events.finish()
            }
        }
    }
}
