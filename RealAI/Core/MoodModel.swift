import Foundation

/// Mood on a scale 1 (sehr schlecht) … 5 (Spitze), read by the meaning model.
/// Each of your messages gets a level (compared with example sentences, and with messages you corrected);
/// you can change it at the message. The day's overall mood (face at the top, calendar) is the average of
/// its messages. A correction turns the message into an example for that level, so the next ones are read better.
final class MoodModel {
    static let shared = MoodModel()
    static let didChange = Notification.Name("MoodModelDidChange")

    /// 5 = Spitze … 1 = sehr schlecht
    static let levels = [5, 4, 3, 2, 1]

    /// Starting examples per level (the meaning model compares your messages with these).
    private static let seeds: [Int: [String]] = [
        5: ["Mir geht's richtig super!", "Bester Tag überhaupt 😄", "Ich bin so glücklich", "Juhu, endlich geklappt 🥳", "Ich bin total verliebt 🥰", "Alles läuft perfekt"],
        4: ["Mir geht's gut", "War ein schöner Tag", "Ganz entspannt heute 😊", "Hat Spaß gemacht", "Ich freu mich auf morgen", "Läuft ganz gut"],
        3: ["Ganz okay", "Was machst du so?", "Ich bin gerade zuhause", "Nichts Besonderes heute", "Geht so", "Hast du heute schon gegessen?"],
        2: ["Bin ziemlich gestresst", "Ich bin müde und genervt", "War kein guter Tag", "Mich nervt alles 😒", "Ich mach mir Sorgen", "Bin total kaputt"],
        1: ["Mir geht's richtig mies 😢", "Ich bin so traurig", "Ich kann nicht mehr", "Ich hab solche Angst", "Ich bin so wütend 😠", "Heute war ein schrecklicher Tag"]
    ]

    private struct Example: Codable {
        var level: Int
        var vector: [Float]
        var message: String?        // learned from this corrected message
    }

    private var seedVectors: [Example] = []
    private var learned: [Example] = []
    /// levels you set at a message (message id → level)
    private(set) var corrections: [String: Int] = [:]
    /// shares per sentence (cleared when you correct something)
    private var cache: [String: [Int: Double]] = [:]
    private var preparing = false
    private var waiting: [() -> Void] = []

    private let learnedURL = Paths.documents.appendingPathComponent("k-AI-stimmung-lernen.plist")
    private let correctionsURL = Paths.documents.appendingPathComponent("k-AI-stimmung-nachrichten.plist")
    private let seedURL = Paths.support.appendingPathComponent("stimmungs-skala-muster.plist")

    static let dayKey: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private init() {
        let dec = PropertyListDecoder()
        if let d = try? Data(contentsOf: learnedURL), let l = try? dec.decode([Example].self, from: d) { learned = l }
        if let d = try? Data(contentsOf: correctionsURL), let c = try? dec.decode([String: Int].self, from: d) { corrections = c }
        if let d = try? Data(contentsOf: seedURL), let s = try? dec.decode([Example].self, from: d),
           s.count == MoodModel.seeds.values.reduce(0, { $0 + $1.count }) { seedVectors = s }
        // the earlier day-based corrections are gone
        for old in ["k-AI-stimmung-beispiele.plist", "k-AI-stimmung-skala.plist", "k-AI-stimmungen.plist", "k-AI-stimmung-tage.plist"] {
            try? FileManager.default.removeItem(at: Paths.documents.appendingPathComponent(old))
        }
    }

    var isReady: Bool { return !seedVectors.isEmpty && MeaningService.shared.isReady }

    /// Embeds the starting examples once (needs the meaning model).
    func prepare(_ completion: @escaping () -> Void) {
        if !seedVectors.isEmpty { completion(); return }
        guard MeaningService.shared.isReady else { completion(); return }
        waiting.append(completion)
        guard !preparing else { return }
        preparing = true
        var labels: [Int] = []
        var texts: [String] = []
        for l in MoodModel.levels { for t in MoodModel.seeds[l] ?? [] { labels.append(l); texts.append(t) } }
        MeaningService.shared.embed(texts) { [weak self] vectors in
            guard let self = self else { return }
            var out: [Example] = []
            for (i, v) in vectors.enumerated() { if let v = v { out.append(Example(level: labels[i], vector: v, message: nil)) } }
            if out.count == texts.count {
                self.seedVectors = out
                if let d = try? PropertyListEncoder().encode(out) { try? d.write(to: self.seedURL, options: .atomic) }
            }
            self.preparing = false
            let w = self.waiting
            self.waiting = []
            w.forEach { $0() }
            NotificationCenter.default.post(name: MoodModel.didChange, object: nil)
        }
    }

    /// Share per level (0…1, sums to 1) for one message vector.
    func shares(for v: [Float]) -> [Int: Double] {
        var sims: [Int: [Double]] = [:]
        for e in seedVectors where e.vector.count == v.count {
            sims[e.level, default: []].append(SemanticMemory.dot(e.vector, v))
        }
        // your corrections count a little more than the starting examples
        for e in learned where e.vector.count == v.count {
            sims[e.level, default: []].append(min(1, SemanticMemory.dot(e.vector, v) + 0.01))
        }
        var score: [Int: Double] = [:]
        for (l, list) in sims {
            let top = list.sorted(by: >).prefix(3)
            score[l] = top.reduce(0, +) / Double(max(1, top.count))
        }
        guard let mx = score.values.max() else { return [3: 1] }
        var p: [Int: Double] = [:]
        for (l, s) in score { p[l] = exp(60 * (s - mx)) }
        let sum = p.values.reduce(0, +)
        for (l, x) in p { p[l] = x / sum }
        return p
    }

    private func shares(sentence sid: String) -> [Int: Double]? {
        if let c = cache[sid] { return c }
        guard let v = SemanticMemory.shared.vector(sid) else { return nil }
        let p = shares(for: v)
        cache[sid] = p
        return p
    }

    /// Shares of one message: what you set, or what the app reads.
    private func shares(message m: ChatMessage) -> [Int: Double]? {
        if let own = corrections[m.id] { return [own: 1] }
        guard isReady, let sid = m.sentenceID else { return nil }
        return shares(sentence: sid)
    }

    private static func score(_ p: [Int: Double]) -> Double {
        return p.reduce(0.0) { $0 + Double($1.key) * $1.value }
    }

    /// The level shown next to one of your messages (nil: not readable yet).
    func level(of m: ChatMessage) -> Int? {
        guard m.kind == .user, m.imageName == nil, let p = shares(message: m) else { return nil }
        return max(1, min(5, Int(MoodModel.score(p).rounded())))
    }

    func isCorrected(_ m: ChatMessage) -> Bool { return corrections[m.id] != nil }

    struct DayMood {
        var score: Double                 // 1…5, average over all messages of the day
        var level: Int                    // the face shown (rounded score)
        var shares: [(Int, Double)]       // share per level, 5 first
        var messages: Int
        var corrected: Int                // how many of them you set yourself
    }

    /// Moods of all days (computed fresh, so every message and every correction counts right away).
    func moods() -> [String: DayMood] {
        var perDay: [String: [[Int: Double]]] = [:]
        var correctedPerDay: [String: Int] = [:]
        for m in ChatLog.shared.messages where m.kind == .user && m.imageName == nil {
            guard let d = m.date, let p = shares(message: m) else { continue }
            let key = MoodModel.dayKey.string(from: d)
            perDay[key, default: []].append(p)
            if corrections[m.id] != nil { correctedPerDay[key, default: 0] += 1 }
        }
        var out: [String: DayMood] = [:]
        for (key, list) in perDay {
            var total: [Int: Double] = [:]
            for p in list { for (l, x) in p { total[l, default: 0] += x / Double(list.count) } }
            let score = MoodModel.score(total)
            out[key] = DayMood(score: score, level: max(1, min(5, Int(score.rounded()))),
                               shares: MoodModel.levels.map { ($0, total[$0] ?? 0) },
                               messages: list.count, corrected: correctedPerDay[key] ?? 0)
        }
        return out
    }

    /// You set the level of a message: it counts like that for the day, and it becomes an example.
    func correct(_ m: ChatMessage, to level: Int) {
        corrections[m.id] = level
        learned.removeAll { $0.message == m.id }       // a new correction of the same message replaces the old one
        if let sid = m.sentenceID, let v = SemanticMemory.shared.vector(sid) {
            learned.append(Example(level: level, vector: v, message: m.id))
        }
        if learned.count > 800 { learned.removeFirst(learned.count - 800) }
        cache = [:]
        save()
        NotificationCenter.default.post(name: MoodModel.didChange, object: nil)
    }

    /// Back to what the app reads for this message.
    func resetCorrection(_ m: ChatMessage) {
        corrections[m.id] = nil
        learned.removeAll { $0.message == m.id }
        cache = [:]
        save()
        NotificationCenter.default.post(name: MoodModel.didChange, object: nil)
    }

    /// A message was edited: read it again.
    func forget(_ sentenceID: String) { cache[sentenceID] = nil }

    private func save() {
        let enc = PropertyListEncoder()
        enc.outputFormat = .binary
        if let d = try? enc.encode(learned) { try? d.write(to: learnedURL, options: .atomic) }
        if let d = try? enc.encode(corrections) { try? d.write(to: correctionsURL, options: .atomic) }
    }
}
