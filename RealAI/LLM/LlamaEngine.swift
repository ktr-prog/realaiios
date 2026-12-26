import Foundation

/// One chat turn for the model.
struct LLMTurn {
    let role: String      // "system", "user" or "assistant"
    let content: String
}

enum LLMError: Error {
    case contextFull
    case aborted
}

/// Set to true to stop a running generation (read from llama.cpp's worker threads).
var llamaAbortRequested = false

/// Last log lines from llama.cpp (shown when loading fails).
var llamaLogLines: [String] = []
private let llamaLogLock = NSLock()

func llamaRecentErrors() -> String {
    llamaLogLock.lock()
    defer { llamaLogLock.unlock() }
    let interesting = llamaLogLines.filter { $0.range(of: "error|fail|unknown|unsupported|cannot|mmap|memory", options: [.regularExpression, .caseInsensitive]) != nil }
    return (interesting.isEmpty ? Array(llamaLogLines.suffix(3)) : Array(interesting.suffix(4))).joined(separator: "\n")
}

/// Largest block of address space the app can reserve right now (diagnostics).
func largestMappableGB() -> Double {
    var lo = 0, hi = 8 * 1024   // MB
    while lo < hi {
        let mid = (lo + hi + 1) / 2
        let size = mid * 1024 * 1024
        let p = mmap(nil, size, PROT_NONE, MAP_PRIVATE | MAP_ANON, -1, 0)
        if p != MAP_FAILED {
            munmap(p, size)
            lo = mid
        } else {
            hi = mid - 1
        }
    }
    return Double(lo) / 1024
}

/// Checks whether iOS lets the app map the whole model file into its address space.
func probeMapping(_ url: URL) -> String? {
    let fd = open(url.path, O_RDONLY)
    guard fd >= 0 else { return "Datei kann nicht geöffnet werden (errno \(errno))." }
    defer { close(fd) }
    var st = stat()
    guard fstat(fd, &st) == 0 else { return "Dateigröße unbekannt." }
    let size = Int(st.st_size)
    #if HAVE_LLAMA
    // llama.cpp maps into the reservation made at launch, so a fresh block is not needed
    if kai_reserve_for_file(url.path) == 1 && kai_reserved_size() >= size { return nil }
    #endif
    let p = mmap(nil, size, PROT_READ, MAP_PRIVATE, fd, 0)
    if p == MAP_FAILED {
        let gb = String(format: "%.1f", Double(size) / 1_073_741_824)
        let reason = String(cString: strerror(errno))
        return "iOS erlaubt der App nicht, die \(gb)-GB-Datei einzublenden (\(reason)). " +
               "Größter freier Block gerade: \(String(format: "%.2f", largestMappableGB())) GB. " +
               "Schließ die App einmal ganz (aus dem App-Umschalter wischen) und öffne sie neu – beim Start wird der Platz reserviert."
    }
    munmap(p, size)
    return nil
}

#if HAVE_LLAMA

/// Thin wrapper around llama.cpp, tuned for 2 GB devices (CPU only). Use it from one queue.
final class LlamaEngine {
    static let isAvailable = true
    private static var backendReady = false

    let contextSize: Int32
    private var model: OpaquePointer?
    private var ctx: OpaquePointer?
    private var vocab: OpaquePointer?
    private var sampler: UnsafeMutablePointer<llama_sampler>?
    /// Tokens currently in the KV cache (the next turn reuses the unchanged beginning).
    private(set) var cached: [llama_token] = []
    /// Live status ("liest 128/400", "schreibt 12"), called on the model queue.
    var onProgress: ((String) -> Void)?

    init(path: String, contextSize: Int32 = 1536) throws {
        self.contextSize = contextSize
        if !LlamaEngine.backendReady {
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
            LlamaEngine.backendReady = true
        }
        if let problem = probeMapping(URL(fileURLWithPath: path)) { throw AppError(problem) }
        var mp = llama_model_default_params()
        mp.n_gpu_layers = 0
        mp.load_mode = LLAMA_LOAD_MODE_MMAP   // weights stay in the file; iOS can drop and re-read pages
        mp.lazy_mode = LLAMA_LAZY_MODE_ON     // large marked tensors (per-layer embeddings) read on demand
        mp.use_extra_bufts = false            // no repacked copies of the weights in RAM
        guard let m = llama_model_load_from_file(path, mp) else {
            throw AppError("Das Modell konnte nicht geladen werden.\n" + llamaRecentErrors())
        }
        model = m

        // smallest memory first: quantized K/V cache (needs flash attention), then plain settings
        var c = LlamaEngine.makeContext(m, n: contextSize, compact: true)
        if c == nil { c = LlamaEngine.makeContext(m, n: contextSize, compact: false) }
        guard let context = c else {
            llama_model_free(m)
            model = nil
            throw AppError("Für das Modell ist nicht genug Arbeitsspeicher frei.\n" + llamaRecentErrors())
        }
        ctx = context
        vocab = llama_model_get_vocab(m)

        let chain = llama_sampler_chain_init(llama_sampler_chain_default_params())
        llama_sampler_chain_add(chain, llama_sampler_init_top_k(40))
        llama_sampler_chain_add(chain, llama_sampler_init_top_p(0.95, 1))
        llama_sampler_chain_add(chain, llama_sampler_init_temp(0.85))
        llama_sampler_chain_add(chain, llama_sampler_init_dist(UInt32.random(in: 1...UInt32.max)))
        sampler = chain
    }

    private static func makeContext(_ m: OpaquePointer, n: Int32, compact: Bool) -> OpaquePointer? {
        var cp = llama_context_default_params()
        cp.n_ctx = UInt32(n)
        cp.n_batch = 64           // small compute buffers, visible progress
        cp.n_ubatch = 64
        cp.n_seq_max = 1
        cp.n_threads = 2          // A11: the two fast cores; the slow ones only add waiting
        cp.n_threads_batch = 4    // reading the prompt is compute-bound: the slow cores help a little
        cp.no_perf = true
        cp.swa_full = false       // small sliding-window cache
        cp.abort_callback = { _ in return llamaAbortRequested }
        if compact {
            cp.flash_attn_type = LLAMA_FLASH_ATTN_TYPE_ENABLED
            cp.type_k = GGML_TYPE_Q8_0
            cp.type_v = GGML_TYPE_Q8_0
        }
        return llama_init_from_model(m, cp)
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

    func format(_ turns: [LLMTurn], addGenerationPrompt: Bool = true) -> String {
        let template = llama_model_chat_template(model, nil)
        if let t = template, String(cString: t).contains("<|turn>") {
            return LlamaEngine.gemma4Format(turns, addGenerationPrompt: addGenerationPrompt)
        }
        let cStrings = turns.map { (strdup($0.role)!, strdup($0.content)!) }
        defer { for (a, b) in cStrings { free(a); free(b) } }
        var messages = cStrings.map { llama_chat_message(role: UnsafePointer($0.0), content: UnsafePointer($0.1)) }
        var buf = [CChar](repeating: 0, count: turns.reduce(0) { $0 + $1.content.utf8.count } * 2 + 2048)
        var n = llama_chat_apply_template(template, &messages, messages.count, addGenerationPrompt, &buf, Int32(buf.count))
        if n > Int32(buf.count) {
            buf = [CChar](repeating: 0, count: Int(n) + 1)
            n = llama_chat_apply_template(template, &messages, messages.count, addGenerationPrompt, &buf, Int32(buf.count))
        }
        if n < 0 { return LlamaEngine.gemmaFallbackFormat(turns) }
        return String(decoding: buf.prefix(Int(n)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// Gemma 4 chat format (as in Google's template, thinking off). BOS is added by the tokenizer.
    static func gemma4Format(_ turns: [LLMTurn], addGenerationPrompt: Bool = true) -> String {
        var out = ""
        for t in turns {
            let role = t.role == "assistant" ? "model" : t.role
            out += "<|turn>\(role)\n\(t.content.trimmingCharacters(in: .whitespacesAndNewlines))<turn|>\n"
        }
        return addGenerationPrompt ? out + "<|turn>model\n<|channel>thought\n<channel|>" : out
    }

    /// Gemma 3 style turns, used if the model's own template is not supported.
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

    // MARK: Evaluation

    /// Brings the KV cache to `tokens` minus the last `keepLast`, reusing the common beginning.
    private func sync(_ tokens: [llama_token], keepLast: Int) throws {
        guard let ctx = ctx else { throw AppError("Modell nicht geladen.") }
        let target = tokens.count - keepLast
        var common = 0
        while common < cached.count && common < target && cached[common] == tokens[common] { common += 1 }
        let memory = llama_get_memory(ctx)
        if common < cached.count {
            if !llama_memory_seq_rm(memory, 0, Int32(common), -1) {
                llama_memory_clear(memory, true)
                common = 0
            }
            cached = Array(cached.prefix(common))
        }
        var i = common
        while i < target {
            onProgress?("liest \(i - common)/\(target - common)")
            let n = min(64, target - i)
            var chunk = Array(tokens[i..<(i + n)])
            let rc = chunk.withUnsafeMutableBufferPointer { buf in
                llama_decode(ctx, llama_batch_get_one(buf.baseAddress, Int32(n)))
            }
            if rc == 2 {
                llama_memory_clear(memory, true)
                cached = []
                throw LLMError.aborted
            }
            if rc != 0 {
                llama_memory_clear(memory, true)
                cached = []
                throw AppError("Das Modell konnte den Text nicht verarbeiten (Fehler \(rc)).")
            }
            cached.append(contentsOf: chunk)
            i += n
        }
    }

    /// Pre-computes the beginning of a prompt (e.g. the system prompt) so the first reply is faster.
    func prefill(_ text: String) throws {
        let tokens = tokenize(text)
        guard !tokens.isEmpty, tokens.count < Int(contextSize) - 200 else { return }
        try sync(tokens, keepLast: 0)
    }

    /// Generates the reply for the formatted prompt.
    func generate(prompt: String, maxTokens: Int, maxLines: Int = 5) throws -> String {
        guard let ctx = ctx, let sampler = sampler else { throw AppError("Modell nicht geladen.") }
        let tokens = tokenize(prompt)
        guard !tokens.isEmpty else { return "" }
        guard tokens.count + maxTokens < Int(contextSize) else { throw LLMError.contextFull }

        try sync(tokens, keepLast: 1)   // the last prompt token is decoded below to get fresh logits
        var next = tokens[tokens.count - 1]
        llama_sampler_reset(sampler)
        var out: [UInt8] = []
        var lines = 0
        for _ in 0...maxTokens {
            var one = [next]
            let rc = one.withUnsafeMutableBufferPointer { buf in
                llama_decode(ctx, llama_batch_get_one(buf.baseAddress, 1))
            }
            if rc == 2 { throw LLMError.aborted }
            if rc != 0 { break }
            cached.append(next)
            onProgress?("schreibt · \(cached.count - tokens.count + 1) Tokens")
            let token = llama_sampler_sample(sampler, ctx, -1)
            if llama_vocab_is_eog(vocab, token) { break }
            let bytes = piece(token)
            out.append(contentsOf: bytes)
            lines += bytes.filter { $0 == 10 }.count
            if lines >= maxLines { break }
            next = token
        }
        return String(decoding: out, as: UTF8.self)
    }

    // MARK: Saving the conversation state (fast restart)

    func saveState(to path: String) -> Bool {
        guard let ctx = ctx, !cached.isEmpty else { return false }
        return cached.withUnsafeBufferPointer { buf in
            llama_state_save_file(ctx, path, buf.baseAddress, buf.count)
        }
    }

    func loadState(from path: String) -> Bool {
        guard let ctx = ctx else { return false }
        var tokens = [llama_token](repeating: 0, count: Int(contextSize))
        var count = 0
        let ok = tokens.withUnsafeMutableBufferPointer { buf in
            llama_state_load_file(ctx, path, buf.baseAddress, buf.count, &count)
        }
        if ok {
            cached = Array(tokens.prefix(count))
        } else {
            llama_memory_clear(llama_get_memory(ctx), true)
            cached = []
        }
        return ok
    }
}

#else

/// Stand-in when llama.cpp is not part of the build.
final class LlamaEngine {
    static let isAvailable = false
    let contextSize: Int32 = 1536

    init(path: String, contextSize: Int32 = 1536) throws {
        throw AppError("Dieser Build enthält kein Sprachmodell.")
    }

    func format(_ turns: [LLMTurn], addGenerationPrompt: Bool = true) -> String { return "" }
    func prefill(_ text: String) throws {}
    func generate(prompt: String, maxTokens: Int, maxLines: Int = 5) throws -> String {
        throw AppError("Dieser Build enthält kein Sprachmodell.")
    }
    func saveState(to path: String) -> Bool { return false }
    func loadState(from path: String) -> Bool { return false }
}

#endif
