import Foundation

/// Last log lines from llama.cpp (shown when loading fails).
var llamaLogLines: [String] = []
private let llamaLogLock = NSLock()

func llamaRecentErrors() -> String {
    llamaLogLock.lock()
    defer { llamaLogLock.unlock() }
    let interesting = llamaLogLines.filter { $0.range(of: "error|fail|unknown|unsupported|cannot|mmap|memory", options: [.regularExpression, .caseInsensitive]) != nil }
    return (interesting.isEmpty ? Array(llamaLogLines.suffix(3)) : Array(interesting.suffix(4))).joined(separator: "\n")
}

#if HAVE_LLAMA

/// Meaning model ("embeddings"): turns a sentence into a vector; similar meaning → similar vector.
/// It does not write text. multilingual-e5-small (≈132 MB), CPU only. Use it from one queue.
final class MeaningModel {
    static let isAvailable = true
    private static var backendReady = false

    private var model: OpaquePointer?
    private var ctx: OpaquePointer?
    private var vocab: OpaquePointer?
    let dimension: Int

    private static let backendLock = NSLock()

    static func prepareBackend() {
        backendLock.lock()
        defer { backendLock.unlock() }
        guard !backendReady else { return }
        llama_log_set({ _, text, _ in
            guard let text = text else { return }
            let line = String(cString: text).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { return }
            llamaLogLock.lock()
            llamaLogLines.append(line)
            if llamaLogLines.count > 60 { llamaLogLines.removeFirst(llamaLogLines.count - 60) }
            llamaLogLock.unlock()
        }, nil)
        llama_backend_init()
        backendReady = true
    }

    init(path: String) throws {
        MeaningModel.prepareBackend()
        var mp = llama_model_default_params()
        mp.n_gpu_layers = 0
        mp.load_mode = LLAMA_LOAD_MODE_MMAP
        mp.use_extra_bufts = false
        guard let m = llama_model_load_from_file(path, mp) else {
            throw AppError("Das Bedeutungs-Modell konnte nicht geladen werden.\n" + llamaRecentErrors())
        }
        model = m
        var cp = llama_context_default_params()
        cp.n_ctx = 512
        cp.n_batch = 512
        cp.n_ubatch = 512
        cp.n_seq_max = 1
        cp.n_threads = 2
        cp.n_threads_batch = 2
        cp.embeddings = true
        cp.pooling_type = LLAMA_POOLING_TYPE_MEAN
        cp.no_perf = true
        guard let c = llama_init_from_model(m, cp) else {
            llama_model_free(m)
            model = nil
            throw AppError("Nicht genug Arbeitsspeicher für das Bedeutungs-Modell.\n" + llamaRecentErrors())
        }
        ctx = c
        vocab = llama_model_get_vocab(m)
        dimension = Int(llama_model_n_embd(m))
    }

    deinit {
        if let c = ctx { llama_free(c) }
        if let m = model { llama_model_free(m) }
    }

    private func tokenize(_ text: String) -> [llama_token] {
        let length = Int32(text.utf8.count)
        var tokens = [llama_token](repeating: 0, count: Int(length) + 16)
        var n = llama_tokenize(vocab, text, length, &tokens, Int32(tokens.count), true, false)
        if n < 0 {
            tokens = [llama_token](repeating: 0, count: Int(-n))
            n = llama_tokenize(vocab, text, length, &tokens, Int32(tokens.count), true, false)
        }
        return Array(tokens.prefix(Int(max(0, min(n, 500)))))
    }

    /// Normalised meaning vector of a sentence (nil on error).
    func embed(_ text: String) -> [Float]? {
        guard let ctx = ctx else { return nil }
        let tokens = tokenize("query: " + text)   // e5: same prefix on both sides for sentence-to-sentence matching
        guard !tokens.isEmpty else { return nil }
        if let mem = llama_get_memory(ctx) { llama_memory_clear(mem, true) }
        guard let batch = llama_batch_ext_init(ctx) else { return nil }
        defer { llama_batch_ext_free(batch) }
        for (i, t) in tokens.enumerated() {
            let idx = llama_batch_ext_add_token(batch, 0, t)
            guard idx >= 0 else { return nil }
            var pos = llama_pos(i)
            _ = llama_batch_ext_set_pos(batch, idx, &pos)
            _ = llama_batch_ext_set_output_embd(batch, idx, true)
        }
        let rc = llama_process(ctx, LLAMA_PROCESS_TYPE_DECODE, batch)
        guard rc >= 0 else { return nil }
        guard let p = llama_get_embeddings_seq(ctx, 0) ?? llama_get_embeddings_ith(ctx, -1) else { return nil }
        var v = Array(UnsafeBufferPointer(start: p, count: dimension))
        var norm: Float = 0
        for x in v { norm += x * x }
        norm = norm.squareRoot()
        guard norm > 0 else { return nil }
        for i in v.indices { v[i] /= norm }
        return v
    }
}

/// Writing model (LFM2.5-350M): reads your message and writes short notes as JSON
/// (mood, what you mean, memories). Greedy decoding, CPU only. Use it from one queue.
final class WriterModel {
    static let isAvailable = true

    private var model: OpaquePointer?
    private var ctx: OpaquePointer?
    private var vocab: OpaquePointer?
    private var sampler: UnsafeMutablePointer<llama_sampler>?
    private let contextSize: Int32 = 2048

    init(path: String) throws {
        MeaningModel.prepareBackend()
        var mp = llama_model_default_params()
        mp.n_gpu_layers = 0
        mp.load_mode = LLAMA_LOAD_MODE_MMAP
        mp.use_extra_bufts = false
        guard let m = llama_model_load_from_file(path, mp) else {
            throw AppError("Das Schreib-Modell konnte nicht geladen werden.\n" + llamaRecentErrors())
        }
        model = m
        var cp = llama_context_default_params()
        cp.n_ctx = UInt32(contextSize)
        cp.n_batch = 256
        cp.n_ubatch = 256
        cp.n_seq_max = 1
        cp.n_threads = 2
        cp.n_threads_batch = 2
        cp.no_perf = true
        guard let c = llama_init_from_model(m, cp) else {
            llama_model_free(m)
            model = nil
            throw AppError("Nicht genug Arbeitsspeicher für das Schreib-Modell.\n" + llamaRecentErrors())
        }
        ctx = c
        vocab = llama_model_get_vocab(m)
        let chain = llama_sampler_chain_init(llama_sampler_chain_default_params())
        // Liquid's advice: almost greedy with a light repetition penalty
        llama_sampler_chain_add(chain, llama_sampler_init_penalties(llama_vocab_n_tokens(vocab), 64, 1.05, 0, 0))
        llama_sampler_chain_add(chain, llama_sampler_init_greedy())
        sampler = chain
    }

    deinit {
        if let s = sampler { llama_sampler_free(s) }
        if let c = ctx { llama_free(c) }
        if let m = model { llama_model_free(m) }
    }

    private func tokenize(_ text: String) -> [llama_token] {
        let length = Int32(text.utf8.count)
        var tokens = [llama_token](repeating: 0, count: Int(length) + 16)
        var n = llama_tokenize(vocab, text, length, &tokens, Int32(tokens.count), false, true)
        if n < 0 {
            tokens = [llama_token](repeating: 0, count: Int(-n))
            n = llama_tokenize(vocab, text, length, &tokens, Int32(tokens.count), false, true)
        }
        return Array(tokens.prefix(Int(max(0, n))))
    }

    private func piece(_ token: llama_token) -> [UInt8] {
        var buf = [CChar](repeating: 0, count: 64)
        var n = llama_token_to_piece(vocab, token, &buf, Int32(buf.count), 0, false)
        if n < 0 {
            buf = [CChar](repeating: 0, count: Int(-n))
            n = llama_token_to_piece(vocab, token, &buf, Int32(buf.count), 0, false)
        }
        return buf.prefix(Int(max(0, n))).map { UInt8(bitPattern: $0) }
    }

    /// Feeds tokens at positions start…; logits only for the very last one.
    private func feed(_ tokens: [llama_token], start: Int, wantLogits: Bool) throws {
        guard let ctx = ctx else { throw AppError("Schreib-Modell nicht geladen.") }
        var i = 0
        while i < tokens.count {
            let end = min(tokens.count, i + 256)
            guard let batch = llama_batch_ext_init(ctx) else { throw AppError("Kein Speicher für den Stapel.") }
            defer { llama_batch_ext_free(batch) }
            for j in i..<end {
                let idx = llama_batch_ext_add_token(batch, 0, tokens[j])
                guard idx >= 0 else { throw AppError("Stapel voll (\(idx)).") }
                var pos = llama_pos(start + j)
                _ = llama_batch_ext_set_pos(batch, idx, &pos)
                _ = llama_batch_ext_set_output_logits(batch, idx, wantLogits && j == tokens.count - 1)
            }
            let rc = llama_process(ctx, LLAMA_PROCESS_TYPE_DECODE, batch)
            guard rc >= 0 else { throw AppError("Schreib-Modell: Rechenfehler \(rc).\n" + llamaRecentErrors()) }
            i = end
        }
    }

    /// computed states of fixed instructions (at most two: reading messages, describing sentences)
    private var cache: [String: (state: [UInt8], count: Int)] = [:]
    private var cacheOrder: [String] = []
    private let useStateCache = false

    func setThreads(_ n: Int32) {
        if let c = ctx { llama_set_n_threads(c, n, n) }
    }

    /// One chat turn → the model's answer (greedy). `fixedSystem` never changes, so its computed state
    /// is kept and only `system` (date, known notes) and `user` are computed each time.
    /// Stops as soon as the JSON object is closed.
    func generate(fixedSystem: String, system: String, user: String, maxTokens: Int) throws -> String {
        guard let ctx = ctx, let sampler = sampler else { throw AppError("Schreib-Modell nicht geladen.") }
        let prefix = "<|startoftext|><|im_start|>system\n\(fixedSystem)\n"
        let rest = "\(system)<|im_end|>\n<|im_start|>user\n\(user)<|im_end|>\n<|im_start|>assistant\n"
        guard let mem = llama_get_memory(ctx) else { throw AppError("Kein Speicher-Kontext.") }
        llama_memory_clear(mem, true)
        var pos = 0
        var restored = false
        // restoring a saved state turned out to be unreliable for this hybrid model (broken JSON),
        // so the instructions are computed fully every time (it runs in the background anyway)
        if useStateCache, let c = cache[prefix], !c.state.isEmpty {
            let n = c.state.withUnsafeBufferPointer { llama_state_seq_set_data(ctx, $0.baseAddress, $0.count, 0) }
            if n > 0 { pos = c.count; restored = true } else { llama_memory_clear(mem, true) }
        }
        if !restored {
            let pt = tokenize(prefix)
            try feed(pt, start: 0, wantLogits: false)
            pos = pt.count
            if useStateCache {
            let size = llama_state_seq_get_size(ctx, 0)
            var buf = [UInt8](repeating: 0, count: size)
            let got = buf.withUnsafeMutableBufferPointer { llama_state_seq_get_data(ctx, $0.baseAddress, size, 0) }
            if got > 0 {
                cache[prefix] = (Array(buf.prefix(got)), pt.count)
                cacheOrder.removeAll { $0 == prefix }
                cacheOrder.append(prefix)
                while cacheOrder.count > 2 { cache[cacheOrder.removeFirst()] = nil }
            }
            }
        }
        var tokens = tokenize(rest)
        let room = Int(contextSize) - pos - maxTokens - 8
        if tokens.count > room { tokens = Array(tokens.suffix(max(16, room))) }
        llama_sampler_reset(sampler)
        try feed(tokens, start: pos, wantLogits: true)
        pos += tokens.count
        var bytes: [UInt8] = []
        var depth = 0, inString = false, escaped = false, started = false
        generation: for _ in 0..<maxTokens {
            let token = llama_sampler_sample(sampler, ctx, -1)
            if llama_vocab_is_eog(vocab, token) { break }
            let p = piece(token)
            bytes.append(contentsOf: p)
            for c in p {
                if inString {
                    if escaped { escaped = false } else if c == 0x5C { escaped = true } else if c == 0x22 { inString = false }
                } else if c == 0x22 { inString = true }
                else if c == 0x7B || c == 0x5B { depth += 1; started = true }
                else if c == 0x7D || c == 0x5D { depth -= 1; if started && depth <= 0 { break generation } }
            }
            if pos >= Int(contextSize) - 2 { break }
            try feed([token], start: pos, wantLogits: true)
            pos += 1
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}

#else

/// Stand-in when llama.cpp is not part of the build.
final class MeaningModel {
    static let isAvailable = false
    let dimension = 0

    init(path: String) throws {
        throw AppError("Dieser Build enthält kein Bedeutungs-Modell.")
    }

    func embed(_ text: String) -> [Float]? { return nil }
}

/// Stand-in when llama.cpp is not part of the build.
final class WriterModel {
    static let isAvailable = false
    init(path: String) throws { throw AppError("Dieser Build enthält kein Schreib-Modell.") }
    func generate(fixedSystem: String, system: String, user: String, maxTokens: Int) throws -> String { return "" }
    func setThreads(_ n: Int32) {}
}

#endif
