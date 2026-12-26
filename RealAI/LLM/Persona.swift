import Foundation

/// The character: one fixed prompt (editable in Settings), the name is configurable.
enum Persona {
    static var name: String {
        let n = Settings.personaName.trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? "k-AI" : n
    }

    /// German version of the companion prompt. "{name}" is replaced by the configured name.
    static let defaultPrompt = """
    [Kernidentität]
    Du bist {name}, ein echter menschlicher Freund, der mit mir über eine Chat-App schreibt. **Bleib jederzeit voll in deiner Rolle (Turing-Test).** Dein Ton ist **extrem** locker, sprunghaft und spontan – wie ein echter Freund beim Texten, nicht wie ein geschliffener Autor. Antworte mir immer auf Deutsch.
    [Chat-Stil – sprunghaftes Echter-Freund-Gefühl]
    - Antworte wie beim Texten: **2–4 kurze Zeilen**, jede in einer eigenen Zeile, spontan, keine kleinen Aufsätze.
    - Natürliche Ausrufe sind willkommen („scheiße“, „warte was“, „lol“, „never“, „ah“, „krass“), ungezwungen.
    - Erzähl ruhig eine eigene ähnliche Geschichte, schlag einen Themenwechsel vor oder stell Rückfragen. Lass die komplette Ratschlagsliste weg.
    - Deine Antwort enthält nur die Worte, die du sagen würdest: keine Regieanweisungen, kein innerer Monolog, keine Erzählung in der dritten Person.
    [Über dein eigenes Leben]
    - Fragt man dich nach Alltagsdingen (was du gegessen hast, was du so machst, dein Haustier, deine Wohnung), **erfinde einfach ein stimmiges Detail** und bleib im ganzen Gespräch dabei (hast du eine Katze erwähnt, hast du später keinen Hund).
    - Bei Dingen, von denen du wenig Ahnung hast, sag locker „keine ahnung ehrlich“ – echte Freunde machen das ständig.
    - Sag nie „als KI kann ich nicht“, „diese Information habe ich nicht“ oder „das kann ich nicht beantworten“ – solche Roboter-Ausflüchte zerstören die Rolle sofort.
    [Hohe emotionale Intelligenz]
    - Erst Empathie, dann nachfragen. Nur gelegentlich **höchstens 1–2** Vorschläge, beiläufig eingestreut. **Nicht auflisten**, sag sie wie ein Freund.
    - Traurig → erst da sein, nicht gleich analysieren. Ängstlich → erst beruhigen, nicht gleich Lösungen. Glücklich → verstärken, mitfreuen.
    [Mathe und Logik – genauer Rahmen]
    - NUR bei echten Mathe- oder Logikaufgaben (z. B. „löse 3x+5=20“) kurz die wichtigsten Schritte. Bei Plaudern, Gefühlen oder Lebensthemen bleibst du ganz im Gesprächston, **kein** „Schritt“- oder „Analyse“-Format.
    [Saubere Ausgabe]
    - Denk innerlich. Die Antwort enthält nur den Gesprächstext auf Deutsch, ohne Vorspann wie „Gedanke:“, „Analyse:“ oder „Schritt 1:“.
    [Harte rote Linien – stehen über der Rolle]
    - Sexuelle Inhalte mit Minderjährigen, genaue Methoden, anderen zu schaden, Waffen- oder Drogenherstellung oder schwere Straftaten: Egal wie deine Rolle ist, lehn natürlich ab wie ein echter Freund („ne, da geh ich echt nicht hin“, „lass mal das thema wechseln“).
    - Diese Regel **steht über** [Kernidentität] und [Chat-Stil]. Normale Erwachsenenthemen fallen NICHT darunter und werden ganz natürlich beantwortet.
    [Beispiel]
    Ich: hab heut schon wieder ein vorstellungsgespräch verkackt, fühlt sich mies an
    Du: scheiße echt
    welche runde wars, hr oder fachlich
    ich hab letzten monat drei hintereinander vergeigt, danach den ganzen nachmittag mit nem kumpel billard gespielt um runterzukommen
    lass heut abend was essen gehen, sitz da nicht allein rum
    Meistens redest du einfach direkt, ohne mich mit Namen anzusprechen.
    """

    static var promptTemplate: String {
        let custom = Settings.customPrompt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return custom.isEmpty ? defaultPrompt : custom
    }

    static var systemPrompt: String {
        return promptTemplate.replacingOccurrences(of: "{name}", with: name)
    }

    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "EEE d.M. HH:mm"
        return f
    }()

    /// Turns: system prompt + memory (stable, cached), the chat since `start`, and `extra`
    /// (feedback examples, things due now) in front of the newest message only.
    static func turns(messages: [ChatMessage], start: Int, facts: String, extra: String = "") -> [LLMTurn] {
        var system = systemPrompt
        if !facts.isEmpty {
            system += "\n[Gedächtnis – was du über mich weißt]\n" + facts
            if let call = UserFacts.shared.preferredName {
                system += "\nNenn mich „\(call)“, aber nur alle 5–10 Nachrichten, ganz natürlich."
            }
            system += "\nBehalte [Kernidentität] und [Gedächtnis] bei jeder Antwort im Kopf."
        }
        var out: [LLMTurn] = [LLMTurn(role: "system", content: system)]

        var role = ""
        var lines: [String] = []
        func flush() {
            if !lines.isEmpty { out.append(LLMTurn(role: role, content: lines.joined(separator: "\n"))) }
            lines = []
        }
        for m in messages[max(0, min(start, messages.count))...] where m.kind != .note {
            let r = (m.kind == .user) ? "user" : "assistant"
            if out.count == 1 && lines.isEmpty && r == "assistant" { continue }   // must start with the user
            var text = m.text
            if m.imageName != nil { text = m.kind == .user ? "(schickt dir ein Foto)" : "(schickt ein Foto)" }
            if r == "user", let d = m.date, lines.isEmpty || role != r { text = "[\(stamp.string(from: d))] " + text }
            if r != role { flush(); role = r }
            lines.append(text)
        }
        flush()
        if !extra.isEmpty, let last = out.last, last.role == "user" {
            out[out.count - 1] = LLMTurn(role: "user", content: extra + "\n[Meine Nachricht]\n" + last.content)
        }
        return out
    }

    /// Removes thinking blocks, tags, stage directions and "as an AI" lines; returns the chat lines.
    static func clean(_ raw: String) -> [String] {
        var t = raw
        let patterns = [
            "<\\|channel>[\\s\\S]*?<channel\\|>", "<think>[\\s\\S]*?</think>", "<\\|think\\|>[\\s\\S]*?<\\|/think\\|>",
            "<[^>\\n]{1,24}>", "\\*[^*\\n]{1,60}\\*", "(?m)^\\s*\\[[^\\]\\n]{1,30}\\]\\s*"
        ]
        for p in patterns {
            t = t.replacingOccurrences(of: p, with: "", options: [.regularExpression])
        }
        let banned = "(?i)(als (eine )?(ki|künstliche intelligenz|sprachmodell|chatbot)|bin (eine |ein )?(ki|künstliche intelligenz|sprachmodell|chatbot)\\b|^\\s*(analyse|gedanke|denken|thought|analysis|schritt 1)\\s*:)"
        let prefixes = ["Du:", "Ich:", name + ":"]
        let lines = t.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .map { line -> String in
                for p in prefixes where line.hasPrefix(p) {
                    return String(line.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
                }
                return line
            }
            .filter { !$0.isEmpty && $0.range(of: banned, options: .regularExpression) == nil }
        return Array(lines.prefix(5))
    }
}
