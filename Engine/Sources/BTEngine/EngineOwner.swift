// Holds the app's one engine: loads it when a paragraph needs it, and again when computing fails or after a release.
public actor EngineOwner {
    private let load: @Sendable () async throws -> any TranslationEngine
    // The one load, running or done. nil: the next paragraph starts one, once nobody uses the old engine.
    private var loading: Task<any TranslationEngine, any Error>?
    // The paragraphs that hold an engine or wait for its load.
    private var users = 0
    // The paragraphs that wait until the old engine is free: two would not fit in memory.
    private var waiting: [CheckedContinuation<Void, Never>] = []

    public init(load: @escaping @Sendable () async throws -> any TranslationEngine) {
        self.load = load
    }

    // Frees the engine, once the paragraphs that use it are translated. The next paragraph loads it again.
    public func release() {
        loading = nil
    }

    // Translates one paragraph. When computing fails, the engine keeps failing until it is loaded again: that is done
    // once for all paragraphs that failed with it, and each is translated once more.
    public func translate(
        _ nodes: [InlineNode], context: PageContext = PageContext(), preview: (@Sendable (String) -> Void)? = nil
    ) async throws -> Translation {
        // The engine stays inside this block: a failed one must be freed while the next one loads.
        do {
            let engine = try await loaded()
            defer { leave() }
            do {
                return try await engine.translate(nodes, context: context, preview: preview)
            } catch is EngineError {
                // No newer load can be running while this paragraph uses the engine.
                loading = nil
            }
        }
        // Without a preview: the text of the first translation stays until this one is done.
        // shortcut: LlamaEngine fails all running paragraphs together, so one that always fails uses up its neighbours' retry, upgrade if a real page does that.
        let engine = try await loaded()
        defer { leave() }
        return try await engine.translate(nodes, context: context)
    }

    // The caller leaves when it is done with the engine.
    private func loaded() async throws -> any TranslationEngine {
        while loading == nil && users > 0 {
            await withCheckedContinuation { waiting.append($0) }
            // A cancelled paragraph must not load the model again.
            try Task.checkCancellation()
        }
        users += 1
        // A task of its own: others wait for it when the paragraph that started it is cancelled.
        let task = loading ?? Task { [load] in try await load() }
        loading = task
        do {
            return try await task.value
        } catch {
            // The paragraphs that waited for this load fail. The next one tries again.
            loading = nil
            leave()
            throw error
        }
    }

    private func leave() {
        users -= 1
        guard users == 0 else { return }
        for paragraph in waiting { paragraph.resume() }
        waiting = []
    }
}
