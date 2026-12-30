import Foundation

// A piece of a prompt. special: template text whose <|plamo:...|> tokens are kept as control tokens.
// Text from the page, the glossary or the model is never special: the engine drops control tokens from it.
public struct PromptPiece: Equatable, Sendable {
    public let text: String
    public let special: Bool

    public init(text: String, special: Bool) {
        self.text = text
        self.special = special
    }
}

public struct GlossaryEntry: Equatable, Sendable, Codable {
    public let source: String
    public let target: String

    public init(source: String, target: String) {
        self.source = source
        self.target = target
    }
}

// What the page script sends with a paragraph: the page description and the neighbouring source paragraphs.
public struct PageContext: Equatable, Sendable, Codable {
    public var title: String
    public var description: String
    public var previous: String
    public var next: String

    public init(title: String = "", description: String = "", previous: String = "", next: String = "") {
        self.title = title
        self.description = description
        self.previous = previous
        self.next = next
    }

    var text: String {
        let page = [title, description].filter { !$0.isEmpty }.joined(separator: " - ")
        return [
            page.isEmpty ? "" : "Page: \(page)",
            previous.isEmpty ? "" : "Previous paragraph: \(previous)",
            next.isEmpty ? "" : "Next paragraph: \(next)",
        ].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

// The settings' glossary text: one entry per line, "source = target". Other lines are ignored.
public func parseGlossary(_ text: String) -> [GlossaryEntry] {
    text.split(whereSeparator: \.isNewline).compactMap { line in
        let parts = line.split(separator: "=" as Character, maxSplits: 1).map { String($0).trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        return GlossaryEntry(source: parts[0], target: parts[1])
    }
}

public let plamoStop = ["<|plamo:tag|>", "<|plamo:bos|>"]

// Glossary entries whose source term appears in the text as a whole word, ignoring case. Word forms are not handled.
public func matchGlossary(_ text: String, _ glossary: [GlossaryEntry]) -> [GlossaryEntry] {
    glossary.filter { entry in
        guard !entry.source.isEmpty else { return false }
        let pattern = "(?<![\\p{L}\\p{N}_])\(NSRegularExpression.escapedPattern(for: entry.source))(?![\\p{L}\\p{N}_])"
        return text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
}

// en -> ja polite PFML3 prompt (PLaMo 3 Translate model card): dataset, context, glossary,
// then the input. form applies only to the output.
public func buildPrompt(
    source: String, context: String = "", glossary: [GlossaryEntry] = []
) -> [PromptPiece] {
    var pieces: [PromptPiece] = []
    func template(_ s: String) { pieces.append(PromptPiece(text: s, special: true)) }
    func text(_ s: String) { pieces.append(PromptPiece(text: s, special: false)) }
    let tag = "<|plamo:tag|>"
    let input = "\(tag)input<|plamo:key|>lang<|plamo:val|>en<|plamo:msg|>"

    template("\(tag)dataset<|plamo:msg|>translation")
    if !context.isEmpty {
        template("\(tag)context<|plamo:msg|>")
        text(context)
    }
    if !glossary.isEmpty {
        template("\(tag)glossary")
        for entry in glossary {
            template("<|plamo:index|>")
            text(entry.source)
            template("<|plamo:item|>")
            text(entry.target)
        }
    }
    template(input)
    text(source)
    template("\(tag)output<|plamo:key|>lang<|plamo:val|>ja<|plamo:key|>form<|plamo:val|>polite<|plamo:msg|>")
    return pieces
}
