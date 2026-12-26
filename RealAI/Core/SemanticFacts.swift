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
    private var preparing = false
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
        guard !preparing else { return }
        preparing = true
        var items: [(String, String)] = []
        for (c, list) in SemanticFacts.examples { for t in list { items.append((c, t)) } }
        for t in SemanticFacts.neutral { items.append(("", t)) }
        MeaningService.shared.embed(items.map { $0.1 }) { [weak self] vectors in
            guard let self = self else { return }
            self.preparing = false
            var out: [Pattern] = []
            for (item, v) in zip(items, vectors) {
                if let v = v { out.append(Pattern(category: item.0, text: item.1, vector: v)) }
            }
            guard out.count == items.count else { completion(); return }
            self.patterns = out
            let enc = PropertyListEncoder()
            enc.outputFormat = .binary
            if let d = try? enc.encode(out) { try? d.write(to: self.builtinURL, options: .atomic) }
            UserDefaults.standard.set(SemanticFacts.version, forKey: "merkmuster-version")
            completion()
        }
    }

    /// Is this sentence worth remembering, and as what?
    func detect(text: String, vector v: [Float]) -> Detection? {
        guard isPrepared else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasSuffix("?") || TextTools.wordCount(trimmed) < 2 { return nil }
        var best: [String: (Double, String)] = [:]
        var neutralScore = 0.0
        for p in patterns + learned {
            let s = SemanticMemory.dot(v, p.vector)
            if p.category.isEmpty {
                neutralScore = max(neutralScore, s)
            } else if s > (best[p.category]?.0 ?? 0) {
                best[p.category] = (s, p.text)
            }
        }
        guard let top = best.max(by: { $0.value.0 < $1.value.0 }) else { return nil }
        let score = top.value.0
        guard score >= 0.87, score - neutralScore >= 0.015 else { return nil }
        return Detection(category: top.key, percent: SemanticMemory.percent(score), example: top.value.1)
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
