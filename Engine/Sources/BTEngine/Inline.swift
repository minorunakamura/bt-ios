import Foundation

// A paragraph's inline content as the page script sends it: text, or an element (id names the DOM element in the page).
public struct InlineElement: Equatable, Sendable, Codable {
    public let id: Int
    public let kind: String
    public let children: [InlineNode]

    public init(id: Int, kind: String, children: [InlineNode]) {
        self.id = id
        self.kind = kind
        self.children = children
    }
}

// JSON: a string, or {"id", "kind", "children"}.
public enum InlineNode: Equatable, Sendable, Codable {
    case text(String)
    case element(InlineElement)

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let text = try? container.decode(String.self) {
            self = .text(text)
        } else {
            self = .element(try container.decode(InlineElement.self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .text(let text): try container.encode(text)
        case .element(let element): try container.encode(element)
        }
    }
}

// A translated paragraph: text, or the source element `id` around translated children. JSON: a string, or {"id", "children"}.
public enum RestoredNode: Equatable, Sendable, Encodable {
    case text(String)
    case element(id: Int, children: [RestoredNode])

    private enum Key: CodingKey { case id, children }

    public func encode(to encoder: Encoder) throws {
        switch self {
        case .text(let text):
            var container = encoder.singleValueContainer()
            try container.encode(text)
        case .element(let id, let children):
            var container = encoder.container(keyedBy: Key.self)
            try container.encode(id, forKey: .id)
            try container.encode(children, forKey: .children)
        }
    }
}

public struct Tagged: Equatable, Sendable {
    public let text: String
    // Opening tag as sent (e.g. "<a>" or "<code id=\"3\">") -> the source element it stands for.
    public let tags: [String: InlineElement]
}

public struct TagMismatch: Error, Equatable {
    public let problems: [String]
}

private func escapeText(_ s: String) -> String {
    s.replacingOccurrences(of: "&", with: "&amp;")
        .replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: ">", with: "&gt;")
}

// Only the three entities escapeText writes; any other entity the model writes stays as text.
private func unescapeText(_ s: some StringProtocol) -> String {
    s.replacingOccurrences(of: "&lt;", with: "<")
        .replacingOccurrences(of: "&gt;", with: ">")
        .replacingOccurrences(of: "&amp;", with: "&")
}

private func collapseSpaces(_ s: String) -> String {
    s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
}

// The paragraph as sent: each element as an HTML tag of its own name (with id="<n>" only when the name repeats),
// text escaped, whitespace collapsed.
public func toTagged(_ nodes: [InlineNode]) -> Tagged {
    var counts: [String: Int] = [:]
    func count(_ list: [InlineNode]) {
        for case .element(let e) in list {
            counts[e.kind, default: 0] += 1
            count(e.children)
        }
    }
    count(nodes)
    var tags: [String: InlineElement] = [:]
    var n = 0
    func walk(_ list: [InlineNode]) -> String {
        list.map { node in
            switch node {
            case .text(let text): return escapeText(text)
            case .element(let e):
                n += 1
                let open = counts[e.kind]! > 1 ? "<\(e.kind) id=\"\(n)\">" : "<\(e.kind)>"
                tags[open] = e
                return "\(open)\(walk(e.children))</\(e.kind)>"
            }
        }.joined()
    }
    return Tagged(text: collapseSpaces(walk(nodes)), tags: tags)
}

// The paragraph's text alone, escaped like toTagged's: sent when the tags never match.
public func toPlain(_ nodes: [InlineNode]) -> String {
    func walk(_ list: [InlineNode]) -> String {
        list.map { node in
            switch node {
            case .text(let text): return escapeText(text)
            case .element(let e): return walk(e.children)
            }
        }.joined()
    }
    return collapseSpaces(walk(nodes))
}

// The paragraph's text as the reader sees it (not escaped): what glossary terms are looked up in.
public func visibleText(_ nodes: [InlineNode]) -> String {
    nodes.map { node in
        switch node {
        case .text(let text): return text
        case .element(let e): return visibleText(e.children)
        }
    }.joined()
}

func asRestored(_ node: InlineNode) -> RestoredNode {
    switch node {
    case .text(let text): return .text(text)
    case .element(let e): return .element(id: e.id, children: e.children.map(asRestored))
    }
}

// Rebuilds the translated paragraph: each tag becomes its source element around the translated children.
// The opening tags (name and attributes) must be exactly the source ones, each once, and balanced.
public func restoreTags(_ text: String, _ tags: [String: InlineElement]) -> Result<[RestoredNode], TagMismatch> {
    // shortcut: element names outside [a-z][a-z0-9-]* (SVG camelCase, names with "_" or ".") never match, so such paragraphs stay untranslated; widen the pattern if real pages need them.
    // A closing tag, or an opening tag with whatever attributes the model wrote.
    let tagPattern = try! Regex(#"</([a-z][a-z0-9-]*)>|<([a-z][a-z0-9-]*)(?:\s[^<>]*)?>"#)
    let matches = text.matches(of: tagPattern)

    // The model sometimes writes the wrong name on a numbered tag (<a id="5"> for <sup id="5">);
    // the number is unique in the paragraph, so it alone identifies the source tag.
    let idPattern = try! Regex(#"\sid="(\d+)""#)
    func id(_ tag: String) -> String? { tag.firstMatch(of: idPattern).flatMap { $0.output[1].substring }.map(String.init) }
    var byID: [String: String] = [:]
    for key in tags.keys { if let n = id(key) { byID[n] = key } }
    func resolve(_ tag: String) -> String { tags[tag] != nil ? tag : id(tag).flatMap { byID[$0] } ?? tag }

    var opened: [String: Int] = [:]
    for m in matches where m.output[1].substring == nil { opened[resolve(String(m.output[0].substring!)), default: 0] += 1 }
    var problems: [String] = []
    for (tag, count) in opened.sorted(by: { $0.key < $1.key }) {
        if tags[tag] == nil { problems.append("unknown \(tag)") } else if count > 1 { problems.append("duplicated \(tag)") }
    }
    for tag in tags.keys.sorted() where opened[tag] == nil { problems.append("missing \(tag)") }
    if !problems.isEmpty { return .failure(TagMismatch(problems: problems)) }

    var stack: [(open: String, name: String, children: [RestoredNode])] = [("", "", [])]
    var last = text.startIndex
    for m in matches {
        if m.range.lowerBound > last {
            stack[stack.count - 1].children.append(.text(unescapeText(text[last..<m.range.lowerBound])))
        }
        last = m.range.upperBound
        let tag = String(m.output[0].substring!)
        if let closing = m.output[1].substring {
            let top = stack.removeLast()
            guard !stack.isEmpty, let source = tags[top.open], top.name == closing || source.kind == closing else {
                return .failure(TagMismatch(problems: ["unbalanced \(tag)"]))
            }
            // Code is never translated: keep the source contents whatever the model wrote inside the tag.
            let children = source.kind == "code" ? source.children.map(asRestored) : top.children
            stack[stack.count - 1].children.append(.element(id: source.id, children: children))
        } else {
            stack.append((resolve(tag), String(m.output[2].substring!), []))
        }
    }
    if stack.count > 1 { return .failure(TagMismatch(problems: ["unclosed \(stack.last!.open)"])) }
    if last < text.endIndex { stack[0].children.append(.text(unescapeText(text[last...]))) }
    return .success(stack[0].children)
}

// An unfinished translation as text to show meanwhile. Its tags go (they are not complete yet), and
// so does what is cut at the end: half a tag, half an entity, half a character.
public func previewText(_ partial: String) -> String {
    var text = partial.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
    text = text.replacingOccurrences(of: "(<[^>]*|&[a-z]{0,3}|\u{FFFD}+)$", with: "", options: .regularExpression)
    return unescapeText(text)
}
