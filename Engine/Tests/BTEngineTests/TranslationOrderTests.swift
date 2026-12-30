import Foundation
import Testing

@testable import BTEngine

private func page(_ count: Int) -> TranslationOrder.Page {
    TranslationOrder.Page(
        title: "T", description: "D",
        paragraphs: (0..<count).map { .init(id: $0, nodes: [.text("Paragraph \($0).")]) })
}

@Test func startsFourParagraphsInPageOrder() {
    var order = TranslationOrder(page(6))
    #expect(order.next().map(\.id) == [0, 1, 2, 3])
    #expect(order.next().isEmpty)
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
        ]}
        """#
    var order = TranslationOrder(try JSONDecoder().decode(TranslationOrder.Page.self, from: Data(json.utf8)))
    #expect(order.next().map(\.context) == [
        PageContext(title: "Git", description: "A system.", next: "Use the docs[8]."),
        PageContext(title: "Git", description: "A system.", previous: "Heading", next: "a < b"),
        PageContext(title: "Git", description: "A system.", previous: "Use the docs[8]."),
    ])
}

@Test func nothingStartsAfterCancel() {
    var order = TranslationOrder(page(6))
    _ = order.next()
    order.cancel()
    #expect(order.next().isEmpty)
    // The answer of a paragraph that was cancelled may still come.
    order.finish(1)
    #expect(order.next().isEmpty)
}
