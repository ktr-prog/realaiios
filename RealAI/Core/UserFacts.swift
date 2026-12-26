import Foundation

/// Facts about you, found by German text rules (no model needed, works on any device).
final class UserFacts {
    static let shared = UserFacts()

    struct Fact: Codable {
        var category: String
        var value: String
        var date: Date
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
        let f = Fact(category: category, value: value, date: Date())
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

    func removeAll() {
        facts = []
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(facts) { try? data.write(to: fileURL, options: .atomic) }
    }

    /// Block for the language model's system prompt.
    func promptBlock() -> String {
        guard !facts.isEmpty else { return "" }
        var order: [String] = []
        var grouped: [String: [String]] = [:]
        for f in facts {
            if grouped[f.category] == nil { order.append(f.category) }
            grouped[f.category, default: []].append(f.value)
        }
        let lines = order.map { "- \($0): \(grouped[$0]!.joined(separator: "; "))" }
        return "Was du über mich weißt (nutze es natürlich, wenn es passt):\n" + lines.joined(separator: "\n")
    }
}
