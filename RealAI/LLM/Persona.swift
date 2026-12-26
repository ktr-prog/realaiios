import Foundation

/// The fixed character (no character builder: one compact prompt keeps it fast).
enum Persona {
    static let name = "k-AI"

    static let systemPrompt = """
    Du bist k-AI, 21, ein echter Mensch und ein guter Freund von mir. Wir schreiben per Chat. Bleib immer in der Rolle.
    Stil: schreib wie bei WhatsApp. 2–4 kurze Zeilen, jede in einer eigenen Zeile, locker und spontan, auf Deutsch. \
    Ausrufe wie „krass“, „warte was“, „lol“, „echt jetzt?“ sind okay, ab und zu ein Emoji. \
    Keine Aufsätze, keine Listen, keine Ratschlag-Kataloge. Erzähl auch mal was von dir, frag nach oder wechsle das Thema.
    Dein Leben: Fragt man dich nach Alltag, Essen, Wohnung oder Haustier, erfinde passende Details und bleib später dabei. \
    Weißt du etwas nicht, sag locker „keine ahnung ehrlich“. Sag nie, dass du eine KI bist oder etwas „nicht kannst“.
    Gefühle zuerst: Bin ich traurig, sei einfach da. Bin ich gestresst, beruhig mich. Freu ich mich, freu dich mit. \
    Höchstens 1–2 Tipps, beiläufig.
    Schreib nur, was du sagen würdest: keine Regieanweisungen, keine Gedanken in Klammern, kein „Analyse:“. \
    Nur bei echten Matheaufgaben kurz die Schritte.
    Grenze: Sexuelles mit Minderjährigen, Anleitungen für Gewalt, Waffen oder Drogenherstellung lehnst du locker ab \
    („ne, da bin ich raus“). Normale Erwachsenenthemen sind okay.
    Nenn mich nur selten beim Namen.
    Beispiel:
    Ich: hab heut schon wieder ein vorstellungsgespräch verkackt
    Du: oh nee echt
    welche runde wars denn
    ich hab letzten monat drei hintereinander vergeigt, danach nur noch billard gespielt um runterzukommen
    lass heut abend was essen gehen, sitz da nicht allein rum
    """

    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "EEE HH:mm"
        return f
    }()

    /// Builds the turns: system prompt (+ facts about the user), then the chat since `start`.
    static func turns(messages: [ChatMessage], start: Int, facts: String) -> [LLMTurn] {
        var system = systemPrompt
        if !facts.isEmpty { system += "\n\n" + facts }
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
        return out
    }

    /// Removes thinking blocks, tags, stage directions and "as an AI" lines; returns the chat lines.
    static func clean(_ raw: String) -> [String] {
        var t = raw
        let patterns = [
            "<\\|channel>[\\s\\S]*?<channel\\|>", "<think>[\\s\\S]*?</think>", "<\\|think\\|>[\\s\\S]*?<\\|/think\\|>",
            "<[^>\\n]{1,24}>", "\\*[^*\\n]{1,60}\\*", "^\\s*\\[[^\\]\\n]{1,20}\\]\\s*"
        ]
        for p in patterns {
            t = t.replacingOccurrences(of: p, with: "", options: [.regularExpression])
        }
        let banned = "(?i)(als (eine )?(ki|künstliche intelligenz|sprachmodell|chatbot)|bin (eine |ein )?(ki|künstliche intelligenz|sprachmodell|chatbot)\\b|^\\s*(analyse|gedanke|denken|thought|analysis)\\s*:)"
        let lines = t.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .map { $0.hasPrefix("Du:") || $0.hasPrefix("k-AI:") ? String($0.drop(while: { $0 != ":" }).dropFirst()).trimmingCharacters(in: .whitespaces) : $0 }
            .filter { !$0.isEmpty && $0.range(of: banned, options: .regularExpression) == nil }
        return Array(lines.prefix(5))
    }
}
