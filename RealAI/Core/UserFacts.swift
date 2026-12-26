import Foundation

/// Facts about you, found by German text rules (no model needed, works on any device).
final class UserFacts {
    static let shared = UserFacts()

    struct Fact: Codable {
        var category: String
        var value: String
        /// when you told it
        var date: Date
        /// date the fact is about ("morgen", "am 3.1.", "um 18 Uhr"), if any
        var eventDate: Date?
        var eventHasTime: Bool?
        /// meaning vector (found by the meaning model)
        var vector: [Float]?
        /// why it was remembered, e.g. "wie „ich mag Pizza“, 92 %"
        var reason: String?
    }

    private(set) var facts: [Fact] = []
    private let fileURL = Paths.documents.appendingPathComponent("ueber_dich.json")

    /// Categories that can hold several entries; all others are replaced by the newest value.
    static let multi: Set<String> = ["Mag", "Mag nicht", "Allergie", "Verträgt nicht", "Familie & Tiere", "Notiz"]

    private struct Rule {
        let regex: NSRegularExpression
        let make: (NSTextCheckingResult, NSString) -> (String, String)?
    }

    private static let stop = "[^.!?,;\\n]"

    private static func rule(_ pattern: String, _ make: @escaping (NSTextCheckingResult, NSString) -> (String, String)?) -> Rule {
        return Rule(regex: try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive]), make: make)
    }

    private static func group(_ m: NSTextCheckingResult, _ s: NSString, _ i: Int) -> String {
        let r = m.range(at: i)
        return r.location == NSNotFound ? "" : s.substring(with: r)
    }

    private static func fixed(_ category: String, _ i: Int = 1) -> (NSTextCheckingResult, NSString) -> (String, String)? {
        return { m, s in (category, group(m, s, i)) }
    }

    private static let relations = "hund|katze|kater|hamster|pferd|hase|kaninchen|meerschweinchen|vogel|wellensittich|fisch|bruder|schwester|freund|freundin|mann|frau|mutter|vater|mama|papa|sohn|tochter|oma|opa|onkel|tante|cousin|cousine|chef|chefin|bester freund|beste freundin"

    private static let rules: [Rule] = {
        let v = stop
        return [
            rule("\\b(?:ich hei(?:ß|ss)e|mein name ist|nenn mich|man nennt mich)\\s+([\\p{L}][\\p{L}'-]*(?:\\s+[\\p{L}][\\p{L}'-]*)?)",
                 { m, s in ("Name", group(m, s, 1).split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")) }),
            rule("\\bich bin\\s+(\\d{1,2})(?:\\s*jahre?(?:\\s+alt)?)?(?=\\s*(?:$|[.!?,]|und\\b))",
                 { m, s in ("Alter", group(m, s, 1) + " Jahre") }),
            rule("\\b(?:mein geburtstag ist|ich hab(?:e)? (?:am\\s+)?geburtstag)\\s*(?:am\\s+)?(\(v){3,40})", fixed("Geburtstag")),
            rule("\\bich (?:wohne|lebe)\\s+(?:in|im|bei)\\s+(\(v){2,60})", fixed("Wohnort")),
            rule("\\bich (?:komme|bin) (?:ursprünglich )?(?:aus|von)\\s+(\(v){2,60})", fixed("Herkunft")),
            rule("\\bich arbeite\\s+((?:als|bei|im|in der|in einem|in einer|in)\\s+\(v){2,60})", fixed("Arbeit")),
            rule("\\bich bin von beruf\\s+(\(v){2,40})", fixed("Beruf")),
            rule("\\bich bin\\s+(?:ein |eine )?(schüler(?:in)?|student(?:in)?|azubi|rentner(?:in)?|arbeitslos|selbst(?:st)?ändig)\\b", fixed("Beruf")),
            rule("\\bich (?:studiere|mache eine ausbildung (?:als|zum|zur))\\s+(\(v){2,60})", fixed("Ausbildung")),
            rule("\\bich (?:gehe|bin) (?:in die|auf die|aufs|auf das|zur)\\s+((?:\\d{1,2}\\.\\s*klasse|[\\p{L}-]*(?:schule|gymnasium|uni|universität|hochschule|klasse))\(v){0,30})", fixed("Schule")),
            rule("\\bich (?:hasse|verabscheue)\\s+(\(v){2,60})", fixed("Mag nicht")),
            rule("\\bich mag (?:kein(?:e|en|er)?|nicht)\\s+(\(v){2,60})", fixed("Mag nicht")),
            rule("\\bich kann\\s+(\(v){2,40}?)\\s+nicht (?:ausstehen|leiden)", fixed("Mag nicht")),
            rule("\\bich (?:mag|liebe|feiere|vergöttere|stehe auf|steh auf)\\s+(?!dich\\b|euch\\b|es\\b|das\\b|nicht\\b|kein)(\(v){2,60})", fixed("Mag")),
            rule("\\bich (\\p{L}+e) (?:sehr |total |voll |echt )?gern(?:e)?\\s+(\(v){2,60})",
                 { m, s in ("Mag", group(m, s, 1).lowercased() + " gern " + group(m, s, 2)) }),
            rule("\\bmein(?:e|en)?\\s+lieblings[- ]?(\\p{L}+)\\s+(?:ist|sind|war|heißt|heisst)\\s+(\(v){2,60})",
                 { m, s in ("Lieblings-" + group(m, s, 1).lowercased(), group(m, s, 2)) }),
            rule("\\bmein(?:e|en|er)?\\s+(\(relations))\\s+(?:heißt|heisst)\\s+([\\p{L}][\\p{L}'-]*)",
                 { m, s in ("Familie & Tiere", group(m, s, 1).capitalized + " heißt " + group(m, s, 2).capitalized) }),
            rule("\\bich habe\\s+((?:einen|eine|ein|zwei|drei|vier|fünf|\\d+|keine)\\s+(?:hund|hunde|katze|katzen|kater|hamster|pferd|pferde|hasen|kaninchen|vogel|vögel|fische|bruder|brüder|schwester|schwestern|geschwister|kind|kinder|freund|freundin|mann|frau)\(v){0,40})",
                 { m, s in ("Familie & Tiere", "hat " + group(m, s, 1)) }),
            rule("\\bich bin allergisch (?:gegen|auf)\\s+(\(v){2,50})", fixed("Allergie")),
            rule("\\bich habe (?:eine\\s+)?([\\p{L}]+)-?allergie", fixed("Allergie")),
            rule("\\bich vertrage (?:kein(?:e|en)?|nicht)\\s+(\(v){2,40})", fixed("Verträgt nicht")),
            rule("\\bich (?:bin|esse)\\s+(vegan|veganer(?:in)?|vegetarisch|vegetarier(?:in)?|kein fleisch|halal|koscher)\\b", fixed("Ernährung")),
            rule("\\b(?:merk dir|merke dir|vergiss nicht|denk dran|notiz)\\s*[:,]?\\s*(?:dass\\s+)?([^\\n]{4,140})", fixed("Notiz"))
        ]
    }()

    private init() {
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([Fact].self, from: data) {
            facts = decoded
        }
    }

    // MARK: Learning

    /// Applies all rules to a message you wrote. Returns the facts that were new.
    @discardableResult
    func learn(from text: String) -> [Fact] {
        let ns = text as NSString
        var found: [Fact] = []
        for r in UserFacts.rules {
            for m in r.regex.matches(in: text, options: [], range: NSRange(location: 0, length: ns.length)) {
                guard let pair = r.make(m, ns) else { continue }
                let (category, rawValue) = pair
                let value = UserFacts.tidy(rawValue)
                guard value.count >= 2, !UserFacts.isSensitive(value) else { continue }
                if let f = add(category: category, value: value) { found.append(f) }
            }
        }
        return found
    }

    private static func tidy(_ s: String) -> String {
        var t = s
        for cut in [" aber ", " weil ", " und ich ", " oder ", " also "] {
            if let r = t.range(of: cut, options: .caseInsensitive) { t = String(t[..<r.lowerBound]) }
        }
        return t.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".!?,;:\"'")))
    }

    private static func isSensitive(_ s: String) -> Bool {
        if s.filter({ $0.isNumber }).count >= 6 { return true }
        return s.range(of: "(?i)passwort|kennwort|\\bpin\\b|iban|kontonummer|kreditkarte", options: .regularExpression) != nil
    }

    /// Adds or replaces a fact. Returns it if something changed.
    @discardableResult
    func add(category: String, value: String) -> Fact? {
        let key = TextTools.folded(value)
        var f = Fact(category: category, value: value, date: Date())
        if let parsed = TimeParser.parse(value, reference: Date()) {
            f.eventDate = parsed.0
            f.eventHasTime = parsed.1
        }
        if UserFacts.multi.contains(category) {
            if facts.contains(where: { $0.category == category && TextTools.folded($0.value) == key }) { return nil }
            facts.append(f)
            let same = facts.enumerated().filter { $0.element.category == category }
            if same.count > 10, let first = same.first { facts.remove(at: first.offset) }
        } else {
            if let i = facts.firstIndex(where: { $0.category == category }) {
                if TextTools.folded(facts[i].value) == key { return nil }
                facts[i] = f
            } else {
                facts.append(f)
            }
        }
        save()
        return f
    }

    func remove(at index: Int) {
        guard facts.indices.contains(index) else { return }
        facts.remove(at: index)
        save()
    }

    /// Stores a sentence the meaning model recognised as a memory. Returns the fact if it is new.
    @discardableResult
    func addSemantic(text: String, category: String, vector: [Float], reason: String) -> Fact? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // same kind and (almost) the same meaning → update instead of a duplicate
        if let i = facts.firstIndex(where: { $0.category == category && ($0.vector.map { SemanticMemory.dot($0, vector) } ?? 0) > 0.95 }) {
            if TextTools.folded(facts[i].value) == TextTools.folded(value) { return nil }
            facts.remove(at: i)
        } else if SemanticFacts.single.contains(category), let i = facts.firstIndex(where: { $0.category == category }) {
            facts.remove(at: i)
        }
        var f = Fact(category: category, value: value, date: Date())
        f.vector = vector
        f.reason = reason
        if let parsed = TimeParser.parse(value, reference: Date()) {
            f.eventDate = parsed.0
            f.eventHasTime = parsed.1
        }
        facts.append(f)
        if facts.count > 400 { facts.removeFirst(facts.count - 400) }
        save()
        return f
    }

    /// Memories that fit the current situation by meaning, plus those due around now.
    func recall(situation: [Float], now: Date, limit: Int = 3) -> [Fact] {
        var scored: [(Double, Fact)] = []
        for f in facts {
            guard let v = f.vector else { continue }
            let s = SemanticMemory.dot(v, situation)
            if s > 0.86 { scored.append((s, f)) }
        }
        var out = scored.sorted { $0.0 > $1.0 }.prefix(limit).map { $0.1 }
        let cal = Calendar.current
        for f in facts where f.eventDate != nil && !out.contains(where: { $0.value == f.value }) {
            let days = cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: f.eventDate!)).day ?? 99
            if days >= 0 && days <= 1 { out.append(f) }
        }
        return Array(out.prefix(limit + 2))
    }

    func removeAll() {
        facts = []
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(facts) { try? data.write(to: fileURL, options: .atomic) }
    }

    var preferredName: String? {
        return facts.first(where: { $0.category == "Name" })?.value
    }

    private static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "EEE d.M.yy"
        return f
    }()

    private static let timeFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "HH:mm"
        return f
    }()

    private static func when(_ f: Fact) -> String? {
        guard let d = f.eventDate else { return nil }
        return dayFormat.string(from: d) + (f.eventHasTime == true ? " " + timeFormat.string(from: d) : "")
    }

    /// Block for the system prompt (stable: no "today/tomorrow" here, so the cache stays valid).
    func promptBlock() -> String {
        guard !facts.isEmpty else { return "" }
        var lines: [String] = []
        for f in facts {
            var line = "- \(f.category): \(f.value)"
            if let w = UserFacts.when(f) { line += " (Termin: \(w))" }
            if UserFacts.multi.contains(f.category) { line += " [erzählt am \(UserFacts.dayFormat.string(from: f.date))]" }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }

    /// What is due around now (yesterday … in 7 days), for the newest message.
    func dueBlock(now: Date) -> String {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        var lines: [(Date, String)] = []
        for f in facts {
            guard let d = f.eventDate else { continue }
            let days = cal.dateComponents([.day], from: today, to: cal.startOfDay(for: d)).day ?? 99
            guard days >= -1 && days <= 7 else { continue }
            if f.eventHasTime == true, days == 0, d < now.addingTimeInterval(-3 * 3600) { continue }
            let label: String
            switch days {
            case -1: label = "gestern"
            case 0: label = "heute"
            case 1: label = "morgen"
            default: label = "in \(days) Tagen (\(UserFacts.dayFormat.string(from: d)))"
            }
            let time = f.eventHasTime == true ? " um " + UserFacts.timeFormat.string(from: d) : ""
            lines.append((d, "- \(label)\(time): \(f.value)"))
        }
        guard !lines.isEmpty else { return "" }
        return "[Gerade wichtig – sprich es an, wenn es passt]\n" + lines.sorted { $0.0 < $1.0 }.map { $0.1 }.joined(separator: "\n")
    }
}

/// Finds a date/time in German text: heute, morgen, übermorgen, gestern, am Freitag, nächste Woche,
/// am Wochenende, am 3.1.(2027), um 18 Uhr, 18:30.
enum TimeParser {
    private static let weekdays = ["sonntag": 1, "montag": 2, "dienstag": 3, "mittwoch": 4, "donnerstag": 5, "freitag": 6, "samstag": 7]

    private static func match(_ pattern: String, _ text: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, options: [], range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) }
    }

    static func parse(_ text: String, reference: Date) -> (Date, Bool)? {
        let cal = Calendar.current
        let today = cal.startOfDay(for: reference)
        var day: Date?

        if match("\\bübermorgen\\b", text) != nil {
            day = cal.date(byAdding: .day, value: 2, to: today)
        } else if match("(?<!guten )\\bmorgen\\b(?! früh)|\\bmorgen früh\\b", text) != nil {
            day = cal.date(byAdding: .day, value: 1, to: today)
        } else if match("\\bvorgestern\\b", text) != nil {
            day = cal.date(byAdding: .day, value: -2, to: today)
        } else if match("\\bgestern\\b", text) != nil {
            day = cal.date(byAdding: .day, value: -1, to: today)
        } else if match("\\bheute\\b", text) != nil {
            day = today
        } else if match("\\bnächste woche\\b", text) != nil {
            day = cal.date(byAdding: .day, value: 7, to: today)
        } else if match("\\b(?:am |dieses |übers )?wochenende\\b", text) != nil {
            let wd = cal.component(.weekday, from: today)
            day = cal.date(byAdding: .day, value: (7 - wd + 7) % 7, to: today)
        } else if let m = match("\\b(sonntag|montag|dienstag|mittwoch|donnerstag|freitag|samstag)\\b", text),
                  let target = weekdays[m[1].lowercased()] {
            let wd = cal.component(.weekday, from: today)
            var diff = (target - wd + 7) % 7
            if diff == 0 { diff = 7 }
            day = cal.date(byAdding: .day, value: diff, to: today)
        }
        if let m = match("\\b(\\d{1,2})\\.(\\d{1,2})\\.(\\d{2,4})?", text),
           let d = Int(m[1]), let mo = Int(m[2]), (1...31).contains(d), (1...12).contains(mo) {
            var comps = DateComponents()
            comps.day = d
            comps.month = mo
            var year = cal.component(.year, from: today)
            if let y = Int(m[3]) { year = y < 100 ? 2000 + y : y }
            comps.year = year
            if var date = cal.date(from: comps) {
                if m[3].isEmpty, date < cal.date(byAdding: .day, value: -30, to: today)! {
                    date = cal.date(byAdding: .year, value: 1, to: date)!
                }
                day = date
            }
        }

        var hour: Int?
        var minute = 0
        if let m = match("\\bum (\\d{1,2})(?:[:.](\\d{2}))?\\s*(?:uhr)?\\b", text) ?? match("\\b(\\d{1,2}):(\\d{2})\\b", text),
           let h = Int(m[1]), (0...23).contains(h) {
            hour = h
            minute = Int(m[2]) ?? 0
        }
        guard day != nil || hour != nil else { return nil }
        var base = day ?? today
        if let h = hour {
            base = cal.date(bySettingHour: h, minute: min(59, minute), second: 0, of: base) ?? base
            if day == nil && base < reference { base = cal.date(byAdding: .day, value: 1, to: base) ?? base }
        }
        return (base, hour != nil)
    }
}
