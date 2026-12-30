public struct EngineError: Error, CustomStringConvertible {
    public let description: String

    public init(description: String) {
        self.description = description
    }
}

public struct Completion: Sendable {
    public let text: String
    // The output hit maxTokens, so the text is cut off.
    public let truncated: Bool
}

// What translate needs from a model: LlamaEngine, or FakeEngine in debug builds.
public protocol TranslationEngine: Sendable {
    // The tokens one completion may use (prompt and output).
    var contextSize: Int { get async }

    func tokenCount(_ prompt: [PromptPiece]) async throws -> Int

    // Completes a prompt until an end token, a stop string or maxTokens. onPartial gets the text so far as it grows.
    // Throws EngineError when computing fails, CancellationError when the task is cancelled.
    func complete(
        prompt: [PromptPiece], temperature: Float, stop: [String], maxTokens: Int,
        onPartial: (@Sendable (String) -> Void)?
    ) async throws -> Completion
}
