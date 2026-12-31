import Synchronization
import Testing

@testable import BTEngine

// Sent as "See <a>the docs</a>.", or "See the docs." as text alone.
private let linked: [InlineNode] = [
    .text("See "), .element(InlineElement(id: 1, kind: "a", children: [.text("the docs")])), .text("."),
]

// Loads the engines in order, the last one again and again, and counts.
private final class Loads: Sendable {
    let count = Mutex(0)
    private let engines: [FakeEngine]

    init(_ engines: FakeEngine...) { self.engines = engines }

    func next() -> FakeEngine {
        count.withLock { count in
            count += 1
            return engines[min(count, engines.count) - 1]
        }
    }
}

// The app goes to the background while this one computes: that makes it fail, and cancels the paragraph.
private struct BackgroundedEngine: TranslationEngine {
    let contextSize = 4096

    func tokenCount(_ prompt: [PromptPiece]) -> Int { 0 }

    func complete(
        prompt: [PromptPiece], temperature: Float, stop: [String], maxTokens: Int, onPartial: (@Sendable (String) -> Void)?
    ) async throws -> Completion {
        withUnsafeCurrentTask { $0?.cancel() }
        throw EngineError(description: "llama_process failed")
    }
}

@Test func failedParagraphIsTranslatedAgainAfterOneReload() async throws {
    let loads = Loads(FakeEngine(faults: [.init(.computation, times: 1)]))
    let owner = EngineOwner { loads.next() }
    #expect(try await owner.translate([.text("One.")]).nodes == [.text("［訳］One.")])
    #expect(loads.count.withLock { $0 } == 2)
}

@Test func paragraphThatKeepsFailingIsGivenUpAfterOneReload() async throws {
    let loads = Loads(FakeEngine(faults: [.init(.computation, text: "Bad")]))
    let owner = EngineOwner { loads.next() }
    await #expect(throws: EngineError.self) { try await owner.translate([.text("Bad one.")]) }
    #expect(loads.count.withLock { $0 } == 2)
    #expect(try await owner.translate([.text("Other.")]).nodes == [.text("［訳］Other.")])
    #expect(loads.count.withLock { $0 } == 2)
}

@Test func paragraphsThatFailTogetherShareOneReload() async throws {
    let loads = Loads(FakeEngine(faults: [.init(.computation)]), FakeEngine())
    let owner = EngineOwner { loads.next() }
    try await withThrowingTaskGroup(of: Void.self) { group in
        for i in 1...4 {
            group.addTask {
                let nodes = try await owner.translate([.text("Text \(i).")]).nodes
                #expect(nodes == [.text("［訳］Text \(i).")])
            }
        }
        try await group.waitForAll()
    }
    #expect(loads.count.withLock { $0 } == 2)
}

@Test func failedLoadFailsItsParagraphAndIsTriedAgainForTheNext() async throws {
    let count = Mutex(0)
    let owner = EngineOwner {
        // What LlamaEngine throws when it cannot load the model.
        if count.withLock({ $0 += 1; return $0 }) == 1 { throw EngineError(description: "no memory") }
        return FakeEngine()
    }
    await #expect(throws: EngineError.self) { try await owner.translate([.text("One.")]) }
    #expect(count.withLock { $0 } == 1)
    #expect(try await owner.translate([.text("Two.")]).nodes == [.text("［訳］Two.")])
    #expect(count.withLock { $0 } == 2)
}

@Test func paragraphThatFailsWithAReplacedEngineUsesTheNewOne() async throws {
    // The linked paragraph loses its tags twice, which takes a while, and fails only as text alone.
    let first = FakeEngine(
        characterDelay: .milliseconds(5),
        faults: [.init(.computation, text: "Bad"), .init(.tagMismatch), .init(.computation, text: "See the docs")])
    let loads = Loads(first, FakeEngine())
    let owner = EngineOwner { loads.next() }
    let (started, start) = AsyncStream.makeStream(of: Void.self)
    async let late = owner.translate(linked, preview: { _ in start.yield() })
    for await _ in started { break }
    #expect(try await owner.translate([.text("Bad one.")]).nodes == [.text("［訳］Bad one.")])
    #expect(try await late.nodes == [.text("［訳］See "), .element(id: 1, children: [.text("the docs")]), .text(".")])
    #expect(loads.count.withLock { $0 } == 2)
}

@Test func reloadAfterAFailureWaitsForTheRunningParagraph() async throws {
    let events = Mutex<[String]>([])
    let engine = FakeEngine(characterDelay: .milliseconds(5), faults: [.init(.computation, text: "Bad", times: 1)])
    let owner = EngineOwner {
        events.withLock { $0.append("load") }
        return engine
    }
    let (started, start) = AsyncStream.makeStream(of: Void.self)
    async let running = owner.translate([.text("One goes on for a while.")]) { text in
        events.withLock { $0.append(text) }
        start.yield()
    }
    for await _ in started { break }
    #expect(try await owner.translate([.text("Bad one.")]).nodes == [.text("［訳］Bad one.")])
    #expect(try await running.nodes == [.text("［訳］One goes on for a while.")])
    // The first paragraph showed all of its text before the second load.
    #expect(events.withLock { $0.filter { $0 == "load" }.count } == 2)
    #expect(events.withLock { $0.last } == "load")
}

@Test func tagMismatchDoesNotReload() async throws {
    let loads = Loads(FakeEngine(faults: [.init(.tagMismatch)]))
    let owner = EngineOwner { loads.next() }
    #expect(try await owner.translate(linked).nodes == [.text("［訳］See the docs.")])
    #expect(loads.count.withLock { $0 } == 1)
}

@Test func reloadOutlivesTheParagraphThatStartedIt() async throws {
    let loads = Loads(FakeEngine(faults: [.init(.computation, times: 1)]))
    let (reloading, reload) = AsyncStream.makeStream(of: Void.self)
    let (gate, open) = AsyncStream.makeStream(of: Void.self)
    let owner = EngineOwner {
        let engine = loads.next()
        if loads.count.withLock({ $0 }) == 2 {
            reload.yield()
            for await _ in gate { break }
            try Task.checkCancellation()
        }
        return engine
    }
    let cancelled = Task { try await owner.translate([.text("One.")]) }
    for await _ in reloading { break }
    cancelled.cancel()
    open.yield()
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    #expect(try await owner.translate([.text("Two.")]).nodes == [.text("［訳］Two.")])
    #expect(loads.count.withLock { $0 } == 2)
}

@Test func releasedEngineIsLoadedAgainForTheNextParagraph() async throws {
    let loads = Loads(FakeEngine())
    let owner = EngineOwner { loads.next() }
    _ = try await owner.translate([.text("One.")])
    await owner.release()
    #expect(loads.count.withLock { $0 } == 1)
    #expect(try await owner.translate([.text("Two.")]).nodes == [.text("［訳］Two.")])
    #expect(loads.count.withLock { $0 } == 2)
}

@Test func releaseWaitsForTheRunningParagraphBeforeTheNextLoad() async throws {
    let events = Mutex<[String]>([])
    let owner = EngineOwner {
        events.withLock { $0.append("load") }
        return FakeEngine(characterDelay: .milliseconds(5))
    }
    let (started, start) = AsyncStream.makeStream(of: Void.self)
    async let running = owner.translate([.text("One goes on for a while.")]) { text in
        events.withLock { $0.append(text) }
        start.yield()
    }
    for await _ in started { break }
    await owner.release()
    await owner.release()
    #expect(try await owner.translate([.text("Two.")]).nodes == [.text("［訳］Two.")])
    #expect(try await running.nodes == [.text("［訳］One goes on for a while.")])
    // The first paragraph showed all of its text before the second load.
    #expect(events.withLock { $0.filter { $0 == "load" }.count } == 2)
    #expect(events.withLock { $0.last } == "load")
}

@Test func releaseDuringALoadKeepsItForTheParagraphThatWaits() async throws {
    let loads = Loads(FakeEngine())
    let (loading, load) = AsyncStream.makeStream(of: Void.self)
    let (gate, open) = AsyncStream.makeStream(of: Void.self)
    let owner = EngineOwner {
        let engine = loads.next()
        if loads.count.withLock({ $0 }) == 1 {
            load.yield()
            for await _ in gate { break }
        }
        return engine
    }
    async let one = owner.translate([.text("One.")])
    for await _ in loading { break }
    await owner.release()
    async let two = owner.translate([.text("Two.")])
    await owner.release()
    // Time for the second paragraph to start waiting.
    try await Task.sleep(for: .milliseconds(50))
    #expect(loads.count.withLock { $0 } == 1)
    open.yield()
    #expect(try await one.nodes == [.text("［訳］One.")])
    #expect(try await two.nodes == [.text("［訳］Two.")])
    #expect(loads.count.withLock { $0 } == 2)
}

@Test func paragraphCancelledWhileTheReleasedEngineIsInUseDoesNotReload() async throws {
    let loads = Loads(FakeEngine(characterDelay: .milliseconds(20)))
    let owner = EngineOwner { loads.next() }
    let (started, start) = AsyncStream.makeStream(of: Void.self)
    async let running = owner.translate(linked, preview: { _ in start.yield() })
    for await _ in started { break }
    await owner.release()
    let cancelled = Task { try await owner.translate([.text("Two.")]) }
    cancelled.cancel()
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    _ = try await running
    #expect(loads.count.withLock { $0 } == 1)
}

@Test func paragraphCancelledWhenComputingFailsDoesNotReload() async throws {
    let count = Mutex(0)
    let owner = EngineOwner {
        count.withLock { $0 += 1 }
        return BackgroundedEngine()
    }
    let cancelled = Task { try await owner.translate([.text("One.")]) }
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    #expect(count.withLock { $0 } == 1)
}
