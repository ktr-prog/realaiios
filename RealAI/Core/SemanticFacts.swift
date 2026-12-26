import Foundation

/// Finds facts about you with the meaning model instead of fixed text rules: each of your sentences is
/// compared (by meaning) with example sentences for every kind of memory and with small-talk examples.
/// It learns: a memory you delete becomes a "not a memory" example, one you add becomes a new example.
final class SemanticFacts {
    static let shared = SemanticFacts()

    struct Detection {
        let category: String
        let percent: Int
        let example: String
        /// shown in the thought: why it was or was not remembered
        let explanation: String
        let remember: Bool
    }

    /// Example sentences per kind of memory.
    static let examples: [String: [String]] = [
        "Name": ["ich heiße Max", "mein Name ist Lisa", "nenn mich Tom", "alle nennen mich Jojo"],
        "Alter": ["ich bin 17 Jahre alt", "ich werde bald 30", "ich bin schon 45"],
        "Geburtstag": ["ich habe am 3. Mai Geburtstag", "mein Geburtstag ist im Juni", "nächste Woche ist mein Geburtstag"],
        "Wohnort": ["ich wohne in Berlin", "ich lebe in einer kleinen Stadt", "ich komme aus Hamburg", "ich bin auf dem Land aufgewachsen"],
        "Arbeit & Schule": ["ich arbeite als Mechaniker", "ich gehe in die zehnte Klasse", "ich studiere Informatik",
                            "ich mache eine Ausbildung zum Koch", "mein Chef nervt mich jeden Tag"],
        "Familie & Tiere": ["ich habe einen Hund", "meine Katze heißt Mimi", "meine Schwester ist älter als ich",
                            "meine Freundin heißt Anna", "ich habe zwei Kinder"],
        "Mag": ["ich mag Pizza", "ich liebe Musik", "ich spiele gern Fußball", "mein Lieblingsessen ist Lasagne", "ich höre am liebsten Rap"],
        "Mag nicht": ["ich hasse Montage", "ich mag keine Tomaten", "ich kann Spinnen nicht ausstehen", "Horrorfilme finde ich furchtbar"],
        "Gesundheit": ["ich bin allergisch gegen Nüsse", "ich vertrage keine Milch", "ich habe Asthma"],
        "Pläne & Termine": ["morgen habe ich eine Prüfung", "am Freitag gehe ich ins Kino", "nächste Woche fahre ich in den Urlaub",
                            "ich muss heute noch zum Arzt"],
        "Notiz": ["merk dir das bitte", "vergiss nicht, dass ich das gesagt habe", "denk dran, dass ich bald umziehe"]
    ]

    /// Small talk and questions: sentences that are not worth remembering.
    static let neutral = ["hallo", "wie geht es dir", "was machst du so", "haha", "okay", "ja klar", "warum",
                          "das ist lustig", "gute nacht", "ich weiß nicht", "echt jetzt", "na und", "cool", "danke dir"]

    /// Categories that keep only the newest entry.
    static let single: Set<String> = ["Name", "Alter", "Geburtstag", "Wohnort"]

    private struct Pattern: Codable {
        var category: String   // "" = not a memory
        var text: String
        var vector: [Float]
    }

    private var patterns: [Pattern] = []        // built-in examples (vectors computed once)
    private var learned: [Pattern] = []         // from your deletions and additions
    private var waiting: [() -> Void] = []
    private let builtinURL = Paths.support.appendingPathComponent("merkmuster.plist")
    private let learnedURL = Paths.documents.appendingPathComponent("k-AI-merkmuster.plist")
    private static let version = 1

    private init() {
        if let d = try? Data(contentsOf: builtinURL), let p = try? PropertyListDecoder().decode([Pattern].self, from: d),
           UserDefaults.standard.integer(forKey: "merkmuster-version") == SemanticFacts.version {
            patterns = p
        }
        if let d = try? Data(contentsOf: learnedURL), let p = try? PropertyListDecoder().decode([Pattern].self, from: d) {
            learned = p
        }
    }

    var isPrepared: Bool { return !patterns.isEmpty }

    /// Computes the vectors of the built-in examples (once). `completion` on the main thread.
    func prepare(completion: @escaping () -> Void) {
        guard patterns.isEmpty else { completion(); return }
        waiting.append(completion)
        guard waiting.count == 1 else { return }   // already preparing: called when done
        var items: [(String, String)] = []
        for (c, list) in SemanticFacts.examples { for t in list { items.append((c, t)) } }
        for t in SemanticFacts.neutral { items.append(("", t)) }
        MeaningService.shared.embed(items.map { $0.1 }) { [weak self] vectors in
            guard let self = self else { return }
            let done = self.waiting
            self.waiting = []
            var out: [Pattern] = []
            for (item, v) in zip(items, vectors) {
                if let v = v { out.append(Pattern(category: item.0, text: item.1, vector: v)) }
            }
            guard out.count == items.count else { done.forEach { $0() }; return }
            self.patterns = out
            let enc = PropertyListEncoder()
            enc.outputFormat = .binary
            if let d = try? enc.encode(out) { try? d.write(to: self.builtinURL, options: .atomic) }
            UserDefaults.standard.set(SemanticFacts.version, forKey: "merkmuster-version")
            done.forEach { $0() }
        }
    }

    /// Is this sentence worth remembering, and as what? Always returns the reasoning (nil only if not prepared).
    /// Decision by the nearest examples (k-nearest neighbours): the closest examples vote, closer ones count more.
    func detect(text: String, vector v: [Float]) -> Detection? {
        guard isPrepared else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var scored: [(Double, Pattern)] = (patterns + learned).map { (SemanticMemory.dot(v, $0.vector), $0) }
        scored.sort { $0.0 > $1.0 }
        guard let best = scored.first else { return nil }
        var votes: [String: Double] = [:]
        for (s, p) in scored.prefix(7) { votes[p.category, default: 0] += exp(40 * (s - best.0)) }
        let total = votes.values.reduce(0, +)
        let bestCategory = scored.first(where: { !$0.1.category.isEmpty })
        let neutralBest = scored.first(where: { $0.1.category.isEmpty })?.0 ?? 0
        guard let cat = bestCategory else { return nil }
        let share = (votes[cat.1.category] ?? 0) / max(total, 0.0001)
        let pct = SemanticMemory.percent(cat.0)
        let nPct = SemanticMemory.percent(neutralBest)
        var why = "\(cat.1.category) \(pct) % (wie „\(cat.1.text)“) gegen Smalltalk \(nPct) %"
        var remember = cat.0 >= 0.84 && share >= 0.5
        if trimmed.hasSuffix("?") { remember = false; why += " · Frage" }
        if TextTools.wordCount(trimmed) < 2 { remember = false; why += " · zu kurz" }
        return Detection(category: cat.1.category, percent: pct, example: cat.1.text, explanation: why, remember: remember)
    }

    /// A memory you deleted: sentences like it are not memories.
    func learnNotAMemory(text: String, vector: [Float]) {
        learned.append(Pattern(category: "", text: text, vector: vector))
        saveLearned()
    }

    /// A memory you added yourself: sentences like it are memories of this kind.
    func learnMemory(category: String, text: String, vector: [Float]) {
        learned.append(Pattern(category: category, text: text, vector: vector))
        saveLearned()
    }

    func removeLearned() {
        learned = []
        saveLearned()
    }

    var learnedCount: Int { return learned.count }

    private func saveLearned() {
        if learned.count > 500 { learned.removeFirst(learned.count - 500) }
        let enc = PropertyListEncoder()
        enc.outputFormat = .binary
        if let d = try? enc.encode(learned) { try? d.write(to: learnedURL, options: .atomic) }
    }
}
