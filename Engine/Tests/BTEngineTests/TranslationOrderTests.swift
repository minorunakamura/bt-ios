import Foundation
import Testing

@testable import BTEngine

private func page(_ count: Int, visible: Set<Int> = [], ahead: Set<Int> = []) -> TranslationOrder.Page {
    TranslationOrder.Page(
        title: "T", description: "D",
        paragraphs: (0..<count).map { .init(id: $0, nodes: [.text("Paragraph \($0).")]) },
        visible: visible, ahead: ahead)
}

// A later report: only the paragraphs in `new` come with their nodes.
private func page(_ ids: [Int], new: Set<Int> = [], visible: Set<Int> = []) -> TranslationOrder.Page {
    TranslationOrder.Page(
        title: "T", description: "D",
        paragraphs: ids.map { .init(id: $0, nodes: new.contains($0) ? [.text("Paragraph \($0).")] : nil) },
        visible: visible, ahead: [])
}

@Test func startsFourParagraphsInPageOrder() {
    var order = TranslationOrder(page(6))
    #expect(order.next().map(\.id) == [0, 1, 2, 3])
    #expect(order.next().isEmpty)
}

@Test func startsTheParagraphsInViewThenThoseAheadThenTheRest() {
    // What is in view is in the look-ahead range too.
    var order = TranslationOrder(page(9, visible: [5, 4], ahead: [4, 5, 6, 7, 8]))
    #expect(order.next().map(\.id) == [4, 5, 6, 7])
    (4..<8).forEach { order.finish($0) }
    #expect(order.next().map(\.id) == [8, 0, 1, 2])
}

@Test func aFinishedParagraphMakesRoomForTheNext() {
    var order = TranslationOrder(page(7))
    _ = order.next()
    order.finish(2)
    #expect(order.next().map(\.id) == [4])
    order.finish(0)
    order.finish(4)
    #expect(order.next().map(\.id) == [5, 6])
    // Not being translated any more: no room is made twice.
    order.finish(0)
    #expect(order.next().isEmpty)
}

@Test func isDoneWhenTheLastParagraphFinishes() {
    var order = TranslationOrder(page(5))
    #expect(!order.isDone)
    _ = order.next()
    (0..<4).forEach { order.finish($0) }
    #expect(!order.isDone)
    _ = order.next()
    #expect(!order.isDone)
    order.finish(4)
    #expect(order.isDone)
    #expect(TranslationOrder(page(0)).isDone)
}

@Test func contextIsThePageAndTheSourceTextOfTheNeighbours() throws {
    let json = #"""
        {"title": "Git", "description": "A system.", "paragraphs": [
            {"id": 1, "nodes": ["Heading"]},
            {"id": 2, "nodes": ["Use \n ", {"id": 0, "kind": "a", "children": ["the  docs"]}, {"id": 1, "kind": "sup", "children": ["[8]"]}, ". "]},
            {"id": 5, "nodes": ["a < b"]}
        ], "visible": [], "ahead": []}
        """#
    var order = TranslationOrder(try JSONDecoder().decode(TranslationOrder.Page.self, from: Data(json.utf8)))
    #expect(order.next().map(\.context) == [
        PageContext(title: "Git", description: "A system.", next: "Use the docs[8]."),
        PageContext(title: "Git", description: "A system.", previous: "Heading", next: "a < b"),
        PageContext(title: "Git", description: "A system.", previous: "Use the docs[8]."),
    ])
}

@Test func aParagraphThatComesIntoViewGoesBeforeTheWaitingOnes() {
    var order = TranslationOrder(page(9, visible: [0, 1]))
    #expect(order.next().map(\.id) == [0, 1, 2, 3])
    order.update(page(Array(0..<9), visible: [6, 7]))
    // The ones that scrolled away keep going.
    #expect(order.next().isEmpty)
    (0..<4).forEach { order.finish($0) }
    #expect(order.next().map(\.id) == [6, 7, 4, 5])
}

@Test func anAddedParagraphIsTranslatedAtItsPlaceInThePage() {
    var order = TranslationOrder(page(2))
    _ = order.next()
    order.finish(0)
    order.finish(1)
    #expect(order.isDone)
    order.update(page([0, 9, 8, 1], new: [8, 9]))
    #expect(!order.isDone)
    let starting = order.next()
    #expect(starting.map(\.id) == [9, 8])
    #expect(starting.first?.context == PageContext(title: "T", description: "D", previous: "Paragraph 0.", next: "Paragraph 8."))
    #expect(starting.last?.context == PageContext(title: "T", description: "D", previous: "Paragraph 9.", next: "Paragraph 1."))
    order.finish(8)
    order.finish(9)
    #expect(order.isDone)
}

@Test func aRemovedParagraphIsNotTranslatedAndMakesRoom() {
    var order = TranslationOrder(page(7))
    #expect(order.next().map(\.id) == [0, 1, 2, 3])
    // 1 was being translated, 4 was waiting. The caller is told what to stop.
    #expect(order.update(page([0, 2, 3, 5, 6])) == [1])
    #expect(order.next().map(\.id) == [5])
    // The answer of the removed one still comes: no room is made twice.
    order.finish(1)
    #expect(order.next().isEmpty)
    [0, 2, 3, 5].forEach { order.finish($0) }
    #expect(order.next().map(\.id) == [6])
    #expect(order.update(page([0, 2, 3, 5])) == [6])
    #expect(order.isDone)
}

@Test func aTranslatedParagraphThatComesBackIsNotTranslatedAgain() {
    var order = TranslationOrder(page(2))
    _ = order.next()
    order.finish(0)
    order.finish(1)
    order.update(page([0]))
    order.update(page([0, 1, 2], new: [2]))
    let starting = order.next()
    #expect(starting.map(\.id) == [2])
    #expect(starting.first?.context.previous == "Paragraph 1.")
}

@Test func nearTheViewOnlyWhatIsInViewOrAheadStarts() {
    var order = TranslationOrder(page(9, visible: [2, 3], ahead: [2, 3, 4]), policy: .nearView)
    #expect(order.next().map(\.id) == [2, 3, 4])
    [2, 3, 4].forEach { order.finish($0) }
    #expect(order.next().isEmpty)
    #expect(!order.isDone)
    // Scrolling brings others near.
    order.update(page(Array(0..<9), visible: [6]))
    #expect(order.next().map(\.id) == [6])
}

@Test func theRestStartsWhenTheWholePageIsAllowedAgain() {
    var order = TranslationOrder(page(9, visible: [2], ahead: [2, 3]))
    #expect(order.next().map(\.id) == [2, 3, 0, 1])
    order.policy = .nearView
    // 0 and 1 are not near the view, and still finish.
    (0..<4).forEach { order.finish($0) }
    #expect(order.next().isEmpty)
    order.policy = .wholePage
    #expect(order.next().map(\.id) == [4, 5, 6, 7])
}

@Test func nothingStartsWhileStoppedAndWhatWasPutBackStartsAfterwards() {
    var order = TranslationOrder(page(7, visible: [2]))
    #expect(order.next().map(\.id) == [2, 0, 1, 3])
    order.policy = .nothing
    // The translation of 1 has come already: it is not put back.
    [0, 2, 3].forEach { order.putBack($0) }
    #expect(order.next().isEmpty)
    #expect(!order.isDone)
    order.policy = .wholePage
    // 1 is still running: 4 at once with it.
    #expect(order.next().map(\.id) == [2, 0, 3])
    order.finish(1)
    #expect(order.next().map(\.id) == [4])
}
