// Which paragraphs of a page are translated next.
public struct TranslationOrder: Sendable {
    // What the page script reports.
    public struct Page: Decodable, Sendable {
        public struct Paragraph: Decodable, Sendable {
            let id: Int
            let nodes: [InlineNode]
        }

        let title: String
        let description: String
        let paragraphs: [Paragraph]
    }

    public struct Start: Sendable {
        public let id: Int
        public let nodes: [InlineNode]
        public let context: PageContext
    }

    private let page: Page
    // Indices into page.paragraphs.
    private var waiting: Range<Int>
    // Paragraph ids.
    private var running: Set<Int> = []

    public init(_ page: Page) {
        self.page = page
        waiting = page.paragraphs.indices
    }

    // No paragraph is left to start or to finish.
    public var isDone: Bool { waiting.isEmpty && running.isEmpty }

    // The paragraph was translated or failed: a failed one keeps its original text.
    public mutating func finish(_ id: Int) {
        running.remove(id)
    }

    // Nothing more starts.
    public mutating func cancel() {
        waiting = waiting.suffix(0)
        running = []
    }

    // The paragraphs to start now: at most 4 are translated at once.
    public mutating func next() -> [Start] {
        let starting = waiting.prefix(4 - running.count)
        waiting = waiting[starting.endIndex...]
        running.formUnion(starting.map { page.paragraphs[$0].id })
        return starting.map { i in
            Start(
                id: page.paragraphs[i].id, nodes: page.paragraphs[i].nodes,
                context: PageContext(title: page.title, description: page.description, previous: source(i - 1), next: source(i + 1)))
        }
    }

    // The paragraph as the reader sees it, or "" outside the page.
    private func source(_ index: Int) -> String {
        page.paragraphs.indices.contains(index) ? collapseSpaces(visibleText(page.paragraphs[index].nodes)) : ""
    }
}
