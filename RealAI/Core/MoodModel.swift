import Foundation

/// Reads the mood of a day from all your messages of that day, with the meaning model:
/// each message is compared with example sentences for each mood (and with the messages of days
/// you corrected), which gives a share in percent per mood; the day is the average of its messages.
/// When you correct a day, its messages become examples for that mood – the next days are read better.
final class MoodModel {
    static let shared = MoodModel()
    static let didChange = Notification.Name("MoodModelDidChange")

    static let moods = ["fröhlich", "traurig", "wütend", "gestresst", "ängstlich", "verliebt", "müde", "neutral"]
    static let emoji: [String: String] = ["fröhlich": "😄", "traurig": "😢", "wütend": "😠", "gestresst": "😩",
                                          "ängstlich": "😰", "verliebt": "🥰", "müde": "😴", "neutral": "😐"]

    /// Starting examples (the meaning model compares your messages with these).
    private static let seeds: [String: [String]] = [
        "fröhlich": ["Mir geht's richtig gut heute 😄", "Ich freu mich so!", "Was für ein schöner Tag", "haha das ist ja geil 😂", "Bin super gut drauf", "Juhu, endlich geklappt 🥳"],
        "traurig": ["Mir geht's echt mies 😢", "Ich bin so traurig", "Ich vermisse sie so sehr", "Heute war ein schlimmer Tag", "Mir ist zum Heulen zumute", "Ich fühl mich so allein"],
        "wütend": ["Ich bin so wütend 😠", "Das regt mich total auf", "Mein Chef nervt mich so", "Ich könnte ausrasten", "So eine Frechheit!", "Lass mich in Ruhe, ich hab keinen Bock"],
        "gestresst": ["Ich hab so viel Stress", "Ich schaff das alles nicht mehr 😩", "Mir wächst alles über den Kopf", "So viel zu tun und keine Zeit", "Ich bin total im Stress mit der Arbeit", "Alles auf einmal, ich dreh durch"],
        "ängstlich": ["Ich hab richtig Angst 😰", "Ich bin so nervös wegen morgen", "Hoffentlich geht das gut", "Ich mach mir große Sorgen", "Mir ist ganz mulmig", "Ich fürchte mich davor"],
        "verliebt": ["Ich bin so verliebt 🥰", "Ich vermisse dich, mein Schatz", "Er ist einfach perfekt", "Ich hab Schmetterlinge im Bauch", "Ich liebe dich ❤️", "Sie ist so süß"],
        "müde": ["Ich bin so müde 😴", "Ich bin total kaputt", "Ich geh gleich schlafen", "Hab kaum geschlafen", "Bin völlig erschöpft", "Gute Nacht, ich bin platt"],
        "neutral": ["Was machst du so?", "Ok", "Hast du heute schon gegessen?", "Wie spät ist es?", "Ich bin gerade zuhause", "Erzähl mal was"]
    ]

    private struct Example: Codable {
        var mood: String
        var vector: [Float]
        var day: String?        // learned from this corrected day
    }

    /// shares per sentence, so a month is quick to show (cleared when you correct a day)
    private var cache: [String: [String: Double]] = [:]

    private var seedVectors: [Example] = []
    private var learned: [Example] = []
    /// days you set yourself ("2026-12-28" → "traurig")
    private(set) var overrides: [String: String] = [:]
    private var preparing = false
    private var waiting: [() -> Void] = []

    private let learnedURL = Paths.documents.appendingPathComponent("k-AI-stimmungen.plist")
    private let overridesURL = Paths.documents.appendingPathComponent("k-AI-stimmung-tage.plist")
    private let seedURL = Paths.support.appendingPathComponent("stimmungs-muster.plist")

    static let dayKey: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private init() {
        let dec = PropertyListDecoder()
        if let d = try? Data(contentsOf: learnedURL), let l = try? dec.decode([Example].self, from: d) { learned = l }
        if let d = try? Data(contentsOf: overridesURL), let o = try? dec.decode([String: String].self, from: d) { overrides = o }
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
        var labels: [String] = []
        var texts: [String] = []
        for m in MoodModel.moods { for t in MoodModel.seeds[m] ?? [] { labels.append(m); texts.append(t) } }
        MeaningService.shared.embed(texts) { [weak self] vectors in
            guard let self = self else { return }
            var out: [Example] = []
            for (i, v) in vectors.enumerated() { if let v = v { out.append(Example(mood: labels[i], vector: v, day: nil)) } }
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

    /// Share per mood (0…1, sums to 1) for one message.
    func shares(for v: [Float]) -> [String: Double] {
        var best: [String: [Double]] = [:]
        for e in seedVectors where e.vector.count == v.count {
            best[e.mood, default: []].append(SemanticMemory.dot(e.vector, v))
        }
        // your corrections count a little more than the starting examples
        for e in learned where e.vector.count == v.count {
            best[e.mood, default: []].append(min(1, SemanticMemory.dot(e.vector, v) + 0.01))
        }
        var score: [String: Double] = [:]
        for (m, sims) in best {
            let top = sims.sorted(by: >).prefix(3)
            score[m] = top.reduce(0, +) / Double(max(1, top.count))
        }
        guard let mx = score.values.max() else { return ["neutral": 1] }
        var p: [String: Double] = [:]
        for (m, s) in score { p[m] = exp(60 * (s - mx)) }
        let sum = p.values.reduce(0, +)
        for (m, x) in p { p[m] = x / sum }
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

    private func shares(sentence sid: String) -> [String: Double]? {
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
        var mood: String
        var shares: [(String, Double)]      // sorted, highest first
        var messages: Int
        var byYou: Bool
    }

    /// Moods of all days (computed fresh, so every new message counts right away).
    func moods() -> [String: DayMood] {
        var out: [String: DayMood] = [:]
        let byDay = isReady ? sentencesByDay() : [:]
        for key in Set(byDay.keys).union(overrides.keys) {
            let list = (byDay[key] ?? []).compactMap { shares(sentence: $0) }
            var total: [String: Double] = [:]
            for p in list { for (m, x) in p { total[m, default: 0] += x / Double(list.count) } }
            let sorted = total.sorted { $0.value > $1.value }.map { ($0.key, $0.value) }
            if let own = overrides[key] {
                out[key] = DayMood(mood: own, shares: sorted, messages: list.count, byYou: true)
            } else if let top = sorted.first {
                out[key] = DayMood(mood: top.0, shares: sorted, messages: list.count, byYou: false)
            }
        }
        return out
    }

    /// You say the day felt different: that day's messages become examples for this mood.
    func correct(day: Date, to mood: String) {
        let key = MoodModel.dayKey.string(from: day)
        overrides[key] = mood
        learned.removeAll { $0.day == key }          // a new correction of the same day replaces the old one
        for v in vectors(on: day) {
            learned.append(Example(mood: mood, vector: v, day: key))
        }
        cache = [:]
        if learned.count > 800 { learned.removeFirst(learned.count - 800) }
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
