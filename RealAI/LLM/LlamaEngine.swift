import Foundation

/// One chat turn for the model.
struct LLMTurn {
    let role: String      // "system", "user" or "assistant"
    let content: String
}

#if HAVE_LLAMA

/// Thin wrapper around llama.cpp (CPU only). Not thread-safe: use it from one queue.
final class LlamaEngine {
    static let isAvailable = true
    private static var backendReady = false

    let contextSize: Int32 = 2048
    private var model: OpaquePointer?
    private var ctx: OpaquePointer?
    private var vocab: OpaquePointer?
    private var sampler: UnsafeMutablePointer<llama_sampler>?
    /// Tokens currently in the KV cache (lets the next turn reuse the unchanged beginning).
    private var cached: [llama_token] = []

    init(path: String) throws {
        if !LlamaEngine.backendReady {
            llama_backend_init()
            LlamaEngine.backendReady = true
        }
        var mp = llama_model_default_params()
        mp.n_gpu_layers = 0
        mp.load_mode = LLAMA_LOAD_MODE_MMAP      // map the file instead of copying it into RAM
        mp.lazy_mode = LLAMA_LAZY_MODE_ON        // read large marked tensors (e.g. per-layer embeddings) on demand
        guard let m = llama_model_load_from_file(path, mp) else {
            throw AppError("Das Modell konnte nicht geladen werden (zu wenig Speicher oder Datei defekt).")
        }
        model = m
        var cp = llama_context_default_params()
        cp.n_ctx = 2048
        cp.n_batch = 256
        cp.n_ubatch = 256
        cp.n_threads = 2
        cp.n_threads_batch = 2
        guard let c = llama_init_from_model(m, cp) else {
            llama_model_free(m)
            model = nil
            throw AppError("Für das Modell ist nicht genug Arbeitsspeicher frei.")
        }
        ctx = c
        vocab = llama_model_get_vocab(m)

        let chain = llama_sampler_chain_init(llama_sampler_chain_default_params())
        llama_sampler_chain_add(chain, llama_sampler_init_top_k(40))
        llama_sampler_chain_add(chain, llama_sampler_init_top_p(0.95, 1))
        llama_sampler_chain_add(chain, llama_sampler_init_temp(0.85))
        llama_sampler_chain_add(chain, llama_sampler_init_dist(UInt32.random(in: 1...UInt32.max)))
        sampler = chain
    }

    deinit {
        if let s = sampler { llama_sampler_free(s) }
        if let c = ctx { llama_free(c) }
        if let m = model { llama_model_free(m) }
    }

    // MARK: Text <-> tokens

    private func tokenize(_ text: String) -> [llama_token] {
        let length = Int32(text.utf8.count)
        var tokens = [llama_token](repeating: 0, count: Int(length) + 16)
        var n = llama_tokenize(vocab, text, length, &tokens, Int32(tokens.count), true, true)
        if n < 0 {
            tokens = [llama_token](repeating: 0, count: Int(-n))
            n = llama_tokenize(vocab, text, length, &tokens, Int32(tokens.count), true, true)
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

    // MARK: Chat template

    func format(_ turns: [LLMTurn]) -> String {
        let template = llama_model_chat_template(model, nil)
        if let t = template, String(cString: t).contains("<|turn>") {
            return LlamaEngine.gemma4Format(turns)   // not among llama.cpp's built-in templates
        }
        let cStrings = turns.map { (strdup($0.role)!, strdup($0.content)!) }
        defer { for (a, b) in cStrings { free(a); free(b) } }
        var messages = cStrings.map { llama_chat_message(role: UnsafePointer($0.0), content: UnsafePointer($0.1)) }
        var buf = [CChar](repeating: 0, count: turns.reduce(0) { $0 + $1.content.utf8.count } * 2 + 2048)
        var n = llama_chat_apply_template(template, &messages, messages.count, true, &buf, Int32(buf.count))
        if n > Int32(buf.count) {
            buf = [CChar](repeating: 0, count: Int(n) + 1)
            n = llama_chat_apply_template(template, &messages, messages.count, true, &buf, Int32(buf.count))
        }
        if n < 0 { return LlamaEngine.gemmaFallbackFormat(turns) }
        return String(decoding: buf.prefix(Int(n)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// Gemma 4 chat format (as in Google's template, thinking off). BOS is added by the tokenizer.
    static func gemma4Format(_ turns: [LLMTurn]) -> String {
        var out = ""
        for t in turns {
            let role = t.role == "assistant" ? "model" : t.role
            out += "<|turn>\(role)\n\(t.content.trimmingCharacters(in: .whitespacesAndNewlines))<turn|>\n"
        }
        return out + "<|turn>model\n<|channel>thought\n<channel|>"
    }

    /// Gemma-style turns, used if the model's own template is not supported.
    static func gemmaFallbackFormat(_ turns: [LLMTurn]) -> String {
        var out = ""
        var system = ""
        for t in turns {
            switch t.role {
            case "system":
                system = t.content
            case "user":
                let content = system.isEmpty ? t.content : system + "\n\n" + t.content
                system = ""
                out += "<start_of_turn>user\n\(content)<end_of_turn>\n"
            default:
                out += "<start_of_turn>model\n\(t.content)<end_of_turn>\n"
            }
        }
        return out + "<start_of_turn>model\n"
    }

    // MARK: Generation

    /// Generates the reply for the formatted prompt. Reuses the cached beginning of the previous prompt.
    func generate(prompt: String, maxTokens: Int) throws -> String {
        guard let ctx = ctx, let sampler = sampler else { throw AppError("Modell nicht geladen.") }
        let tokens = tokenize(prompt)
        guard !tokens.isEmpty else { return "" }
        guard tokens.count + maxTokens < Int(contextSize) else { throw LLMError.contextFull }

        var common = 0
        while common < cached.count && common < tokens.count && cached[common] == tokens[common] { common += 1 }
        if common == tokens.count { common -= 1 }   // at least one token must be decoded to get new logits
        let memory = llama_get_memory(ctx)
        _ = llama_memory_seq_rm(memory, 0, Int32(common), -1)
        cached = Array(cached.prefix(common))

        var i = common
        while i < tokens.count {
            let n = min(256, tokens.count - i)
            var chunk = Array(tokens[i..<(i + n)])
            let rc = chunk.withUnsafeMutableBufferPointer { buf in
                llama_decode(ctx, llama_batch_get_one(buf.baseAddress, Int32(n)))
            }
            if rc != 0 {
                llama_memory_clear(memory, true)
                cached = []
                throw AppError("Das Modell konnte den Text nicht verarbeiten (Fehler \(rc)).")
            }
            cached.append(contentsOf: chunk)
            i += n
        }

        llama_sampler_reset(sampler)
        var out: [UInt8] = []
        for _ in 0..<maxTokens {
            let token = llama_sampler_sample(sampler, ctx, -1)
            if llama_vocab_is_eog(vocab, token) { break }
            out.append(contentsOf: piece(token))
            var one = [token]
            let rc = one.withUnsafeMutableBufferPointer { buf in
                llama_decode(ctx, llama_batch_get_one(buf.baseAddress, 1))
            }
            if rc != 0 { break }
            cached.append(token)
        }
        return String(decoding: out, as: UTF8.self)
    }
}

#else

/// Stand-in when llama.cpp is not part of the build.
final class LlamaEngine {
    static let isAvailable = false
    let contextSize: Int32 = 2048

    init(path: String) throws {
        throw AppError("Dieser Build enthält kein Sprachmodell.")
    }

    func format(_ turns: [LLMTurn]) -> String {
        return ""
    }

    func generate(prompt: String, maxTokens: Int) throws -> String {
        throw AppError("Dieser Build enthält kein Sprachmodell.")
    }
}

#endif

enum LLMError: Error {
    case contextFull
}
