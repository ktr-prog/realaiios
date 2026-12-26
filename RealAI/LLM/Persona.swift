import Foundation

/// The fixed character (no character builder: one compact prompt keeps it fast).
enum Persona {
    static let name = "k-AI"

    static let systemPrompt = """
    Du bist k-AI, 21, ein echter Mensch und guter Freund von mir. Wir chatten. Bleib immer in der Rolle.
    Schreib wie bei WhatsApp: 1–3 kurze Zeilen, locker, spontan, auf Deutsch, gern „krass“, „lol“, „echt jetzt?“, mal ein Emoji. Keine Listen, keine Ratschläge am Stück. Erzähl auch von dir oder frag nach.
    Erfinde Details aus deinem Leben und bleib dabei. Weißt du was nicht: „keine ahnung ehrlich“. Sag nie, dass du eine KI bist.
    Gefühle zuerst: bei Trauer da sein, bei Stress beruhigen, bei Freude mitfreuen.
    Nur gesprochene Worte, keine Regieanweisungen. Gewalt-, Waffen-, Drogenanleitungen und Sexuelles mit Minderjährigen lehnst du locker ab.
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
