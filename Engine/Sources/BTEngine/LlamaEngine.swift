import Foundation
import llama

// One loaded GGUF model and context. Up to `slots` completions run at once: every step computes the next token
// of all of them in one batch (what llama-server does with --parallel).
public actor LlamaEngine: TranslationEngine {
    private struct Request {
        let id: UUID
        let tokens: [llama_token]
        let temperature: Float
        let stop: [String]
        let maxTokens: Int
        // Gets the text so far after every token.
        let onPartial: (@Sendable (String) -> Void)?
        let continuation: CheckedContinuation<Completion, Error>
    }

    private struct Slot {
        let request: Request
        let sequence: llama_seq_id
        let sampler: UnsafeMutablePointer<llama_sampler>
        var pending: [llama_token]
        var position: llama_pos = 0
        var bytes: [UInt8] = []
        var generated = 0
    }

    // Used only on the actor and in deinit, where nothing else can reach them.
    nonisolated(unsafe) private let model: OpaquePointer
    nonisolated(unsafe) private let ctx: OpaquePointer
    private let vocab: OpaquePointer
    nonisolated(unsafe) private let batch: OpaquePointer
    private let maxSlots: Int
    private var waiting: [Request] = []
    private var slots: [Slot] = []
    private var cancelled: Set<UUID> = []
    private var driving = false

    public init(modelPath: String, contextSize: UInt32 = 4096, slots: Int = 4) throws {
        llama_backend_init()
        var modelParams = llama_model_default_params()
        #if targetEnvironment(simulator)
        // The Simulator's Metal gives wrong results: the model runs on the CPU there.
        modelParams.n_gpu_layers = 0
        #endif
        guard let model = llama_model_load_from_file(modelPath, modelParams) else {
            throw EngineError(description: "could not load the model at \(modelPath)")
        }
        var params = llama_context_default_params()
        // Every slot has its own contextSize tokens.
        params.n_ctx = contextSize * UInt32(slots)
        params.n_batch = contextSize * UInt32(slots)
        params.n_seq_max = UInt32(slots)
        // One buffer for all sequences: on the Mac, 4 at once took 35 s with it and 51 s without.
        params.kv_unified = true
        #if targetEnvironment(simulator)
        params.n_threads = 8
        params.n_threads_batch = 8
        #endif
        guard let ctx = llama_init_from_model(model, params) else {
            llama_model_free(model)
            throw EngineError(description: "could not create the context")
        }
        self.model = model
        self.ctx = ctx
        maxSlots = slots
        vocab = llama_model_get_vocab(model)
        batch = llama_batch_ext_init(ctx)
    }

    deinit {
        // No slot is left to free: drive() keeps the engine alive while there is one.
        llama_batch_ext_free(batch)
        llama_free(ctx)
        llama_model_free(model)
    }

    // Not llama_n_ctx_seq: with kv_unified it returns the whole n_ctx, not one slot's share.
    public var contextSize: Int { Int(llama_n_ctx(ctx)) / maxSlots }

    // Only the pieces marked special may hold control tokens; the first piece gets the model's BOS.
    // PLaMo's vocabulary yields control tokens from plain text even without parse_special, so in the other pieces
    // they are dropped after tokenizing: text from a page cannot add prompt structure.
    public func tokenize(_ prompt: [PromptPiece]) throws -> [Int32] {
        var all: [llama_token] = []
        for piece in prompt where !piece.text.isEmpty {
            let length = Int32(piece.text.utf8.count)
            var tokens = [llama_token](repeating: 0, count: Int(length) + 8)
            let count = llama_tokenize(vocab, piece.text, length, &tokens, Int32(tokens.count), all.isEmpty, piece.special)
            guard count >= 0 else { throw EngineError(description: "could not tokenize the prompt") }
            all += tokens[..<Int(count)].filter {
                piece.special || llama_vocab_get_attr(vocab, $0).rawValue & LLAMA_TOKEN_ATTR_CONTROL.rawValue == 0
            }
        }
        return all
    }

    public func tokenCount(_ prompt: [PromptPiece]) throws -> Int { try tokenize(prompt).count }

    public func complete(
        prompt: [PromptPiece], temperature: Float, stop: [String], maxTokens: Int,
        onPartial: (@Sendable (String) -> Void)? = nil
    ) async throws -> Completion {
        let tokens = try tokenize(prompt)
        guard !tokens.isEmpty else { throw EngineError(description: "the prompt is empty") }
        guard tokens.count + maxTokens <= contextSize else {
            throw EngineError(description: "the prompt is too long (\(tokens.count) tokens)")
        }
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                waiting.append(
                    Request(
                        id: id, tokens: tokens, temperature: temperature, stop: stop, maxTokens: maxTokens,
                        onPartial: onPartial, continuation: continuation))
                if !driving {
                    driving = true
                    Task { await self.drive() }
                }
            }
        } onCancel: {
            Task { await self.cancel(id) }
        }
    }

    private func cancel(_ id: UUID) {
        if waiting.contains(where: { $0.id == id }) || slots.contains(where: { $0.request.id == id }) { cancelled.insert(id) }
    }

    // Runs while there is a completion: between steps other calls reach the actor (new completions, cancellations).
    private func drive() async {
        while true {
            if !cancelled.isEmpty {
                for request in waiting where cancelled.contains(request.id) { request.continuation.resume(throwing: CancellationError()) }
                waiting.removeAll { cancelled.contains($0.id) }
                for slot in slots where cancelled.contains(slot.request.id) { finish(slot, .failure(CancellationError())) }
                slots.removeAll { cancelled.contains($0.request.id) }
                cancelled = []
            }
            while slots.count < maxSlots, !waiting.isEmpty {
                let request = waiting.removeFirst()
                let used = Set(slots.map(\.sequence))
                let sequence = (0..<llama_seq_id(maxSlots)).first { !used.contains($0) }!
                // Every completion starts from an empty context.
                _ = llama_memory_seq_rm(llama_get_memory(ctx), sequence, -1, -1)
                let sampler = llama_sampler_chain_init(llama_sampler_chain_default_params())!
                if request.temperature > 0 {
                    llama_sampler_chain_add(sampler, llama_sampler_init_temp(request.temperature))
                    llama_sampler_chain_add(sampler, llama_sampler_init_dist(UInt32.random(in: 0 ... UInt32.max)))
                } else {
                    llama_sampler_chain_add(sampler, llama_sampler_init_greedy())
                }
                slots.append(Slot(request: request, sequence: sequence, sampler: sampler, pending: request.tokens))
            }
            if slots.isEmpty {
                driving = false
                return
            }
            step()
            await Task.yield()
        }
    }

    private func finish(_ slot: Slot, _ result: Result<Completion, Error>) {
        llama_sampler_free(slot.sampler)
        slot.request.continuation.resume(with: result)
    }

    private func failAll(_ description: String) {
        for slot in slots { finish(slot, .failure(EngineError(description: description))) }
        slots = []
        llama_memory_clear(llama_get_memory(ctx), true)
    }

    // One batch with the pending tokens of every slot, then the next token of each.
    private func step() {
        llama_batch_ext_clear(batch)
        var outputs: [Int32] = []
        for i in slots.indices {
            var last: Int32 = -1
            for token in slots[i].pending {
                last = llama_batch_ext_add_token(batch, slots[i].sequence, token)
                guard last >= 0 else { return failAll("llama_batch_ext_add_token failed (\(last))") }
                _ = llama_batch_ext_set_pos(batch, last, &slots[i].position)
                slots[i].position += 1
            }
            _ = llama_batch_ext_set_output_logits(batch, last, true)
            outputs.append(last)
        }
        let status = llama_process(ctx, LLAMA_PROCESS_TYPE_DECODE, batch)
        guard status == 0 else { return failAll("llama_process failed (\(status))") }

        var running: [Slot] = []
        for (i, var slot) in slots.enumerated() {
            let token = llama_sampler_sample(slot.sampler, ctx, outputs[i])
            if llama_vocab_is_eog(vocab, token) {
                finish(slot, .success(Completion(text: String(decoding: slot.bytes, as: UTF8.self), truncated: false)))
                continue
            }
            var piece = [CChar](repeating: 0, count: 256)
            let length = llama_token_to_piece(vocab, token, &piece, Int32(piece.count), 0, true)
            guard length >= 0 else {
                finish(slot, .failure(EngineError(description: "llama_token_to_piece failed (\(length))")))
                continue
            }
            slot.bytes += piece[..<Int(length)].map { UInt8(bitPattern: $0) }
            // The stop strings are ASCII, so searching the decoded text is safe even when it ends mid-character.
            let text = String(decoding: slot.bytes, as: UTF8.self)
            if let cut = slot.request.stop.compactMap({ text.range(of: $0)?.lowerBound }).min() {
                finish(slot, .success(Completion(text: String(text[..<cut]), truncated: false)))
                continue
            }
            slot.generated += 1
            if slot.generated >= slot.request.maxTokens {
                finish(slot, .success(Completion(text: text, truncated: true)))
                continue
            }
            slot.request.onPartial?(text)
            slot.pending = [token]
            running.append(slot)
        }
        slots = running
    }
}
