import UIKit

/// The writing model reads each of your messages: how you feel (also from emojis), what you mean,
/// a reply in its own words, and what is worth remembering. It also describes once how each stored
/// sentence sounds. Everything it writes is checked: copies of your text and things that come from
/// the instructions instead of your message are thrown out.
final class MemoryWriter {
    static let shared = MemoryWriter()

    struct Note {
        var category: String
        var text: String
        var date: Date?
        var hasTime: Bool
        var monthOnly = false
        var dateRaw: String?
    }

    struct Analysis {
        var mood: String?
        var moodRaw: String?
        var intent: String?
        var replies: [String] = []
        var question: String?           // follow-up question about a memory that is missing something
        var notes: [Note] = []
        var raw: String
        var seconds: Double = 0
        var error: String?
        var rejected: [String] = []

        init(raw: String) { self.raw = raw }
    }

    private static let weekday: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "EEEE, dd.MM.yyyy, HH:mm 'Uhr'"
        return f
    }()

    static let months = ["januar", "februar", "marz", "april", "mai", "juni", "juli", "august", "september", "oktober", "november", "dezember"]

    /// Reads the date the model wrote: "2027-02-14", "14.02.2027", "14.02.", "2027-02" or just "Februar".
    /// Returns the date and whether only the month is known. A month that has passed means next year.
    static func parseDate(_ raw: String, now: Date) -> (Date, Bool)? {
        let cal = Calendar.current
        let t = TextTools.folded(raw).replacingOccurrences(of: "ae", with: "a").trimmingCharacters(in: .whitespaces)
        if let d = isoDay.date(from: String(t.prefix(10))) { return (d, false) }
        let today = cal.startOfDay(for: now)
        // relative words and weekdays are worked out here, not by the model
        for (word, days) in [("ubermorgen", 2), ("uebermorgen", 2), ("morgen", 1), ("heute", 0), ("vorgestern", -2), ("gestern", -1)] where t.contains(word) {
            if let d = cal.date(byAdding: .day, value: days, to: today) { return (d, false) }
        }
        let weekdays = ["sonntag", "montag", "dienstag", "mittwoch", "donnerstag", "freitag", "samstag"]
        for (i, w) in weekdays.enumerated() where t.contains(w) {
            let todayIndex = cal.component(.weekday, from: today) - 1
            var add = (i - todayIndex + 7) % 7
            if add == 0 { add = 7 }      // "Montag" said on a Monday means next week
            if let d = cal.date(byAdding: .day, value: add, to: today) { return (d, false) }
        }
        let nums = t.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap { Int($0) }
        let thisYear = cal.component(.year, from: now)
        let thisMonth = cal.component(.month, from: now)
        func make(_ y: Int, _ m: Int, _ d: Int) -> Date? {
            return cal.date(from: DateComponents(year: y, month: m, day: d))
        }
        if t.contains("."), nums.count >= 2, (1...31).contains(nums[0]), (1...12).contains(nums[1]) {
            var y = nums.count >= 3 ? nums[2] : thisYear
            if y < 100 { y += 2000 }
            if nums.count < 3, nums[1] < thisMonth { y += 1 }
            if let d = make(y, nums[1], nums[0]) { return (d, false) }
        }
        if t.contains("-"), nums.count == 2, nums[0] > 1900, (1...12).contains(nums[1]), let d = make(nums[0], nums[1], 1) {
            return (d, true)
        }
        for (i, name) in months.enumerated() where t.contains(name) {
            let m = i + 1
            var y = nums.first(where: { $0 > 1900 }) ?? thisYear
            if nums.first(where: { $0 > 1900 }) == nil && m < thisMonth { y += 1 }
            if let day = nums.first(where: { (1...31).contains($0) }), let d = make(y, m, day) { return (d, false) }
            if let d = make(y, m, 1) { return (d, true) }
        }
        return nil
    }

    private static let isoDay: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// Short on purpose: a 350M model gets lost in long rule lists. Never changes, so it is computed once.
    static let fixedPrompt = """
    Du hilfst einer Chat-KI. Lies die Nachricht des Users. Antworte nur mit JSON:
    {"stimmung": "", "anliegen": "", "antworten": ["", ""], "erinnerungen": [{"kategorie": "", "text": "", "datum": ""}], "rueckfrage": ""}
    stimmung: eins von fröhlich, traurig, wütend, gestresst, ängstlich, verliebt, müde, neutral. Achte auf Emojis.
    anliegen: ein kurzer Satz, was der User meint. Beginnt mit "User".
    antworten: zwei verschiedene kurze, freundliche Antworten, die die KI auf die Nachricht geben könnte, mit "du", je höchstens 15 Wörter.
    erinnerungen: nur Wichtiges über den User aus der Nachricht, sonst []. kategorie: Gefühle, Erlebnisse, Termine, Geburtstage, Vorhaben, Grenzen, Vorlieben, Personen oder Über mich.
    text: eine kurze, vollständige Notiz in eigenen Worten mit allen Details (was, wer, wann, wo). Beginnt mit "User" oder dem Namen der Person, um die es geht. Zeitangaben gehören mit in den text.
    datum: genau die Zeitangabe aus der Nachricht, z. B. "heute", "morgen", ein Wochentag, ein Datum oder ein Monat. Ohne Zeitangabe leer.
    rueckfrage: wenn bei einer Erinnerung etwas Wichtiges fehlt (z. B. wann oder mit wem), eine kurze Frage an den User mit "du". Sonst leer.
    Schreib nur, was in der Nachricht steht. Erfinde nichts.
    Beispiele:
    Nachricht: "puh bin total kaputt 😴"
    {"stimmung": "müde", "anliegen": "User ist erschöpft.", "antworten": ["Oh je, ruh dich gut aus!", "Was hat dich so geschafft?"], "erinnerungen": [], "rueckfrage": ""}
    Nachricht: "morgen hab ich zahnarzt 😬"
    {"stimmung": "ängstlich", "anliegen": "User ist nervös wegen des Zahnarzts.", "antworten": ["Du packst das, ich drück dir die Daumen!", "Hast du Angst vor dem Termin?"], "erinnerungen": [{"kategorie": "Termine", "text": "User hat morgen einen Zahnarzttermin", "datum": "morgen"}], "rueckfrage": "Um wie viel Uhr musst du hin?"}
    """

    /// Everything the other parts of Real AI hand to the writing model for one message.
    struct Context {
        var history: [String] = []                 // last messages ("User: …", "KI: …")
        var known: [String] = []                   // memories that fit
        var good: [(String, String)] = []          // rated situations: (your message, reply you liked)
        var bad: [(String, String)] = []           // … and one you did not like
        var boundaries: [String] = []
        var profile: String?
        var askBack = false                        // nothing like this known yet: ask back

        var allText: [String] {
            return history + known + good.flatMap { [$0.0, $0.1] } + bad.flatMap { [$0.0, $0.1] } + boundaries + [profile ?? ""]
        }
    }

    /// Changes each time: date, profile, memories, your ratings, limits.
    func dynamicPrompt(now: Date, ctx: Context) -> String {
        var s = "Heute ist \(MemoryWriter.weekday.string(from: now))."
        if !Settings.userName.isEmpty { s += " Der User heißt \(Settings.userName)." }
        s += " Die KI heißt \(Settings.personaName)."
        if let p = ctx.profile, !p.isEmpty { s += "\nÜber den User: " + p }
        if !ctx.known.isEmpty { s += "\nDas weißt du schon über den User:\n" + ctx.known.prefix(4).map { "- " + $0 }.joined(separator: "\n") }
        if !ctx.boundaries.isEmpty { s += "\nGrenzen des Users, halte dich daran:\n" + ctx.boundaries.prefix(4).map { "- " + $0 }.joined(separator: "\n") }
        if !ctx.good.isEmpty {
            s += "\nSo eine antwort hat dem User gefallen:\n" + ctx.good.map { "User: „\($0.0)“ → KI: „\($0.1)“" }.joined(separator: "\n")
        }
        if !ctx.bad.isEmpty {
            s += "\nSo eine antwort hat dem User nicht gefallen:\n" + ctx.bad.map { "User: „\($0.0)“ → KI: „\($0.1)“" }.joined(separator: "\n")
        }
        if ctx.askBack { s += "\nSo eine Nachricht kennst du noch nicht. Eine der antworten ist eine kurze, neugierige Rückfrage dazu." }
        let rejected = UserFacts.shared.rejected.suffix(3).map { "- " + $0 }
        if !rejected.isEmpty { s += "\nSolche Notizen will der User nicht:\n" + rejected.joined(separator: "\n") }
        return s
    }

    /// Runs the writing model on your message. Memories are only taken from your message itself;
    /// the history and the rest only help to understand and to answer. `completion` on the main thread.
    func analyze(message: String, ctx: Context = Context(), now: Date, completion: @escaping (Analysis) -> Void) {
        var user = ""
        if !ctx.history.isEmpty { user += "Verlauf:\n" + ctx.history.joined(separator: "\n") + "\n" }
        user += "Nachricht: \"\(message.replacingOccurrences(of: "\"", with: "'"))\""
        WriterService.shared.generate(fixedSystem: MemoryWriter.fixedPrompt, system: dynamicPrompt(now: now, ctx: ctx),
                                      user: user, maxTokens: 230) { text, error, seconds in
            var a = MemoryWriter.parse(text ?? "", now: now)
            a.seconds = seconds
            if let e = error { a.error = e }
            else if text == nil || a.raw.isEmpty { a.error = "leere Ausgabe" }
            MemoryWriter.check(&a, message: message, known: ctx.allText)
            completion(a)
        }
    }

    // MARK: Describing how a sentence sounds

    static let tonePrompt = """
    Wie klingt dieser Satz? Antworte nur mit einem Wort aus dieser Liste:
    tröstend, fröhlich, liebevoll, frech, beleidigend, fragend, traurig, neutral
    """

    private var tagging = false

    /// Describes up to `count` sentences that have no tone yet (one after another, in the background).
    func describeSentences(count: Int, then: (() -> Void)? = nil) {
        guard WriterService.shared.isReady, !tagging else { then?(); return }
        let todo = SentenceStore.shared.untoned(limit: count)
        guard !todo.isEmpty else { then?(); return }
        tagging = true
        func step(_ i: Int) {
            guard i < todo.count, WriterService.shared.isReady else {
                tagging = false
                NotificationCenter.default.post(name: WriterService.didChange, object: nil)
                then?()
                return
            }
            let s = todo[i]
            // one thread only: slower, but keeps the phone cool
            WriterService.shared.generate(fixedSystem: MemoryWriter.tonePrompt, system: "",
                                          user: "Satz: \"\(s.text.prefix(200))\"", maxTokens: 5, threads: 1) { text, _, _ in
                // unknown answers count as "neutral", so the sentence is not asked again and again
                let tone = SemanticMemory.match(text, in: SemanticMemory.tones) ?? "neutral"
                SentenceStore.shared.setTone(id: s.id, tone: tone)
                step(i + 1)
            }
        }
        step(0)
    }

    // MARK: Upkeep (runs by itself after each message, in the background)

    static let profilePrompt = """
    Fasse zusammen, was du über den User weißt, in höchstens drei kurzen Sätzen. Dritte Person, beginne mit "User". \
    Nur was in den Notizen steht, nichts erfinden. Antworte nur mit den Sätzen.
    """

    private var factsAtProfile: Int {
        get { return UserDefaults.standard.integer(forKey: "facts-at-profile") }
        set { UserDefaults.standard.set(newValue, forKey: "facts-at-profile") }
    }

    /// Merges memories that mean the same, describes a few sentences, renews the profile when there is news.
    func upkeep() {
        describeSentences(count: 3) { [weak self] in
            guard let self = self else { return }
            let n = UserFacts.shared.facts.count
            if n > 0 && (UserFacts.shared.profile == nil || abs(n - self.factsAtProfile) >= 3) {
                self.writeProfile { self.factsAtProfile = n }
            }
        }
    }

    private func writeProfile(_ done: @escaping () -> Void) {
        let notes = UserFacts.shared.facts.suffix(30).map { f -> String in
            "- \(f.category): \(f.value)" + (f.dateLabel.map { " (\($0))" } ?? "")
        }
        WriterService.shared.generate(fixedSystem: MemoryWriter.profilePrompt, system: "",
                                      user: "Notizen:\n" + notes.joined(separator: "\n"), maxTokens: 100) { out, _, _ in
            var p = (out ?? "").replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            p = p.trimmingCharacters(in: CharacterSet(charactersIn: "\"„“"))
            if p.lowercased().hasPrefix("user"), p.count > 10 { UserFacts.shared.profile = String(p.prefix(400)) }
            done()
        }
    }

    var toneProgress: (done: Int, total: Int) {
        let texts = SentenceStore.shared.sentences.filter { !$0.isImage }
        return (texts.filter { $0.tone != nil }.count, texts.count)
    }

    /// Very short messages without emojis ("ok", "haha") are not worth running the model.
    static func worthReading(_ text: String) -> Bool {
        let hasEmoji = text.unicodeScalars.contains { (0x1F300...0x1FAFF).contains($0.value) || (0x2600...0x27BF).contains($0.value) }
        let words = text.split { $0 == " " || $0 == "\n" }.count
        return hasEmoji || words > 2 || text.count > 15
    }

    // MARK: Checking what it wrote

    /// Reads the fields of JSON that does not parse (missing commas, cut off, …): goes through the
    /// quoted strings in order and assigns them to the known keys.
    static func loose(_ text: String) -> [String: Any]? {
        var tokens: [String] = []
        var current = ""
        var inString = false, escaped = false
        for c in text {
            if inString {
                if escaped { current.append(c); escaped = false }
                else if c == "\\" { escaped = true }
                else if c == "\"" { tokens.append(current); current = ""; inString = false }
                else { current.append(c) }
            } else if c == "\"" { inString = true }
        }
        if inString && !current.isEmpty { tokens.append(current) }
        let keys: Set<String> = ["stimmung", "anliegen", "antworten", "antwort", "erinnerungen", "kategorie", "text", "datum", "uhrzeit", "rueckfrage"]
        var root: [String: Any] = [:]
        var answers: [String] = []
        var notes: [[String: Any]] = []
        var i = 0
        var section = ""
        while i < tokens.count {
            let t = tokens[i]
            let next: String? = i + 1 < tokens.count && !keys.contains(tokens[i + 1]) ? tokens[i + 1] : nil
            switch t {
            case "stimmung", "anliegen", "rueckfrage":
                if let n = next { root[t] = n; i += 1 }
                section = t
            case "antworten", "antwort":
                section = "antworten"
            case "erinnerungen":
                section = "erinnerungen"
            case "kategorie":
                notes.append([:])
                if let n = next { notes[notes.count - 1]["kategorie"] = n; i += 1 }
            case "text", "datum", "uhrzeit":
                if notes.isEmpty { notes.append([:]) }
                if let n = next { notes[notes.count - 1][t] = n; i += 1 }
            default:
                if section == "antworten" { answers.append(t) }
            }
            i += 1
        }
        if !answers.isEmpty { root["antworten"] = answers }
        let complete = notes.filter { $0["text"] != nil }
        if !complete.isEmpty { root["erinnerungen"] = complete }
        return root.isEmpty ? nil : root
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

    private static let firstPerson: Set<String> = ["ich", "mir", "mich", "mein", "meine", "meinen", "meinem", "meiner", "meins", "wir", "uns", "unser"]
    /// "User schrieb …" is a quote, not a summary
    private static let reported: Set<String> = ["schrieb", "schreibt", "sagt", "sagte", "meint", "meinte", "fragt", "fragte", "erwahnt", "erwahnte", "nachricht"]
    private static let filler: Set<String> = ["user", "der", "die", "das", "den", "dem", "des", "ein", "eine", "einen", "einem", "einer",
                                              "und", "oder", "aber", "mit", "von", "vor", "nach", "bei", "auf", "für", "fuer", "über", "ueber",
                                              "uber", "fur", "hat", "hatte", "ist", "war", "wird", "sich", "seine", "seinen", "seinem", "seiner", "sein",
                                              "ihm", "ihn", "nicht", "sehr", "auch", "noch", "heute", "gerade", "dich", "dir", "du", "dein", "deine",
                                              "gut", "mal", "so", "es", "oh", "je", "ja", "nein", "wie", "was", "das", "dann", "schon"]

    private static func words(_ text: String) -> [String] {
        return TextTools.folded(text).components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty }
    }

    private static func stems(_ text: String) -> [String] {
        return words(text).filter { $0.count >= 3 && !filler.contains($0) }.map { String($0.prefix(4)) }
    }

    /// Word stems that appear in the instructions (the example, the lists) – if a text uses them
    /// without them being in your message, it came from the instructions.
    private static let promptStems: Set<String> = {
        let example = fixedPrompt.components(separatedBy: "Beispiele:").last ?? ""
        return Set(stems(example))
    }()

    /// true if `text` takes words from the instructions that are neither in your message nor in what it knows.
    /// Words of the examples that are too general to tell anything (a "Termin" is a Termin)
    private static let generic: Set<String> = ["term", "viel", "muss", "hast", "tota", "dich", "angs"]

    private static func leaked(_ text: String, allowed: Set<String>, strict: Bool = false) -> Bool {
        let st = stems(text)
        let foreign = st.filter { !allowed.contains($0) && promptStems.contains($0) }
        // memories: a single word from the examples (e.g. "Zahnarzt" when you wrote "Friseur") is enough
        if strict { return foreign.contains { !generic.contains($0) } }
        return foreign.count >= 2 || (st.count >= 3 && foreign.count * 2 >= st.count)
    }

    /// Removes everything that was copied from your message or made up; notes why in `rejected`.
    static func check(_ a: inout Analysis, message: String, known: [String]) {
        let msgStems = Set(stems(message))
        let allowed = msgStems.union(known.flatMap { stems($0) })
        if let i = a.intent, leaked(i, allowed: allowed) {
            a.rejected.append("▫️ Anliegen verworfen (aus der Anweisung, nicht aus deiner Nachricht): \(i)")
            a.intent = nil
        }
        var replies: [String] = []
        for r in a.replies.prefix(3) {
            let w = words(r)
            if leaked(r, allowed: allowed) {
                a.rejected.append("▫️ Antwortmöglichkeit verworfen (aus der Anweisung): \(r)")
            } else if w.contains("user") || TextTools.key(r) == TextTools.key(message) || w.count < 2 || r.count > 200 {
                a.rejected.append("▫️ Antwortmöglichkeit verworfen (unbrauchbar): \(r)")
            } else if !replies.contains(where: { TextTools.key($0) == TextTools.key(r) }) {
                replies.append(r)
            }
        }
        a.replies = replies
        var kept: [Note] = []
        let msgFolded = TextTools.folded(message).replacingOccurrences(of: "ae", with: "a")
        for var n in a.notes {
            // a date in words ("März", "morgen") must come from your message, not from the instructions
            if n.date != nil, let raw = n.dateRaw, raw.rangeOfCharacter(from: .decimalDigits) == nil {
                let w = words(raw.replacingOccurrences(of: "ä", with: "a")).filter { $0.count >= 4 }
                if !w.isEmpty && !w.contains(where: { msgFolded.contains(String($0.prefix(5))) }) {
                    a.rejected.append("▫️ Datum „\(raw)“ verworfen (steht nicht in deiner Nachricht)")
                    n.date = nil
                    n.monthOnly = false
                }
            }
            let w = words(n.text)
            if w.contains(where: { firstPerson.contains($0) || reported.contains($0) }) {
                a.rejected.append("▫️ verworfen (abgeschrieben): \(n.text)")
            } else if leaked(n.text, allowed: msgStems, strict: true) {
                a.rejected.append("▫️ verworfen (steht so nicht in deiner Nachricht): \(n.text)")
            } else {
                let st = stems(n.text)
                if st.count >= 3 && st.filter({ msgStems.contains($0) }).isEmpty {
                    a.rejected.append("▫️ verworfen (hat nichts mit deiner Nachricht zu tun): \(n.text)")
                } else {
                    kept.append(n)
                }
            }
        }
        a.notes = kept
        if let qn = a.question, a.notes.isEmpty || leaked(qn, allowed: allowed) || words(qn).contains("user") {
            a.question = nil
        }
    }

    static func parse(_ raw: String, now: Date) -> Analysis {
        var a = Analysis(raw: raw.trimmingCharacters(in: .whitespacesAndNewlines))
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
        if root == nil { root = loose(body) }       // broken JSON: read the fields one by one
        guard let root = root else {
            a.error = "Antwort war kein gültiges JSON"
            return a
        }
        func str(_ any: Any?) -> String? {
            guard let s = any as? String else { return nil }
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        a.moodRaw = str(root["stimmung"])
        a.mood = SemanticMemory.match(a.moodRaw, in: SemanticMemory.moods)
        a.intent = str(root["anliegen"])
        a.question = str(root["rueckfrage"]).flatMap { $0.contains("?") ? $0 : nil }
        if let list = root["antworten"] as? [Any] {
            a.replies = list.compactMap { str($0) }
        } else if let one = str(root["antwort"]) ?? str(root["antworten"]) {
            a.replies = [one]
        }
        var items: [[String: Any]] = []
        if let list = root["erinnerungen"] as? [[String: Any]] { items = list }
        else if let one = root["erinnerungen"] as? [String: Any] { items = [one] }
        else if let texts = root["erinnerungen"] as? [String] { items = texts.map { ["text": $0] } }
        for item in items {
            guard let text = str(item["text"]), text.count >= 6 else { continue }
            var date: Date?
            var hasTime = false
            var monthOnly = false
            if let d = str(item["datum"]), let parsed = MemoryWriter.parseDate(d, now: now) {
                date = parsed.0
                monthOnly = parsed.1
            }
            if let t = str(item["uhrzeit"]) {
                let parts = t.split(separator: ":").compactMap { Int($0) }
                if parts.count >= 1, (0...23).contains(parts[0]) {
                    let base = date ?? Calendar.current.startOfDay(for: now)
                    date = Calendar.current.date(bySettingHour: parts[0], minute: parts.count > 1 ? min(59, parts[1]) : 0, second: 0, of: base)
                    hasTime = true
                }
            }
            var note = Note(category: UserFacts.category(str(item["kategorie"]) ?? ""), text: text, date: date, hasTime: hasTime)
            note.monthOnly = monthOnly && !hasTime
            note.dateRaw = str(item["datum"])
            // "morgen" in a stored note would be wrong tomorrow: write the real date instead
            if let d = date, let raw = note.dateRaw, raw.rangeOfCharacter(from: .decimalDigits) == nil,
               note.text.range(of: raw, options: .caseInsensitive) != nil, !monthOnly {
                let f = DateFormatter()
                f.locale = Locale(identifier: "de_DE")
                f.dateFormat = "EEEE, dd.MM.yyyy"
                note.text = note.text.replacingOccurrences(of: raw, with: "am " + f.string(from: d), options: .caseInsensitive)
                    .replacingOccurrences(of: "am am ", with: "am ")
            }
            a.notes.append(note)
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
                if let d = n.date { when = " (" + UserFacts.label(d, monthOnly: n.monthOnly, hasTime: n.hasTime) + ")" }
                switch UserFacts.shared.add(category: n.category, text: n.text, eventDate: n.date, hasTime: n.hasTime,
                                            monthOnly: n.monthOnly, vector: v, reason: "aus „\(source.prefix(80))“") {
                case .new, .merged:
                    // the thought refers to the memory itself, so it always shows what is really stored
                    if let id = UserFacts.shared.lastID { lines.append("@fact:" + id) } else { lines.append("✅ \(icon) \(n.category): \(n.text)\(when)") }
                    saved.append(n.text)
                case .same:
                    if let id = UserFacts.shared.lastID { lines.append("@fact:" + id) } else { lines.append("▫️ \(n.text) – wusste ich schon") }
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
