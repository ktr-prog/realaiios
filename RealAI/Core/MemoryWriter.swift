import Foundation

/// Lets the writing model read your message: how you feel (also from emojis), what you mean,
/// and what is worth remembering – as short notes in its own words, sorted into categories.
final class MemoryWriter {
    static let shared = MemoryWriter()

    struct Note {
        var category: String
        var text: String
        var date: Date?
        var hasTime: Bool
    }

    struct Analysis {
        var mood: String?
        var intent: String?
        var notes: [Note]
        var raw: String
        var seconds: Double
        var error: String?
    }

    private static let weekday: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "EEEE, dd.MM.yyyy, HH:mm 'Uhr'"
        return f
    }()

    private static let isoDay: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// Never changes, so the model computes it only once.
    static let fixedPrompt = """
    Identify and extract information matching the following schema.
    Return data as a JSON object. Missing data should be omitted.
    The text is a chat message in German from the user to their AI friend. Write all values in German.

    Schema:
    - stimmung: the user's mood right now in 1-3 German words, read from the words and the emojis (e.g. "traurig", "gestresst", "gut gelaunt", "verliebt")
    - anliegen: what the user means or wants, one short German sentence starting with "User"
    - erinnerungen: list of things worth remembering long-term about the user. Each item:
      - kategorie: one of "Gefühle", "Erlebnisse", "Termine", "Grenzen", "Vorlieben", "Personen", "Über mich"
      - text: short German summary in third person starting with "User", e.g. "User hatte einen schlechten Tag", "User war mit seinen Eltern in den Pilzen", "User hat Angst vor der OP am 23.11.2026", "User möchte nicht beleidigt werden"
      - datum: YYYY-MM-DD if it is about a specific day (work out "heute", "morgen", "gestern" and weekdays from today's date)
      - uhrzeit: HH:MM if a time is mentioned

    Greetings, small talk, plain questions and things the AI said are not memories.
    """

    /// The part that changes: today's date and your corrections.
    func dynamicPrompt(now: Date) -> String {
        var s = "Today is \(MemoryWriter.weekday.string(from: now))."
        let known = UserFacts.shared.recent(6).map { "- " + $0.value }
        if !known.isEmpty { s += "\nAlready remembered (do not repeat):\n" + known.joined(separator: "\n") }
        let rejected = UserFacts.shared.rejected.map { "- " + $0 }
        if !rejected.isEmpty { s += "\nThe user deleted these notes, do not write notes like them:\n" + rejected.joined(separator: "\n") }
        let taught = UserFacts.shared.taught.map { "- " + $0 }
        if !taught.isEmpty { s += "\nGood notes the user wrote himself:\n" + taught.joined(separator: "\n") }
        return s
    }

    /// Runs the writing model on your message. `completion` on the main thread.
    func analyze(message: String, aiBefore: String?, now: Date, completion: @escaping (Analysis) -> Void) {
        var user = ""
        if let a = aiBefore, !a.isEmpty { user += "(Die KI hatte vorher gesagt: „\(a.prefix(160))“)\n\n" }
        user += message
        WriterService.shared.generate(fixedSystem: MemoryWriter.fixedPrompt, system: dynamicPrompt(now: now),
                                      user: user, maxTokens: 200) { text, error, seconds in
            var a = MemoryWriter.parse(text ?? "", now: now)
            a.seconds = seconds
            if let e = error { a.error = e }
            else if text == nil || a.raw.isEmpty { a.error = "leere Ausgabe" }
            completion(a)
        }
    }

    /// Closes brackets and strings of a JSON text that was cut off.
    static func repaired(_ text: String) -> String {
        var stack: [Character] = []
        var inString = false, escaped = false
        for c in text {
            if inString {
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
            } else if c == "\"" { inString = true }
            else if c == "{" { stack.append("}") } else if c == "[" { stack.append("]") }
            else if c == "}" || c == "]" { if !stack.isEmpty { stack.removeLast() } }
        }
        var out = text
        if inString { out += "\"" }
        while out.last == "," || out.last == " " || out.last == "\n" { out.removeLast() }
        out += String(stack.reversed())
        return out
    }

    static func parse(_ raw: String, now: Date) -> Analysis {
        var a = Analysis(mood: nil, intent: nil, notes: [], raw: raw.trimmingCharacters(in: .whitespacesAndNewlines), seconds: 0, error: nil)
        guard let open = raw.firstIndex(of: "{") else {
            if !a.raw.isEmpty { a.error = "Antwort war kein JSON" }
            return a
        }
        let body = String(raw[open...])
        var root: [String: Any]?
        var candidates = [body, repaired(body)]
        if let close = body.lastIndex(of: "}") { candidates.insert(String(body[...close]), at: 0) }
        for candidate in candidates {
            if let data = candidate.data(using: .utf8),
               let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] { root = obj; break }
        }
        guard let root = root else {
            a.error = "Antwort war kein gültiges JSON"
            return a
        }
        func str(_ any: Any?) -> String? {
            guard let s = any as? String else { return nil }
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        a.mood = str(root["stimmung"])
        a.intent = str(root["anliegen"])
        var items: [[String: Any]] = []
        if let list = root["erinnerungen"] as? [[String: Any]] { items = list }
        else if let one = root["erinnerungen"] as? [String: Any] { items = [one] }
        else if let texts = root["erinnerungen"] as? [String] { items = texts.map { ["text": $0] } }
        for item in items {
            guard var text = str(item["text"]), text.count >= 6 else { continue }
            if !text.lowercased().hasPrefix("user") { text = "User: " + text }
            var date: Date?
            var hasTime = false
            if let d = str(item["datum"]), let parsed = isoDay.date(from: String(d.prefix(10))) { date = parsed }
            if let t = str(item["uhrzeit"]) {
                let parts = t.split(separator: ":").compactMap { Int($0) }
                if parts.count >= 1, (0...23).contains(parts[0]) {
                    let base = date ?? Calendar.current.startOfDay(for: now)
                    date = Calendar.current.date(bySettingHour: parts[0], minute: parts.count > 1 ? min(59, parts[1]) : 0, second: 0, of: base)
                    hasTime = true
                }
            }
            a.notes.append(Note(category: UserFacts.category(str(item["kategorie"]) ?? ""), text: text, date: date, hasTime: hasTime))
        }
        return a
    }

    /// Stores the notes (merging similar ones by meaning). Returns lines for the thought, on the main thread.
    func store(_ a: Analysis, source: String, completion: @escaping ([String], [String]) -> Void) {
        guard !a.notes.isEmpty else {
            completion([], [])
            return
        }
        let finish = { (vectors: [[Float]?]) in
            var lines: [String] = []
            var saved: [String] = []
            for (i, n) in a.notes.enumerated() {
                let v = i < vectors.count ? vectors[i] : nil
                let icon = UserFacts.icons[n.category] ?? "•"
                var when = ""
                if let d = n.date { when = " (" + ChatDates.header(d) + ")" }
                switch UserFacts.shared.add(category: n.category, text: n.text, eventDate: n.date, hasTime: n.hasTime,
                                            vector: v, reason: "aus „\(source.prefix(80))“") {
                case .new:
                    lines.append("✅ \(icon) \(n.category): \(n.text)\(when)")
                    saved.append(n.text)
                case .merged:
                    lines.append("🔁 \(icon) \(n.category): \(n.text)\(when) – mit einer ähnlichen Erinnerung zusammengefasst")
                    saved.append(n.text)
                case .same:
                    lines.append("▫️ \(n.text) – wusste ich schon")
                }
            }
            completion(lines, saved)
        }
        if MeaningService.shared.isReady {
            MeaningService.shared.embed(a.notes.map { $0.text }, completion: finish)
        } else {
            finish([])
        }
    }
}
