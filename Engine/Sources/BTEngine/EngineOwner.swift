// Holds the app's one engine: loads it when a paragraph needs it, and again when computing fails.
public actor EngineOwner {
    private let load: @Sendable () async throws -> any TranslationEngine
    // The newest load, running or done. nil: the next paragraph starts one.
    private var loading: Task<any TranslationEngine, any Error>?

    public init(load: @escaping @Sendable () async throws -> any TranslationEngine) {
        self.load = load
    }

    // Translates one paragraph. When computing fails, the engine keeps failing until it is loaded again: that is done
    // once for all paragraphs that failed with it, and each is translated once more.
    public func translate(
        _ nodes: [InlineNode], context: PageContext = PageContext(), preview: (@Sendable (String) -> Void)? = nil
    ) async throws -> Translation {
        // The engine stays inside this block: a failed one must be freed while the next one loads.
        do {
            let (engine, used) = try await loaded()
            do {
                return try await engine.translate(nodes, context: context, preview: preview)
            } catch is EngineError {
                // Another paragraph may have replaced it already.
                if loading == used { loading = nil }
            }
        }
        // Without a preview: the text of the first translation stays until this one is done.
        // shortcut: LlamaEngine fails all running paragraphs together, so one that always fails uses up its neighbours' retry, upgrade if a real page does that.
        return try await loaded().engine.translate(nodes, context: context)
    }

    private func loaded() async throws -> (engine: any TranslationEngine, used: Task<any TranslationEngine, any Error>) {
        // A task of its own: others wait for it when the paragraph that started it is cancelled.
        let used = loading ?? Task { [load] in try await load() }
        loading = used
        do {
            return (try await used.value, used)
        } catch {
            // The paragraphs that waited for this load fail. The next one tries again.
            if loading == used { loading = nil }
            throw error
        }
    }
}
