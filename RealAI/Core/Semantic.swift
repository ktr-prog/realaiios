import Foundation

/// Meaning-based learning for Real AI.
/// - every stored sentence has a meaning vector (from the meaning model)
/// - every piece of feedback becomes an "experience": (sentence, situation vector, reward)
///   👍/👎, reactions, and your own answers ("after something like A, I said B")
/// - to answer, each sentence is scored by how well it did in *similar situations* (kernel over
///   experiences), how well it fits the topic, and the time. The reasoning is kept as a "thought".
final class SemanticMemory {
    static let shared = SemanticMemory()

    struct Experience: Codable {
        var sentenceID: String
        var context: [Float]
        var reward: Float
        var reason: String
        var date: Date
    }

    struct Candidate: Codable {
        var text: String
        var score: Double
        var experience: Double
        var evidence: Int
        var topic: Double
        var time: Double
        var timeReason: String?
    }

    struct Thought: Codable {
        var id: String
        var date: Date
        var input: String
        var understood: [String]       // "„wie gehts dir“ 91 %"
        var candidates: [Candidate]
        var chosen: Int
        var feedback: [String]
        var context: [Float]
        var sentenceID: String
        var remembered: [String]?      // memories saved from this message
        var recalled: [String]?        // memories that came to mind
        var mood: String?              // read by the writing model (words and emojis)
        var intent: String?            // what you meant, in the writing model's words
        var writer: String?            // status of the writing model for this message
    }

    private(set) var vectors: [String: [Float]] = [:]
    private var hashes: [String: UInt64] = [:]
    private(set) var experiences: [Experience] = []
    private var bySentence: [String: [Int]] = [:]
    private(set) var thoughts: [Thought] = []
    private var saveWork: DispatchWorkItem?
    private let ioQueue = DispatchQueue(label: "realai.semantic.io")

    private let vectorURL = Paths.documents.appendingPathComponent("k-AI-bedeutung.bin")
    private let experienceURL = Paths.documents.appendingPathComponent("k-AI-erfahrungen.plist")
    private let thoughtURL = Paths.documents.appendingPathComponent("k-AI-gedanken.plist")

    private init() {
        loadVectors()
        if let d = try? Data(contentsOf: experienceURL), let e = try? PropertyListDecoder().decode([Experience].self, from: d) {
            experiences = e
        }
        if let d = try? Data(contentsOf: thoughtURL), let t = try? PropertyListDecoder().decode([Thought].self, from: d) {
            thoughts = t
        }
        reindex()
    }

    // MARK: Vectors

    static func hash(_ text: String) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for b in text.utf8 {
            h ^= UInt64(b)
            h = h &* 0x100000001b3
        }
        return h
    }

    func needsVector(_ s: Sentence) -> Bool {
        return !s.isImage && hashes[s.id] != SemanticMemory.hash(s.text)
    }

    func setVector(_ v: [Float], for s: Sentence) {
        vectors[s.id] = v
        hashes[s.id] = SemanticMemory.hash(s.text)
        scheduleSave()
    }

    func vector(_ id: String) -> [Float]? {
        return vectors[id]
    }

    var coverage: (have: Int, total: Int) {
        let texts = SentenceStore.shared.sentences.filter { !$0.isImage }
        return (texts.filter { !needsVector($0) }.count, texts.count)
    }

    static func dot(_ a: [Float], _ b: [Float]) -> Double {
        let n = min(a.count, b.count)
        var s: Float = 0
        for i in 0..<n { s += a[i] * b[i] }
        return Double(s)
    }

    static func normalized(_ v: [Float]) -> [Float] {
        var n: Float = 0
        for x in v { n += x * x }
        n = n.squareRoot()
        return n > 0 ? v.map { $0 / n } : v
    }

    /// Situation vector: the latest message, plus half of the one before it.
    func situation(latest: [Float], previous: [Float]?) -> [Float] {
        guard let p = previous, p.count == latest.count else { return latest }
        return SemanticMemory.normalized(zip(latest, p).map { $0 + 0.5 * $1 })
    }

    // e5 similarities are squeezed into roughly 0.7 (unrelated) … 1.0 (same meaning)
    static func percent(_ cos: Double) -> Int {
        return Int(max(0, min(100, (cos - 0.7) / 0.3 * 100)).rounded())
    }

    // MARK: Experiences

    private func reindex() {
        bySentence = [:]
        for (i, e) in experiences.enumerated() { bySentence[e.sentenceID, default: []].append(i) }
    }

    func addExperience(sentenceID: String, context: [Float], reward: Float, reason: String) {
        guard reward != 0, !context.isEmpty else { return }
        experiences.append(Experience(sentenceID: sentenceID, context: context, reward: reward, reason: reason, date: Date()))
        if experiences.count > 4000 {
            experiences.removeFirst(experiences.count - 4000)
            reindex()
        } else {
            bySentence[sentenceID, default: []].append(experiences.count - 1)
        }
        scheduleSave()
    }

    func experienceCount(for id: String) -> Int {
        return bySentence[id]?.count ?? 0
    }

    /// One-time: turn Real AI's learned sentence pairs into experiences.
    func seedFromPairs() {
        guard !UserDefaults.standard.bool(forKey: "semantic-seeded") else { return }
        let store = SentenceStore.shared
        for (from, row) in store.pairs {
            guard let ctx = vectors[from] else { continue }
            for (to, w) in row where abs(w) >= 0.5 && vectors[to] != nil {
                addExperience(sentenceID: to, context: ctx, reward: Float(max(-2, min(3, w * 0.5))), reason: "aus Real-AI-Paaren übernommen")
            }
        }
        UserDefaults.standard.set(true, forKey: "semantic-seeded")
    }

    // MARK: Choosing a reply

    /// Picks the best stored sentence for the situation and records why.
    func choose(message: String, messageVector q: [Float], situation c: [Float], exclude: Set<String>,
                isQuestion: Bool, date: Date, remembered: [String] = [], recalled: [(String, [Float])] = []) -> (Sentence, Thought)? {
        let store = SentenceStore.shared
        let currentKey = TextTools.key(message)

        // what the message sounds like (nearest known sentences)
        var near: [(Double, String)] = []
        for s in store.sentences where !s.isImage && !exclude.contains(s.id) {
            if let v = vectors[s.id] { near.append((SemanticMemory.dot(q, v), s.text)) }
        }
        let understood = near.sorted { $0.0 > $1.0 }.prefix(3).map { "„\($0.1)“ \(SemanticMemory.percent($0.0)) %" }

        var scored: [(Sentence, Candidate)] = []
        for s in store.sentences where !s.isImage {
            guard let v = vectors[s.id] else { continue }
            // 1. experience: how this sentence did in similar situations
            var exp = 0.0
            var evidence = 0
            for i in bySentence[s.id] ?? [] {
                let e = experiences[i]
                let sim = SemanticMemory.dot(e.context, c)
                guard sim > 0.82 else { continue }
                let k = pow((sim - 0.82) / 0.18, 2)
                exp += k * Double(e.reward)
                evidence += 1
            }
            exp = max(-4, min(6, exp))
            // 2. topic: does it talk about the same thing?
            var topic = max(0, min(1, (SemanticMemory.dot(q, v) - 0.75) / 0.2))
            // memories that came to mind pull related sentences a little closer
            for (_, rv) in recalled { topic = max(topic, 0.6 * max(0, min(1, (SemanticMemory.dot(rv, v) - 0.78) / 0.2))) }
            // 3. time: morning, summer, 1 January … as learned from your feedback
            let timeInfo = TimeContext.explain(s.time, now: date)
            let time = max(-3, min(3, timeInfo.0))
            var score = 1.6 * exp + 0.9 * topic + 0.6 * time + 0.15 / Double(1 + s.uses)
            if isQuestion { score += s.isQuestion ? -0.4 : 0.15 }
            if s.key == currentKey || exclude.contains(s.id) { score -= 1.5 }   // do not simply echo your message
            scored.append((s, Candidate(text: s.text, score: score, experience: exp, evidence: evidence, topic: topic,
                                        time: time, timeReason: timeInfo.1)))
        }
        guard !scored.isEmpty else { return nil }
        scored.sort { $0.1.score > $1.1.score }
        let top = Array(scored.prefix(5))
        // mostly the best, sometimes a close runner-up (so it can discover better answers)
        let weights = top.map { exp(2.5 * ($0.1.score - top[0].1.score)) }
        var r = Double.random(in: 0..<weights.reduce(0, +))
        var chosen = 0
        for (i, w) in weights.enumerated() {
            r -= w
            if r < 0 { chosen = i; break }
        }
        let pick = top[chosen].0
        store.markUsed(pick.id)
        let thought = Thought(id: UUID().uuidString, date: date, input: message, understood: Array(understood),
                              candidates: top.map { $0.1 }, chosen: chosen, feedback: [], context: c, sentenceID: pick.id,
                              remembered: remembered.isEmpty ? nil : remembered,
                              recalled: recalled.isEmpty ? nil : recalled.map { $0.0 })
        thoughts.append(thought)
        if thoughts.count > 300 { thoughts.removeFirst(thoughts.count - 300) }
        scheduleSave()
        return (pick, thought)
    }

    /// Adds what the writing model read (may arrive after the reply).
    func annotate(thoughtID: String, mood: String?, intent: String?, remembered: [String], writer: String) {
        guard let i = thoughts.lastIndex(where: { $0.id == thoughtID }) else { return }
        thoughts[i].mood = mood
        thoughts[i].intent = intent
        thoughts[i].remembered = remembered
        thoughts[i].writer = writer
        scheduleSave()
    }

    func thought(_ id: String) -> Thought? {
        return thoughts.last { $0.id == id }
    }

    /// Feedback on a reply: becomes an experience and is noted in the thought.
    func feedback(thoughtID: String, reward: Float, note: String) {
        guard let i = thoughts.lastIndex(where: { $0.id == thoughtID }) else { return }
        let t = thoughts[i]
        addExperience(sentenceID: t.sentenceID, context: t.context, reward: reward, reason: note)
        thoughts[i].feedback.append(note)
        scheduleSave()
    }

    func removeAll() {
        experiences = []
        thoughts = []
        reindex()
        UserDefaults.standard.set(false, forKey: "semantic-seeded")
        scheduleSave()
    }

    // MARK: Persistence

    private func loadVectors() {
        guard let d = try? Data(contentsOf: vectorURL), d.count >= 12 else { return }
        d.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.baseAddress else { return }
            func u32(_ o: Int) -> Int { var x: UInt32 = 0; memcpy(&x, base + o, 4); return Int(x) }
            func u16(_ o: Int) -> Int { var x: UInt16 = 0; memcpy(&x, base + o, 2); return Int(x) }
            guard u32(0) == 0x4345_564B else { return }   // "KVEC"
            let dim = u32(4), count = u32(8)
            var o = 12
            for _ in 0..<count {
                guard o + 2 <= raw.count else { return }
                let idLen = u16(o)
                o += 2
                guard o + idLen + 8 + dim * 4 <= raw.count else { return }
                let id = String(decoding: UnsafeRawBufferPointer(rebasing: raw[o..<(o + idLen)]), as: UTF8.self)
                o += idLen
                var h: UInt64 = 0
                memcpy(&h, base + o, 8)
                o += 8
                var v = [Float](repeating: 0, count: dim)
                v.withUnsafeMutableBytes { dst in _ = memcpy(dst.baseAddress!, base + o, dim * 4) }
                o += dim * 4
                vectors[id] = v
                hashes[id] = h
            }
        }
    }

    private func vectorData() -> Data {
        var d = Data()
        func put32(_ v: UInt32) { var x = v; d.append(Data(bytes: &x, count: 4)) }
        let dim = vectors.values.first?.count ?? 0
        let valid = SentenceStore.shared.sentences.map { $0.id }.filter { vectors[$0]?.count == dim }
        put32(0x4345_564B)
        put32(UInt32(dim))
        put32(UInt32(valid.count))
        for id in valid {
            let idData = Data(id.utf8)
            var len = UInt16(idData.count)
            d.append(Data(bytes: &len, count: 2))
            d.append(idData)
            var h = hashes[id] ?? 0
            d.append(Data(bytes: &h, count: 8))
            vectors[id]!.withUnsafeBytes { d.append(contentsOf: $0) }
        }
        return d
    }

    func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
    }

    func saveNow(sync: Bool = false) {
        saveWork?.cancel()
        saveWork = nil
        let v = vectorData()
        let enc = PropertyListEncoder()
        enc.outputFormat = .binary
        let e = try? enc.encode(experiences)
        let t = try? enc.encode(thoughts)
        let urls = (vectorURL, experienceURL, thoughtURL)
        let write = {
            try? v.write(to: urls.0, options: .atomic)
            if let e = e { try? e.write(to: urls.1, options: .atomic) }
            if let t = t { try? t.write(to: urls.2, options: .atomic) }
        }
        if sync { ioQueue.sync(execute: write) } else { ioQueue.async(execute: write) }
    }
}

extension SemanticMemory.Thought {
    /// Human-readable reasoning for the "Gedanken" tab.
    var explanation: String {
        var s = "Du: \(input)\n\n🕐 Zeitpunkt: \(TimeContext.describe(date))\n\n"
        s += "💭 Gedanke:\n"
        if mood == nil && intent == nil {
            s += "– " + (writer ?? "Schreib-Modell hat nichts geschrieben.") + "\n"
        } else {
            if let m = mood { s += "User wirkt \(m).\n" }
            if let i = intent { s += i.hasSuffix(".") ? i + "\n" : i + ".\n" }
            if let w = writer { s += "(\(w))\n" }
        }
        s += "\n💾 Erinnerungen:\n"
        if let r = remembered, !r.isEmpty {
            s += r.joined(separator: "\n") + "\n"
        } else {
            s += mood == nil && intent == nil ? "– keine (ohne Schreib-Modell merke ich mir nichts)\n" : "– nichts, was ich mir merken müsste\n"
        }
        s += "\n🔎 Verstanden als (ähnlichste bekannte Sätze):\n"
        s += understood.isEmpty ? "– noch nichts Ähnliches bekannt\n" : understood.map { "• \($0)" }.joined(separator: "\n") + "\n"
        if let r = recalled, !r.isEmpty {
            s += "\n🧠 Erinnert sich an:\n" + r.map { "• \($0)" }.joined(separator: "\n") + "\n"
        }
        s += "\n⚖️ Abgewogen:\n"
        for (i, c) in candidates.enumerated() {
            let mark = i == chosen ? "✅" : "▫️"
            var parts: [String] = []
            if c.evidence > 0 {
                parts.append(String(format: "Erfahrung %+.1f aus %d ähnlichen Situation%@", c.experience, c.evidence, c.evidence == 1 ? "" : "en"))
            } else {
                parts.append("noch keine Erfahrung")
            }
            parts.append("Thema \(Int((c.topic * 100).rounded())) %")
            if let r = c.timeReason {
                parts.append(String(format: "Zeit %+.1f (%@)", c.time, r))
            } else {
                parts.append("Zeit: noch nichts gelernt")
            }
            s += "\(mark) „\(c.text)“\n    \(parts.joined(separator: " · ")) → \(String(format: "%.2f", c.score))\n"
        }
        if chosen > 0 { s += "\n🎲 Diesmal die Nummer \(chosen + 1) probiert, um Neues zu lernen.\n" }
        s += "\n📚 Feedback:\n"
        s += feedback.isEmpty ? "– noch keins. Bewerte die Antwort mit 👍/👎 oder reagiere, dann lerne ich daraus." : feedback.map { "• \($0)" }.joined(separator: "\n")
        return s
    }
}
