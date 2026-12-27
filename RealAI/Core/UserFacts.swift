import Foundation

/// What Real AI remembers about you: short notes written by the writing model
/// ("User hat Angst vor der OP am 23.11.2026"), sorted into categories. Your own sentences are
/// not stored here – those live in the sentence memory.
final class UserFacts {
    static let shared = UserFacts()

    static let categories = ["Gefühle", "Erlebnisse", "Termine", "Geburtstage", "Vorhaben", "Grenzen", "Vorlieben", "Personen", "Über mich"]
    static let icons: [String: String] = ["Gefühle": "💛", "Erlebnisse": "📸", "Termine": "📅", "Geburtstage": "🎂", "Vorhaben": "🎯",
                                          "Grenzen": "🚫", "Vorlieben": "⭐️", "Personen": "👥", "Über mich": "🙂"]

    /// Birthdays come back every year.
    static func isYearly(_ f: Fact) -> Bool { return f.category == "Geburtstage" }

    /// true if the note's date falls on `day` (birthdays: same day and month in any year).
    static func falls(_ f: Fact, on day: Date) -> Bool {
        guard let d = f.eventDate, f.monthOnly != true else { return false }
        let cal = Calendar.current
        if isYearly(f) {
            return cal.component(.day, from: d) == cal.component(.day, from: day) && cal.component(.month, from: d) == cal.component(.month, from: day)
        }
        return cal.isDate(d, inSameDayAs: day)
    }

    struct Fact: Codable {
        /// stable id: the thought shows the memory itself (live), not a copy
        var id: String?
        var category: String
        var value: String
        /// when it was noted (last updated)
        var date: Date
        /// date the note is about, if any
        var eventDate: Date?
        var eventHasTime: Bool?
        /// meaning vector of the note (for merging and recalling)
        var vector: [Float]?
        /// what you wrote that led to it
        var reason: String?
        /// how often it was merged with a similar note
        var merged: Int?
        /// only the month is known ("im Februar")
        var monthOnly: Bool?

        /// "14.02.2027", "14.02.2027, 09:30" or "Februar 2027"
        var dateLabel: String? {
            guard let d = eventDate else { return nil }
            if category == "Geburtstage" {
                let f = DateFormatter()
                f.locale = Locale(identifier: "de_DE")
                f.dateFormat = "d. MMMM"
                return "jedes Jahr am " + f.string(from: d)
            }
            return UserFacts.label(d, monthOnly: monthOnly == true, hasTime: eventHasTime == true)
        }
    }

    static func label(_ d: Date, monthOnly: Bool, hasTime: Bool) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = monthOnly ? "LLLL yyyy" : (hasTime ? "EEEE, dd.MM.yyyy, HH:mm" : "EEEE, dd.MM.yyyy")
        return f.string(from: d)
    }

    private(set) var facts: [Fact] = []
    /// notes you deleted (the writing model is told not to note things like that) and notes you added
    private(set) var rejected: [String] = []
    private(set) var taught: [String] = []

    private let fileURL = Paths.documents.appendingPathComponent("erinnerungen-v2.json")
    private let correctionsURL = Paths.documents.appendingPathComponent("erinnerungen-korrekturen-v2.json")

    private struct Corrections: Codable {
        var rejected: [String]
        var taught: [String]
    }

    private init() {
        // notes of the first writing model (it copied sentences) are dropped
        for old in ["erinnerungen.json", "erinnerungen-korrekturen.json"] {
            try? FileManager.default.removeItem(at: Paths.documents.appendingPathComponent(old))
        }
        if let d = try? Data(contentsOf: fileURL), let f = try? JSONDecoder().decode([Fact].self, from: d) { facts = f }
        for i in facts.indices where facts[i].id == nil { facts[i].id = UUID().uuidString }
        if let d = try? Data(contentsOf: correctionsURL), let c = try? JSONDecoder().decode(Corrections.self, from: d) {
            rejected = c.rejected
            taught = c.taught
        }
    }

    /// Maps whatever the model wrote to one of the categories.
    static func category(_ raw: String) -> String {
        let k = TextTools.folded(raw)
        for c in categories where TextTools.folded(c) == k { return c }
        let hints: [(String, [String])] = [
            ("Gefühle", ["gefuhl", "gefuehl", "stimmung", "emotion", "angst", "sorge", "feel"]),
            ("Erlebnisse", ["erleb", "event", "aktivit", "ereignis", "tag"]),
            ("Geburtstage", ["geburt", "birthday", "bday"]),
            ("Vorhaben", ["vorhab", "plan", "ziel", "will", "vorsatz"]),
            ("Termine", ["termin", "datum", "date", "appointment"]),
            ("Grenzen", ["grenz", "wunsch", "regel", "boundar", "nicht"]),
            ("Vorlieben", ["vorlieb", "mag", "hobby", "like", "interess"]),
            ("Personen", ["person", "famil", "freund", "tier", "people"]),
        ]
        for (c, keys) in hints where keys.contains(where: { k.contains($0) }) { return c }
        return "Über mich"
    }

    enum AddResult { case new, merged, same }

    func fact(id: String) -> Fact? { return facts.first { $0.id == id } }

    /// id of the note added or found by the last `add`
    private(set) var lastID: String?

    /// Adds a note, or merges it into a very similar one of the same category.
    @discardableResult
    func add(category: String, text: String, eventDate: Date?, hasTime: Bool, monthOnly: Bool = false,
             vector: [Float]?, reason: String?) -> AddResult {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = TextTools.folded(value)
        if let i = facts.firstIndex(where: { TextTools.folded($0.value) == key }) {
            lastID = facts[i].id
            facts[i].date = Date()
            save()
            return .same
        }
        var f = Fact(category: category, value: value, date: Date())
        f.id = UUID().uuidString
        lastID = f.id
        f.eventDate = eventDate
        f.eventHasTime = eventDate == nil ? nil : hasTime
        f.monthOnly = eventDate != nil && monthOnly ? true : nil
        f.vector = vector
        f.reason = reason
        var result = AddResult.new
        if let v = vector,
           let i = facts.firstIndex(where: { $0.category == category && ($0.vector.map { SemanticMemory.dot($0, v) } ?? 0) > 0.975 }) {
            f.merged = (facts[i].merged ?? 0) + 1
            if f.eventDate == nil {
                f.eventDate = facts[i].eventDate
                f.eventHasTime = facts[i].eventHasTime
                f.monthOnly = facts[i].monthOnly
            }
            facts.remove(at: i)
            result = .merged
        }
        facts.append(f)
        if facts.count > 500 { facts.removeFirst(facts.count - 500) }
        save()
        return result
    }

    /// Deletes a note; the writing model learns not to write such notes.
    func remove(at index: Int) {
        guard facts.indices.contains(index) else { return }
        let f = facts.remove(at: index)
        if f.reason != "von dir hinzugefügt" {
            rejected.removeAll { $0 == f.value }
            rejected.append(f.value)
            if rejected.count > 6 { rejected.removeFirst(rejected.count - 6) }
        }
        save()
    }

    func edit(at index: Int, text: String, category: String) {
        guard facts.indices.contains(index) else { return }
        facts[index].value = text
        facts[index].category = category
        facts[index].vector = nil
        learnTaught(category: category, text: text)
        save()
    }

    func setVector(_ v: [Float], at index: Int) {
        guard facts.indices.contains(index) else { return }
        facts[index].vector = v
        save()
    }

    func learnTaught(category: String, text: String) {
        let line = "\(category): \(text)"
        taught.removeAll { $0 == line }
        taught.append(line)
        if taught.count > 4 { taught.removeFirst(taught.count - 4) }
    }

    /// Notes that fit the current situation by meaning, plus dates due today or tomorrow.
    func recall(situation: [Float], now: Date, limit: Int = 3) -> [Fact] {
        var scored: [(Double, Fact)] = []
        for f in facts {
            guard let v = f.vector else { continue }
            let s = SemanticMemory.dot(v, situation)
            if s > 0.84 { scored.append((s, f)) }
        }
        var out = scored.sorted { $0.0 > $1.0 }.prefix(limit).map { $0.1 }
        let cal = Calendar.current
        let tomorrow = cal.date(byAdding: .day, value: 1, to: now) ?? now
        for f in facts where f.eventDate != nil && f.monthOnly != true && !out.contains(where: { $0.value == f.value }) {
            if UserFacts.falls(f, on: now) || UserFacts.falls(f, on: tomorrow) { out.append(f) }
        }
        return Array(out.prefix(limit + 2))
    }

    /// Shows a note with your name instead of "User" (stored notes keep "User").
    static func display(_ text: String) -> String {
        let name = Settings.userName
        guard !name.isEmpty else { return text }
        var t = text
        if t.lowercased().hasPrefix("user") { t = name + t.dropFirst(4) }
        return t.replacingOccurrences(of: " User ", with: " \(name) ").replacingOccurrences(of: "User:", with: "\(name):")
    }

    /// A short profile ("User ist …"), written by the night shift from all notes.
    /// (the written profile was removed – it was never right; the old value is deleted)
    static func dropProfile() {
        UserDefaults.standard.removeObject(forKey: "user-profile")
        UserDefaults.standard.removeObject(forKey: "facts-at-profile")
    }

    /// Merges notes of the same category that mean the same (night shift). Returns how many were merged.
    @discardableResult
    func mergeSimilar(threshold: Double = 0.9) -> Int {
        var merged = 0
        var i = facts.count - 1
        while i > 0 {
            if let vi = facts[i].vector {
                var j = i - 1
                while j >= 0 {
                    if facts[j].category == facts[i].category, let vj = facts[j].vector, SemanticMemory.dot(vi, vj) > threshold {
                        // keep the newer one (i), take over what the older one knew
                        facts[i].merged = (facts[i].merged ?? 0) + (facts[j].merged ?? 0) + 1
                        if facts[i].eventDate == nil {
                            facts[i].eventDate = facts[j].eventDate
                            facts[i].eventHasTime = facts[j].eventHasTime
                            facts[i].monthOnly = facts[j].monthOnly
                        }
                        facts.remove(at: j)
                        i -= 1
                        merged += 1
                    }
                    j -= 1
                }
            }
            i -= 1
        }
        if merged > 0 { save() }
        return merged
    }

    /// Recent notes the writing model sees, so it does not write the same thing again.
    func recent(_ n: Int) -> [Fact] {
        return Array(facts.suffix(n))
    }

    func removeAll() {
        facts = []
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(facts) { try? data.write(to: fileURL, options: .atomic) }
        if let data = try? JSONEncoder().encode(Corrections(rejected: rejected, taught: taught)) {
            try? data.write(to: correctionsURL, options: .atomic)
        }
    }
}
