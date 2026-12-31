// Which paragraphs of a page are translated next.
public struct TranslationOrder: Sendable {
    // What the page script reports.
    public struct Page: Decodable, Sendable {
        public struct Paragraph: Decodable, Sendable {
            let id: Int
            // Only the first time the paragraph is reported.
            let nodes: [InlineNode]?
        }

        let title: String
        let description: String
        // All of them, in page order.
        let paragraphs: [Paragraph]
        // Ids of the paragraphs in view, and of those no more than the look-ahead range below.
        let visible: Set<Int>
        let ahead: Set<Int>
    }

    public struct Start: Sendable {
        public let id: Int
        public let nodes: [InlineNode]
        public let context: PageContext
    }

    public var policy: TranslationPolicy
    private var page: Page
    private var nodes: [Int: [InlineNode]] = [:]
    // Paragraph ids.
    private var waiting: Set<Int> = []
    private var running: Set<Int> = []

    public init(_ page: Page, policy: TranslationPolicy = .wholePage) {
        self.policy = policy
        self.page = page
        update(page)
    }

    // The page changed or scrolled. Returns the paragraphs that were being translated and are gone.
    @discardableResult
    public mutating func update(_ page: Page) -> Set<Int> {
        self.page = page
        for paragraph in page.paragraphs where paragraph.nodes != nil {
            nodes[paragraph.id] = paragraph.nodes
            waiting.insert(paragraph.id)
        }
        let ids = Set(page.paragraphs.map(\.id))
        waiting.formIntersection(ids)
        let gone = running.subtracting(ids)
        running.subtract(gone)
        return gone
    }

    // No paragraph is left to start or to finish.
    public var isDone: Bool { waiting.isEmpty && running.isEmpty }

    // The paragraph was translated or failed: a failed one keeps its original text.
    public mutating func finish(_ id: Int) {
        running.remove(id)
    }

    // The paragraph was stopped: it starts again when the policy allows it.
    public mutating func putBack(_ id: Int) {
        if running.remove(id) != nil { waiting.insert(id) }
    }

    // The paragraphs to start now: at most 4 are translated at once. Those in view go first, then those in the
    // look-ahead range, then the rest, each in page order. The policy may allow fewer.
    public mutating func next() -> [Start] {
        if policy == .nothing { return [] }
        let lastRank = policy == .nearView ? 1 : 2
        let indices = page.paragraphs.indices.filter { waiting.contains(page.paragraphs[$0].id) && rank($0) <= lastRank }
        let starting = indices.sorted { (rank($0), $0) < (rank($1), $1) }.prefix(4 - running.count)
        let ids = starting.map { page.paragraphs[$0].id }
        waiting.subtract(ids)
        running.formUnion(ids)
        return starting.map { i in
            Start(
                id: page.paragraphs[i].id, nodes: nodes[page.paragraphs[i].id] ?? [],
                context: PageContext(title: page.title, description: page.description, previous: source(i - 1), next: source(i + 1)))
        }
    }

    private func rank(_ index: Int) -> Int {
        let id = page.paragraphs[index].id
        return page.visible.contains(id) ? 0 : page.ahead.contains(id) ? 1 : 2
    }

    // The paragraph as the reader sees it, or "" outside the page.
    private func source(_ index: Int) -> String {
        page.paragraphs.indices.contains(index) ? collapseSpaces(visibleText(nodes[page.paragraphs[index].id] ?? [])) : ""
    }
}
