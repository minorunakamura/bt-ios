#if DEBUG
import Foundation

// One completion: a line of a recording (JSONL).
private struct RecordedCompletion: Codable {
    let source: String
    let translation: String
}

// A recording as FakeEngine takes it. A source is completed again when its tags did not match: the last answer is
// the one the paragraph was made of, or the one that sent it to text alone.
public func recordedTranslations(_ jsonl: String) throws -> [String: String] {
    let lines = try jsonl.split(separator: "\n").map { try JSONDecoder().decode(RecordedCompletion.self, from: Data($0.utf8)) }
    return Dictionary(lines.map { ($0.source, $0.translation) }, uniquingKeysWith: { $1 })
}

// Passes everything on to `engine` and adds each completion to an existing file: a reloaded engine goes on with it.
public actor RecordingEngine: TranslationEngine {
    private let engine: any TranslationEngine
    private let file: FileHandle

    public init(_ engine: any TranslationEngine, to url: URL) throws {
        self.engine = engine
        file = try FileHandle(forWritingTo: url)
    }

    public var contextSize: Int { get async { await engine.contextSize } }

    public func tokenCount(_ prompt: [PromptPiece]) async throws -> Int { try await engine.tokenCount(prompt) }

    public func complete(
        prompt: [PromptPiece], temperature: Float, stop: [String], maxTokens: Int,
        onPartial: (@Sendable (String) -> Void)? = nil
    ) async throws -> Completion {
        let completion = try await engine.complete(
            prompt: prompt, temperature: temperature, stop: stop, maxTokens: maxTokens, onPartial: onPartial)
        // FakeEngine cannot answer with a text that was cut off.
        if !completion.truncated {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            let line = RecordedCompletion(source: try sentSource(prompt), translation: completion.text)
            try file.seekToEnd()
            try file.write(contentsOf: encoder.encode(line) + Data("\n".utf8))
        }
        return completion
    }
}
#endif
