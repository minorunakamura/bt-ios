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
