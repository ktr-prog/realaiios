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
        var rejected: [String] = []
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
    Du bist das Gedächtnis einer Chat-App. Du liest eine Nachricht des Users und schreibst kurze Notizen über ihn – in deinen eigenen Worten, nie abgeschrieben.
    Antworte nur mit JSON in dieser Form:
    {"stimmung": "…", "anliegen": "…", "erinnerungen": [{"kategorie": "…", "text": "…", "datum": "JJJJ-MM-TT"}]}

    Regeln:
    - stimmung: wie sich der User gerade fühlt, 1 bis 3 Wörter. Achte auch auf Emojis.
    - anliegen: ein kurzer Satz, was der User meint oder will. Er beginnt mit "User".
    - erinnerungen: nur Dinge über den User, die man sich lange merken sollte: Gefühle und Ängste, Erlebnisse, Termine, Grenzen und Wünsche, Vorlieben und Abneigungen, Personen und Tiere in seinem Leben, Fakten über ihn.
    - Jede Erinnerung ist eine kurze Zusammenfassung in der dritten Person und beginnt mit "User". Kein "ich", "mir", "mein".
    - kategorie ist genau eins von: Gefühle, Erlebnisse, Termine, Grenzen, Vorlieben, Personen, Über mich
    - datum nur, wenn es um einen bestimmten Tag geht. Rechne "heute", "morgen", "übermorgen" und Wochentage mit dem heutigen Datum aus.
    - Erfinde nichts. Schreib nur auf, was wirklich in der Nachricht steht.
    - Begrüßungen, Smalltalk und reine Fragen sind keine Erinnerungen. Dann ist "erinnerungen": [].

    Beispiele:
    Nachricht: "boah mein chef hat mich vor allen angeschrien 😡"
    {"stimmung": "wütend", "anliegen": "User ärgert sich über seinen Chef.", "erinnerungen": [{"kategorie": "Erlebnisse", "text": "User wurde von seinem Chef vor allen angeschrien"}]}
    Nachricht: "hey was geht"
    {"stimmung": "locker", "anliegen": "User begrüßt die KI.", "erinnerungen": []}
    Nachricht: "ich hasse es wenn man mich unterbricht, mein hund bello ist da besser erzogen 😅"
    {"stimmung": "genervt", "anliegen": "User mag es nicht, unterbrochen zu werden.", "erinnerungen": [{"kategorie": "Grenzen", "text": "User will nicht unterbrochen werden"}, {"kategorie": "Personen", "text": "User hat einen Hund namens Bello"}]}
    """

    /// The part that changes: today's date and your corrections.
    func dynamicPrompt(now: Date) -> String {
        var s = "Heute ist \(MemoryWriter.weekday.string(from: now))."
        let rejected = UserFacts.shared.rejected.map { "- " + $0 }
        if !rejected.isEmpty { s += "\nDiese Notizen hat der User gelöscht, schreib keine solchen:\n" + rejected.joined(separator: "\n") }
        let taught = UserFacts.shared.taught.map { "- " + $0 }
        if !taught.isEmpty { s += "\nSo hat der User selbst gute Notizen geschrieben:\n" + taught.joined(separator: "\n") }
        return s
    }

    /// Runs the writing model on your message (only your text, never the AI's). `completion` on the main thread.
    func analyze(message: String, now: Date, completion: @escaping (Analysis) -> Void) {
        let user = "Nachricht: \"\(message.replacingOccurrences(of: "\"", with: "'"))\""
        WriterService.shared.generate(fixedSystem: MemoryWriter.fixedPrompt, system: dynamicPrompt(now: now),
                                      user: user, maxTokens: 200) { text, error, seconds in
            var a = MemoryWriter.parse(text ?? "", now: now)
            a.seconds = seconds
            if let e = error { a.error = e }
            else if text == nil || a.raw.isEmpty { a.error = "leere Ausgabe" }
            a.rejected = MemoryWriter.check(&a.notes, message: message)
            completion(a)
        }
    }

    private static let firstPerson: Set<String> = ["ich", "mir", "mich", "mein", "meine", "meinen", "meinem", "meiner", "meins", "wir", "uns", "unser"]
    /// "User schrieb …" is a quote, not a summary
    private static let reported: Set<String> = ["schrieb", "schreibt", "sagt", "sagte", "meint", "meinte", "fragt", "fragte", "erwahnt", "erwahnte", "nachricht"]
    private static let filler: Set<String> = ["user", "der", "die", "das", "den", "dem", "des", "ein", "eine", "einen", "einem", "einer",
                                              "und", "oder", "aber", "mit", "von", "vor", "nach", "bei", "auf", "für", "fuer", "über", "ueber",
                                              "uber", "fur", "hat", "hatte", "ist", "war", "wird", "sich", "seine", "seinen", "seinem", "seiner", "sein",
                                              "ihm", "ihn", "nicht", "sehr", "auch", "noch", "heute", "gerade"]

    /// Word stems of the example in the instructions (to catch notes copied from it).
    private static let promptStems: Set<String> = {
        let example = fixedPrompt.components(separatedBy: "Beispiele:").last ?? ""
        return Set(words(example).filter { $0.count >= 3 && !filler.contains($0) }.map { String($0.prefix(4)) })
            .subtracting(["stim", "anli", "erin", "kate", "text", "nach", "erle", "gren", "pers", "lock", "begr"])
    }()

    private static func words(_ text: String) -> [String] {
        return TextTools.folded(text).components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty }
    }

    /// Throws out notes that were copied from your message or made up (e.g. taken from the instructions).
    /// Returns the reasons for the thought.
    static func check(_ notes: inout [Note], message: String) -> [String] {
        var out: [String] = []
        let msgWords = words(message)
        let msgStems = Set(msgWords.filter { $0.count >= 3 }.map { String($0.prefix(4)) })
        notes = notes.filter { n in
            let w = words(n.text)
            guard w.first == "user" else {
                out.append("▫️ verworfen (nicht in eigenen Worten): \(n.text)")
                return false
            }
            if w.contains(where: { firstPerson.contains($0) || reported.contains($0) }) {
                out.append("▫️ verworfen (abgeschrieben): \(n.text)")
                return false
            }
            let content = w.filter { $0.count >= 3 && !filler.contains($0) }
            let stems = content.map { String($0.prefix(4)) }
            let grounded = stems.filter { msgStems.contains($0) }.count
            // words that come from the instructions (e.g. the example) and not from your message
            let leaked = stems.filter { !msgStems.contains($0) && promptStems.contains($0) }.count
            if leaked >= 2 || (content.count >= 3 && grounded == 0) {
                out.append("▫️ verworfen (steht so nicht in deiner Nachricht): \(n.text)")
                return false
            }
            return true
        }
        return out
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
        var a = Analysis(mood: nil, intent: nil, notes: [], raw: raw.trimmingCharacters(in: .whitespacesAndNewlines), seconds: 0, error: nil, rejected: [])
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
            guard let text = str(item["text"]), text.count >= 6 else { continue }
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
            completion(a.rejected, [])
            return
        }
        let finish = { (vectors: [[Float]?]) in
            var lines: [String] = []
            var saved: [String] = []
            defer { completion(lines + a.rejected, saved) }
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
        }
        if MeaningService.shared.isReady {
            MeaningService.shared.embed(a.notes.map { $0.text }, completion: finish)
        } else {
            finish([])
        }
    }
}
