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
        var tone: String?
        var toneFit: Double?
        var boundary: String?
        var own: Bool?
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
        var ownText: String?           // the reply the writing model formulated (if any)
        var reward: Float?             // sum of your feedback on this reply
        var askedBack: Bool?           // it did not know such a message and wanted to ask back
        var examples: [String]?        // rated situations it showed the writing model as a model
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
    private let moodToneURL = Paths.documents.appendingPathComponent("k-AI-stimmung-ton.plist")

    static let moods = ["fröhlich", "traurig", "wütend", "gestresst", "ängstlich", "verliebt", "müde", "neutral"]
    static let tones = ["tröstend", "fröhlich", "liebevoll", "frech", "beleidigend", "fragend", "traurig", "neutral"]

    /// moodTone[mood][tone]: how well a sentence that sounds like `tone` fits when you feel `mood`.
    /// Starts with common sense and is learned from your 👍/👎, reactions and answers.
    private(set) var moodTone: [String: [String: Double]] = [
        "traurig": ["tröstend": 0.8, "liebevoll": 0.5, "fröhlich": -0.3, "frech": -0.6, "beleidigend": -1.5],
        "ängstlich": ["tröstend": 0.8, "liebevoll": 0.4, "frech": -0.6, "beleidigend": -1.5],
        "wütend": ["tröstend": 0.4, "fragend": 0.2, "frech": -0.5, "beleidigend": -1.5],
        "gestresst": ["tröstend": 0.6, "liebevoll": 0.2, "frech": -0.3, "beleidigend": -1.5],
        "fröhlich": ["fröhlich": 0.6, "frech": 0.2, "traurig": -0.4, "beleidigend": -1.0],
        "verliebt": ["liebevoll": 0.6, "fröhlich": 0.3, "beleidigend": -1.0],
        "müde": ["tröstend": 0.3, "liebevoll": 0.2, "beleidigend": -1.0],
        "neutral": ["beleidigend": -1.0]
    ]

    func toneFit(mood: String?, tone: String?) -> Double {
        guard let m = mood, let t = tone else { return 0 }
        return moodTone[m]?[t] ?? 0
    }

    private func learnMoodTone(mood: String?, tone: String?, reward: Float) {
        guard let m = mood, let t = tone else { return }
        let old = moodTone[m]?[t] ?? 0
        moodTone[m, default: [:]][t] = max(-3, min(3, old + 0.15 * Double(reward)))
    }

    /// Maps the model's word to one of the fixed moods / tones.
    static func match(_ raw: String?, in list: [String]) -> String? {
        guard let raw = raw else { return nil }
        let k = TextTools.folded(raw)
        for x in list {
            let fx = TextTools.folded(x)
            if k.contains(fx) || (k.count >= 4 && fx.hasPrefix(String(k.prefix(5)))) { return x }
        }
        return nil
    }

    private init() {
        loadVectors()
        if let d = try? Data(contentsOf: experienceURL), let e = try? PropertyListDecoder().decode([Experience].self, from: d) {
            experiences = e
        }
        if let d = try? Data(contentsOf: thoughtURL), let t = try? PropertyListDecoder().decode([Thought].self, from: d) {
            thoughts = t
        }
        if let d = try? Data(contentsOf: moodToneURL),
           let m = try? PropertyListDecoder().decode([String: [String: Double]].self, from: d) {
            moodTone = m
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
                isQuestion: Bool, date: Date, remembered: [String] = [], recalled: [(String, [Float])] = [],
                mood: String? = nil, boundaries: [String] = [], ownID: String? = nil,
                recent: Set<String> = [], ownShare: Double = 0.43, echo: [[Float]] = []) -> (Sentence, Thought)? {
        let store = SentenceStore.shared
        let currentKey = TextTools.key(message)

        // what the message sounds like (nearest known sentences)
        var near: [(Double, String)] = []
        for s in store.sentences where !s.isImage && !exclude.contains(s.id) {
            if let v = vectors[s.id] { near.append((SemanticMemory.dot(q, v), s.text)) }
        }
        let understood = near.sorted { $0.0 > $1.0 }.prefix(3).map { "„\($0.1)“ \(SemanticMemory.percent($0.0)) %" }

        var scored: [(Sentence, Candidate)] = []
        for s in store.sentences where !s.isImage && !recent.contains(s.id) && (s.pending != true || s.id == ownID) {
            guard let v = vectors[s.id] else { continue }
            // never just say back what you have just written
            if echo.contains(where: { $0.count == v.count && SemanticMemory.dot($0, v) > 0.94 }) { continue }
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
            // 4. tone: does it sound right for how you feel?
            let fit = toneFit(mood: mood, tone: s.tone)
            // 5. your limits (e.g. "User möchte nicht beleidigt werden")
            var boundary: String?
            if let t = s.tone, t != "neutral" {
                let stem = String(TextTools.folded(t).prefix(5))
                boundary = boundaries.first { TextTools.folded($0).contains(stem) }
            }
            var score = 1.6 * exp + 0.9 * topic + 0.6 * time + 0.9 * fit + 0.15 / Double(1 + s.uses)
            if isQuestion { score += s.isQuestion ? -0.4 : 0.15 }
            if s.key == currentKey || exclude.contains(s.id) { score -= 1.5 }   // do not simply echo your message
            if boundary != nil { score -= 3 }
            if s.id == ownID { score += 0.5 }      // freshly written for this message
            else if s.byAI == true && evidence == 0 { score -= 0.3 }   // old own sentences without feedback
            var cand = Candidate(text: s.text, score: score, experience: exp, evidence: evidence, topic: topic,
                                 time: time, timeReason: timeInfo.1)
            cand.tone = s.tone
            cand.toneFit = mood != nil && s.tone != nil ? fit : nil
            cand.boundary = boundary
            cand.own = s.byAI == true ? true : nil
            scored.append((s, cand))
        }
        guard !scored.isEmpty else { return nil }
        scored.sort { $0.1.score > $1.1.score }
        var top = Array(scored.prefix(5))
        // the reply written for this message is always weighed, even if your sentences score higher
        if let oid = ownID, !top.contains(where: { $0.0.id == oid }), let own = scored.first(where: { $0.0.id == oid }) {
            if top.count >= 5 { top.removeLast() }
            top.append(own)
        }
        // mostly the best, sometimes a close runner-up (so it can discover better answers)
        var weights = top.map { exp(2.5 * ($0.1.score - top[0].1.score)) }
        // the own reply gets a fair chance (about 3 in 10) unless it has collected bad experience
        if let oid = ownID, let k = top.firstIndex(where: { $0.0.id == oid }), top[k].1.experience >= 0 {
            let others = weights.enumerated().filter { $0.offset != k }.map { $0.element }.reduce(0, +)
            weights[k] = max(weights[k], ownShare * others)
        }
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
        var t = thought
        t.mood = mood
        t.ownText = ownID.flatMap { store.sentence($0)?.text }
        thoughts.append(t)
        if thoughts.count > 300 { thoughts.removeFirst(thoughts.count - 300) }
        scheduleSave()
        return (pick, t)
    }

    /// Adds what the writing model read (may arrive after the reply).
    func annotate(thoughtID: String, mood: String?, intent: String?, remembered: [String], writer: String) {
        guard let i = thoughts.lastIndex(where: { $0.id == thoughtID }) else { return }
        if let m = mood { thoughts[i].mood = m }
        if let it = intent { thoughts[i].intent = it }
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
        learnMoodTone(mood: t.mood, tone: SentenceStore.shared.sentence(t.sentenceID)?.tone, reward: reward)
        thoughts[i].feedback.append(note)
        thoughts[i].reward = (thoughts[i].reward ?? 0) + reward
        scheduleSave()
    }

    /// Earlier situations like this one that you rated: (your message, its reply). Shown to the writing model.
    func examples(near c: [Float]) -> (good: [(String, String)], bad: [(String, String)]) {
        var good: [(Double, String, String)] = []
        var bad: [(Double, String, String)] = []
        for t in thoughts {
            guard let r = t.reward, r != 0, t.candidates.indices.contains(t.chosen), t.context.count == c.count else { continue }
            let sim = SemanticMemory.dot(t.context, c)
            guard sim > 0.86 else { continue }
            let item = (sim, String(t.input.prefix(120)), t.candidates[t.chosen].text)
            if r > 0 { good.append(item) } else { bad.append(item) }
        }
        func best(_ list: [(Double, String, String)], _ n: Int) -> [(String, String)] {
            var seen = Set<String>()
            var out: [(String, String)] = []
            for x in list.sorted(by: { $0.0 > $1.0 }) where !seen.contains(x.2) {
                seen.insert(x.2)
                out.append((x.1, x.2))
                if out.count >= n { break }
            }
            return out
        }
        return (best(good, 2), best(bad, 1))
    }

    /// How familiar a message is: the closest stored sentence (1 = known, ~0.75 = nothing like it).
    func familiarity(_ q: [Float], exclude: Set<String>) -> Double {
        var best = 0.0
        for s in SentenceStore.shared.sentences where !s.isImage && !exclude.contains(s.id) {
            if let v = vectors[s.id] { best = max(best, SemanticMemory.dot(q, v)) }
        }
        return best
    }

    /// Sum of all feedback a sentence got.
    func rewardSum(for id: String) -> Float {
        return (bySentence[id] ?? []).reduce(0) { $0 + experiences[$1].reward }
    }

    func setExamples(thoughtID: String, examples: [String]) {
        guard let i = thoughts.lastIndex(where: { $0.id == thoughtID }) else { return }
        if !examples.isEmpty { thoughts[i].examples = examples }
        scheduleSave()
    }

    func setOwnOptions(thoughtID: String, texts: [String], askedBack: Bool, examples: [String]) {
        guard let i = thoughts.lastIndex(where: { $0.id == thoughtID }) else { return }
        thoughts[i].ownText = texts.isEmpty ? nil : texts.map { "„\($0)“" }.joined(separator: " · ")
        if askedBack { thoughts[i].askedBack = true }
        if !examples.isEmpty { thoughts[i].examples = examples }
        scheduleSave()
    }

    func markAskedBack(thoughtID: String) {
        guard let i = thoughts.lastIndex(where: { $0.id == thoughtID }) else { return }
        thoughts[i].askedBack = true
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
        let mt = try? enc.encode(moodTone)
        let mtURL = moodToneURL
        let urls = (vectorURL, experienceURL, thoughtURL)
        let write = {
            try? v.write(to: urls.0, options: .atomic)
            if let e = e { try? e.write(to: urls.1, options: .atomic) }
            if let t = t { try? t.write(to: urls.2, options: .atomic) }
            if let mt = mt { try? mt.write(to: mtURL, options: .atomic) }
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
            if askedBack == true { s += "🤔 So etwas kenne ich noch nicht – nächstes Mal frage ich nach.\n" }
            if let o = ownText { s += "✍️ Neu im Gedächtnis fürs nächste Mal: \(o)\n" }
            if let w = writer { s += "(\(w))\n" }
        }
        if let ex = examples, !ex.isEmpty {
            s += "\n📖 Daran habe ich mich orientiert (von dir bewertet):\n" + ex.joined(separator: "\n") + "\n"
        }
        s += "\n💾 Erinnerungen:\n"
        if let r = remembered, !r.isEmpty {
            // "@fact:<id>" = the memory as it is stored now (edited or deleted in the memory vault)
            s += r.map { line -> String in
                guard line.hasPrefix("@fact:") else { return line }
                guard let f = UserFacts.shared.fact(id: String(line.dropFirst(6))) else { return "🗑 (inzwischen gelöscht)" }
                let icon = UserFacts.icons[f.category] ?? "•"
                return "✅ \(icon) \(f.category): \(UserFacts.display(f.value))" + (f.dateLabel.map { " (\($0))" } ?? "")
            }.joined(separator: "\n") + "\n"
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
            if let t = c.tone {
                if let f = c.toneFit { parts.append(String(format: "klingt %@, passt zur Stimmung %+.1f", t, f)) }
                else { parts.append("klingt \(t)") }
            }
            if let b = c.boundary { parts.append("🚫 Grenze: \(b)") }
            if c.own == true { parts.append("vom Schreib-Modell") }
            let ownMark = c.own == true ? "✍️ " : ""
            s += "\(mark) \(ownMark)„\(c.text)“\n    \(parts.joined(separator: " · ")) → \(String(format: "%.2f", c.score))\n"
        }
        if chosen > 0 { s += "\n🎲 Diesmal die Nummer \(chosen + 1) probiert, um Neues zu lernen.\n" }
        s += "\n📚 Feedback:\n"
        s += feedback.isEmpty ? "– noch keins. Bewerte die Antwort mit 👍/👎 oder reagiere, dann lerne ich daraus." : feedback.map { "• \($0)" }.joined(separator: "\n")
        return s
    }
}
