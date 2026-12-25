import Foundation

struct Segment {
    let text: String
    /// true = a "full sentence" that is remembered and can be graded
    let isFull: Bool
}

enum TextTools {
    private static let abbreviations: Set<String> = [
        "z.b.", "d.h.", "u.a.", "bzw.", "usw.", "ca.", "etc.", "evtl.", "ggf.", "dr.", "nr.",
        "vgl.", "bspw.", "inkl.", "sog.", "o.ä.", "z.t.", "s.o.", "u.u.", "mr.", "mrs.", "prof.", "str."
    ]

    private static let closers: Set<Character> = ["\"", "'", ")", "]", "”", "“", "’", "»", "«"]

    private static let wordSeparators: CharacterSet = {
        var set = CharacterSet.letters.union(CharacterSet.decimalDigits)
        set.insert(charactersIn: "'’-")
        return set.inverted
    }()

    static let stopwords: Set<String> = [
        "ich", "du", "er", "sie", "es", "wir", "ihr", "mich", "dich", "sich", "mir", "dir", "ihm", "uns",
        "euch", "ihn", "ihnen", "ist", "sind", "bin", "bist", "war", "waren", "habe", "hast", "hat", "haben",
        "hatte", "wird", "werden", "wurde", "kann", "kannst", "konnen", "will", "muss", "soll", "der", "die",
        "das", "den", "dem", "des", "ein", "eine", "einen", "einem", "einer", "eines", "und", "oder", "aber",
        "doch", "denn", "weil", "dass", "wenn", "als", "wie", "wo", "was", "wer", "wann", "warum", "mit",
        "von", "zu", "zum", "zur", "bei", "nach", "aus", "auf", "in", "im", "an", "am", "um", "fur", "uber",
        "unter", "vor", "auch", "nur", "noch", "schon", "sehr", "mal", "nicht", "kein", "keine", "ja", "nein",
        "so", "da", "dann", "hier", "dort", "mein", "meine", "dein", "deine", "sein", "seine", "unser"
    ]

    // MARK: - Sentence splitting

    /// Splits a message into sentences at . ! ? … and line breaks. Every piece counts as a sentence.
    static func segments(from raw: String) -> [Segment] {
        let chars = Array(raw.trimmingCharacters(in: .whitespacesAndNewlines))
        var result: [Segment] = []
        var current = ""

        func flush() {
            let t = current.trimmingCharacters(in: .whitespacesAndNewlines)
            current = ""
            if !t.isEmpty { result.append(Segment(text: t, isFull: isFullSentence(t))) }
        }

        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "\n" || c == "\r" {
                flush()
                i += 1
                continue
            }
            current.append(c)
            if isTerminator(c) {
                var j = i + 1
                while j < chars.count, isTerminator(chars[j]) || closers.contains(chars[j]) {
                    current.append(chars[j])
                    j += 1
                }
                let atEnd = j >= chars.count
                let nextIsSpace = !atEnd && chars[j].isWhitespace
                if atEnd || nextIsSpace {
                    if c == "." && !atEnd && endsWithAbbreviation(current) {
                        // keep going: "z.B. das" is not the end of a sentence
                    } else {
                        flush()
                    }
                }
                i = j
                continue
            }
            i += 1
        }
        flush()
        return result
    }

    private static func isTerminator(_ c: Character) -> Bool {
        return c == "." || c == "!" || c == "?" || c == "…"
    }

    private static func endsWithAbbreviation(_ text: String) -> Bool {
        guard let token = text.split(separator: " ").last else { return false }
        let t = token.lowercased()
        if abbreviations.contains(t) { return true }
        // ordinal numbers like "3." and initials like "J."
        let body = t.dropLast()
        if t.hasSuffix("."), !body.isEmpty {
            if body.count <= 2, body.allSatisfy({ $0.isNumber }) { return true }
            if body.count == 1, body.allSatisfy({ $0.isLetter }) { return true }
        }
        return false
    }

    /// Everything the user sends counts as a sentence (no minimum length, no punctuation needed).
    static func isFullSentence(_ text: String) -> Bool {
        return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func wordCount(_ text: String) -> Int {
        return text.components(separatedBy: wordSeparators).filter { token in
            token.rangeOfCharacter(from: CharacterSet.letters) != nil
        }.count
    }

    // MARK: - Normalising & similarity

    static func folded(_ text: String) -> String {
        return text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "de_DE"))
    }

    /// Identity of a sentence: case-, accent- and punctuation-insensitive, but "?" is kept.
    static func key(_ text: String) -> String {
        let tokens = folded(text).components(separatedBy: wordSeparators).filter { !$0.isEmpty }
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?") ? "?" : ""
        return tokens.joined(separator: " ") + q
    }

    static func stem(_ word: String) -> String {
        var s = word
        for suffix in ["ern", "en", "er", "es", "em", "e", "n", "s"] {
            if s.count > 4 && s.hasSuffix(suffix) {
                s.removeLast(suffix.count)
                break
            }
        }
        return String(s.prefix(6))
    }

    /// Content-word stems used for relevance.
    static func stems(_ text: String) -> Set<String> {
        var out = Set<String>()
        for token in folded(text).components(separatedBy: wordSeparators) {
            if token.count < 2 || stopwords.contains(token) { continue }
            out.insert(stem(token))
        }
        return out
    }

    /// Dice coefficient of two stem sets (0...1).
    static func dice(_ a: Set<String>, _ b: Set<String>) -> Double {
        if a.isEmpty || b.isEmpty { return 0 }
        return 2.0 * Double(a.intersection(b).count) / Double(a.count + b.count)
    }

    static var defaultExcluded: [String] { return stopwords.sorted() }

    static func isEmoji(_ c: Character) -> Bool {
        for sc in c.unicodeScalars {
            let v = sc.value
            if (0x1F300...0x1FAFF).contains(v) || (0x2600...0x27BF).contains(v) ||
               (0x1F000...0x1F2FF).contains(v) || (0x2B00...0x2BFF).contains(v) { return true }
        }
        return false
    }

    /// Words (lower-case) and emojis of a text, for the calendar statistics.
    static func tokens(_ text: String) -> [String] {
        var out: [String] = []
        var word = ""
        func flush() {
            if word.count >= 2 { out.append(word.lowercased()) }
            word = ""
        }
        for c in text {
            if isEmoji(c) {
                flush()
                out.append(String(c))
            } else if c.isLetter || c.isNumber || c == "'" || c == "’" {
                word.append(c)
            } else {
                flush()
            }
        }
        flush()
        return out
    }

    // MARK: - TTS helpers

    /// Splits text into chunks of at most `maxLength` characters, at sentence borders where possible.
    static func ttsChunks(_ text: String, maxLength: Int = 220) -> [String] {
        var chunks: [String] = []
        var current = ""
        for seg in segments(from: text) {
            if current.isEmpty {
                current = seg.text
            } else if current.count + 1 + seg.text.count <= maxLength {
                current += " " + seg.text
            } else {
                chunks.append(current)
                current = seg.text
            }
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }
}
