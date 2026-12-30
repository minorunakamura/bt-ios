#if DEBUG
import Foundation
import os

// Stands in for LlamaEngine without a model: answers with recorded translations, or with the source text behind `marker`.
public actor FakeEngine: TranslationEngine {
    public struct Fault: Sendable {
        public enum Kind: Sendable {
            // complete throws EngineError.
            case computation
            // The answer comes back without its tags. A source without tags is answered as usual.
            case tagMismatch
        }

        let kind: Kind
        let text: String
        var remaining: Int

        // Hits the first `times` completions whose source, as sent (escaped, with tags), contains `text` ("" is in all of them).
        public init(_ kind: Kind, text: String = "", times: Int = .max) {
            self.kind = kind
            self.text = text
            remaining = times
        }
    }

    public static let marker = "［訳］"

    public let contextSize = 4096
    private let recorded: [String: String]
    private let characterDelay: Duration
    private var faults: [Fault]
    // Shows from outside the app what the engine does (README).
    private let log = Logger(subsystem: "io.github.minorunakamura.bt", category: "FakeEngine")

    // recorded: source as sent -> translation as the model wrote it. characterDelay: the time each character takes.
    public init(recorded: [String: String] = [:], characterDelay: Duration = .zero, faults: [Fault] = []) {
        self.recorded = recorded
        self.characterDelay = characterDelay
        self.faults = faults
    }

    // About what English text takes.
    public func tokenCount(_ prompt: [PromptPiece]) -> Int {
        prompt.reduce(0) { $0 + $1.text.utf8.count } / 4
    }

    public func complete(
        prompt: [PromptPiece], temperature: Float, stop: [String], maxTokens: Int,
        onPartial: (@Sendable (String) -> Void)? = nil
    ) async throws -> Completion {
        try Task.checkCancellation()
        let source = try sentSource(prompt)
        if hit(.computation, source) {
            log.notice("fail \(source.prefix(40), privacy: .public)")
            throw EngineError(description: "llama_process failed (fake)")
        }
        var answer = recorded[source] ?? Self.marker + source
        // Text is escaped in what is sent, so "<" only starts a tag.
        if source.contains("<"), hit(.tagMismatch, source) {
            answer = answer.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
        }
        log.notice("start \(source.prefix(40), privacy: .public)")
        do {
            for end in answer.indices.dropFirst() {
                try await Task.sleep(for: characterDelay)
                onPartial?(String(answer[..<end]))
            }
        } catch {
            log.notice("cancel \(source.prefix(40), privacy: .public)")
            throw error
        }
        log.notice("finish \(source.prefix(40), privacy: .public)")
        return Completion(text: answer, truncated: false)
    }

    private func hit(_ kind: Fault.Kind, _ source: String) -> Bool {
        guard let i = faults.firstIndex(where: {
            $0.kind == kind && $0.remaining > 0 && ($0.text.isEmpty || source.contains($0.text))
        }) else { return false }
        faults[i].remaining -= 1
        return true
    }
}

// The source as sent: buildPrompt puts it in the last piece that is not template text.
func sentSource(_ prompt: [PromptPiece]) throws -> String {
    guard let source = prompt.last(where: { !$0.special })?.text else {
        throw EngineError(description: "the prompt has no source")
    }
    return source
}
#endif
