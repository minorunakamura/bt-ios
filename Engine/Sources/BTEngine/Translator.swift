import Foundation

public struct Translation: Equatable, Sendable {
    public let nodes: [RestoredNode]
}

// The paragraph stays as it is; reason is shown to the user.
public struct TranslationFailure: Error, Equatable {
    public let reason: String
}

private let maxOutputTokens = 600

extension TranslationEngine {
    // Translates one paragraph, keeping its inline elements. When the tags of the translation do not match the
    // source's, it is translated once more (sampling a little), then as text alone (the inline elements are lost).
    public func translate(
        _ nodes: [InlineNode], context: PageContext = PageContext(), glossary: [GlossaryEntry] = [],
        preview: (@Sendable (String) -> Void)? = nil
    ) async throws -> Translation {
        let plan = compact(nodes)
        let tagged = toTagged(plan.nodes)
        let terms = matchGlossary(visibleText(nodes), glossary)
        let attempts: [(sent: String, tags: [String: InlineElement], temperature: Float, plain: Bool)] = [
            (tagged.text, tagged.tags, 0, false),
            // At temperature 0 the same text would come back.
            (tagged.text, tagged.tags, 0.3, false),
            // The whole paragraph's text, including what the compacted form leaves out.
            (toPlain(nodes), [:], 0, true),
        ]
        var reason = ""
        var mismatch = false
        for (i, attempt) in attempts.enumerated() {
            if attempt.plain && !mismatch { break }
            let prompt = try await fit(source: attempt.sent, context: context, glossary: terms)
            let completion = try await complete(
                prompt: prompt, temperature: attempt.temperature, stop: plamoStop, maxTokens: maxOutputTokens,
                // Only the first attempt is shown: a retry would start the text again from its beginning.
                onPartial: i == 0 ? preview.map { show in { show(previewText($0)) } } : nil)
            if completion.truncated {
                reason = "長すぎて途中で切れました"
                mismatch = false
                continue
            }
            let text = completion.text.trimmingCharacters(in: .whitespacesAndNewlines)
            switch restoreTags(text, attempt.tags) {
            case .success(let restored):
                return Translation(nodes: expand(restored, plan))
            case .failure(let error):
                reason = "タグが合いません: \(error.problems.joined(separator: ", "))"
                mismatch = true
            }
        }
        throw TranslationFailure(reason: reason)
    }

    // The fullest prompt that leaves room for the output: the neighbouring paragraphs go first, then the whole context.
    private func fit(source: String, context: PageContext, glossary: [GlossaryEntry]) async throws -> [PromptPiece] {
        var page = context
        page.previous = ""
        page.next = ""
        let variants = [
            buildPrompt(source: source, context: context.text, glossary: glossary),
            buildPrompt(source: source, context: page.text, glossary: glossary),
            buildPrompt(source: source, glossary: glossary),
        ]
        let limit = await contextSize - maxOutputTokens
        for prompt in variants where try await tokenCount(prompt) <= limit {
            return prompt
        }
        throw TranslationFailure(reason: "長すぎて翻訳できません")
    }
}
