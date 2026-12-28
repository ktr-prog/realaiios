import Foundation

/// Reads how a day went (1 = sehr schlecht … 5 = Spitze) from all your messages of that day, with the
/// meaning model: each message is compared with example sentences for each level (and with the messages
/// of days you corrected), which gives a share in percent per level; the day is the average of its messages.
/// When you correct a day, its messages become examples for that level – the next days are read better.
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
        var day: String?        // learned from this corrected day
    }

    private var seedVectors: [Example] = []
    private var learned: [Example] = []
    /// days you set yourself ("2026-12-28" → 4)
    private(set) var overrides: [String: Int] = [:]
    /// shares per sentence, so a month is quick to show (cleared when you correct a day)
    private var cache: [String: [Int: Double]] = [:]
    private var preparing = false
    private var waiting: [() -> Void] = []

    private let learnedURL = Paths.documents.appendingPathComponent("k-AI-stimmung-beispiele.plist")
    private let overridesURL = Paths.documents.appendingPathComponent("k-AI-stimmung-skala.plist")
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
        if let d = try? Data(contentsOf: overridesURL), let o = try? dec.decode([String: Int].self, from: d) { overrides = o }
        if let d = try? Data(contentsOf: seedURL), let s = try? dec.decode([Example].self, from: d),
           s.count == MoodModel.seeds.values.reduce(0, { $0 + $1.count }) { seedVectors = s }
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
            for (i, v) in vectors.enumerated() { if let v = v { out.append(Example(level: labels[i], vector: v, day: nil)) } }
            if out.count == texts.count {
                self.seedVectors = out
                if let d = try? PropertyListEncoder().encode(out) { try? d.write(to: self.seedURL, options: .atomic) }
            }
            self.preparing = false
            let w = self.waiting
            self.waiting = []
            w.forEach { $0() }
        }
    }

    /// Share per level (0…1, sums to 1) for one message.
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

    /// Your messages (sentence ids) per day, in one pass over the chat.
    private func sentencesByDay() -> [String: [String]] {
        var out: [String: [String]] = [:]
        var seen = Set<String>()
        for m in ChatLog.shared.messages where m.kind == .user && m.imageName == nil {
            guard let d = m.date, let sid = m.sentenceID else { continue }
            let key = MoodModel.dayKey.string(from: d)
            if seen.insert(key + sid).inserted { out[key, default: []].append(sid) }
        }
        return out
    }

    private func shares(sentence sid: String) -> [Int: Double]? {
        if let c = cache[sid] { return c }
        guard let v = SemanticMemory.shared.vector(sid) else { return nil }
        let p = shares(for: v)
        cache[sid] = p
        return p
    }

    private func vectors(on day: Date) -> [[Float]] {
        let ids = sentencesByDay()[MoodModel.dayKey.string(from: day)] ?? []
        return ids.compactMap { SemanticMemory.shared.vector($0) }
    }

    struct DayMood {
        var score: Double                 // 1…5, average over all messages of the day
        var level: Int                    // the face shown (rounded score, or what you set)
        var shares: [(Int, Double)]       // share per level, 5 first
        var messages: Int
        var byYou: Bool
    }

    /// Moods of all days (computed fresh, so every new message counts right away).
    func moods() -> [String: DayMood] {
        var out: [String: DayMood] = [:]
        let byDay = isReady ? sentencesByDay() : [:]
        for key in Set(byDay.keys).union(overrides.keys) {
            let list = (byDay[key] ?? []).compactMap { shares(sentence: $0) }
            var total: [Int: Double] = [:]
            for p in list { for (l, x) in p { total[l, default: 0] += x / Double(list.count) } }
            let score = total.reduce(0.0) { $0 + Double($1.key) * $1.value }
            let shares = MoodModel.levels.map { ($0, total[$0] ?? 0) }
            if let own = overrides[key] {
                out[key] = DayMood(score: list.isEmpty ? Double(own) : score, level: own, shares: shares,
                                   messages: list.count, byYou: true)
            } else if !list.isEmpty {
                out[key] = DayMood(score: score, level: max(1, min(5, Int(score.rounded()))), shares: shares,
                                   messages: list.count, byYou: false)
            }
        }
        return out
    }

    /// You say the day felt different: that day's messages become examples for this level.
    func correct(day: Date, to level: Int) {
        let key = MoodModel.dayKey.string(from: day)
        overrides[key] = level
        learned.removeAll { $0.day == key }          // a new correction of the same day replaces the old one
        for v in vectors(on: day) {
            learned.append(Example(level: level, vector: v, day: key))
        }
        if learned.count > 800 { learned.removeFirst(learned.count - 800) }
        cache = [:]
        save()
        NotificationCenter.default.post(name: MoodModel.didChange, object: nil)
    }

    /// A message was edited: read it again.
    func forget(_ sentenceID: String) { cache[sentenceID] = nil }

    /// Back to what the app reads (your earlier examples stay learned).
    func resetOverride(day: Date) {
        overrides[MoodModel.dayKey.string(from: day)] = nil
        save()
        NotificationCenter.default.post(name: MoodModel.didChange, object: nil)
    }

    private func save() {
        let enc = PropertyListEncoder()
        enc.outputFormat = .binary
        if let d = try? enc.encode(learned) { try? d.write(to: learnedURL, options: .atomic) }
        if let d = try? enc.encode(overrides) { try? d.write(to: overridesURL, options: .atomic) }
    }
}
