import Foundation

// Fewer tags for the model to copy: the paragraph is sent in a compacted form and the translation is expanded back,
// so the page gets every source element.
public struct Compacted: Sendable {
    public let nodes: [InlineNode]
    // Elements sent without their contents (nothing in them to translate): id -> the source element.
    let opaque: [Int: InlineElement]
}

// Elements without a run of two ASCII letters (footnote marks, phonetic symbols, numbers) are sent empty.
public func compact(_ nodes: [InlineNode]) -> Compacted {
    var opaque: [Int: InlineElement] = [:]
    func walk(_ node: InlineNode) -> InlineNode {
        guard case .element(let e) = node, !e.children.isEmpty else { return node }
        if visibleText(e.children).range(of: "[A-Za-z]{2}", options: .regularExpression) == nil {
            opaque[e.id] = e
            return .element(InlineElement(id: e.id, kind: e.kind, children: []))
        }
        return .element(InlineElement(id: e.id, kind: e.kind, children: e.children.map(walk)))
    }
    return Compacted(nodes: nodes.map(walk), opaque: opaque)
}

// The translation of the compacted paragraph -> the translation with every source element.
public func expand(_ restored: [RestoredNode], _ plan: Compacted) -> [RestoredNode] {
    func walk(_ node: RestoredNode) -> RestoredNode {
        guard case .element(let id, let children) = node else { return node }
        if let source = plan.opaque[id] { return .element(id: id, children: source.children.map(asRestored)) }
        return .element(id: id, children: children.map(walk))
    }
    return restored.map(walk)
}
