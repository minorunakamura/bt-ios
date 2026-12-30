import Synchronization
import Testing

@testable import BTEngine

// Sent as "See <a>the docs</a><sup></sup>.", or "See the docs[8]." as text alone.
private let nodes: [InlineNode] = [
    .text("See "), .element(InlineElement(id: 1, kind: "a", children: [.text("the docs")])),
    .element(InlineElement(id: 2, kind: "sup", children: [
        .element(InlineElement(id: 3, kind: "a", children: [.text("[8]")]))
    ])), .text("."),
]
private let footnote = RestoredNode.element(id: 2, children: [.element(id: 3, children: [.text("[8]")])])
private let marked: [RestoredNode] = [
    .text("［訳］See "), .element(id: 1, children: [.text("the docs")]), footnote, .text("."),
]

@Test func recordedTranslationIsRestoredAndPreviewed() async throws {
    let engine = FakeEngine(recorded: ["See <a>the docs</a><sup></sup>.": "<a>文書</a><sup></sup>を参照。"])
    let previews = Mutex<[String]>([])
    let result = try await engine.translate(nodes, preview: { text in previews.withLock { $0.append(text) } })
    #expect(result.nodes == [.element(id: 1, children: [.text("文書")]), footnote, .text("を参照。")])
    #expect(previews.withLock { $0.contains("文") && $0.last == "文書を参照" })
}

@Test func unrecordedParagraphIsMarked() async throws {
    let result = try await FakeEngine().translate(
        nodes, context: PageContext(title: "T", previous: "P"), glossary: [GlossaryEntry(source: "docs", target: "文書")])
    #expect(result.nodes == marked)
}

@Test func tagMismatchLeavesTextAlone() async throws {
    let engine = FakeEngine(faults: [.init(.tagMismatch, text: "the docs")])
    #expect(try await engine.translate(nodes).nodes == [.text("［訳］See the docs[8].")])
}

@Test func onlyTheFirstAttemptIsPreviewed() async throws {
    let engine = FakeEngine(faults: [.init(.tagMismatch, times: 1)])
    let previews = Mutex<[String]>([])
    let result = try await engine.translate(nodes, preview: { text in previews.withLock { $0.append(text) } })
    #expect(result.nodes == marked)
    // A second attempt would start again from the beginning.
    let shown = previews.withLock { $0 }
    #expect(shown.last == "［訳］See the docs")
    #expect(zip(shown, shown.dropFirst()).allSatisfy { $0.count < $1.count })
}

@Test func computationFaultHitsItsParagraphTheGivenTimes() async throws {
    let engine = FakeEngine(faults: [.init(.computation, text: "the docs", times: 1)])
    #expect(try await engine.translate([.text("Other.")]).nodes == [.text("［訳］Other.")])
    await #expect(throws: EngineError.self) { try await engine.translate(nodes) }
    #expect(try await engine.translate(nodes).nodes == marked)
}

@Test func cancelledTranslationThrows() async {
    let engine = FakeEngine(characterDelay: .seconds(60))
    let task = Task { try await engine.translate(nodes) }
    try? await Task.sleep(for: .milliseconds(50))
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
}
