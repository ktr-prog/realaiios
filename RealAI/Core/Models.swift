import Foundation
import UIKit

// MARK: - Reactions (iMessage-style tapbacks)

enum Reaction: String, CaseIterable {
    case heart = "❤️"
    case thumbsUp = "👍"
    case thumbsDown = "👎"
    case haha = "😂"
    case exclaim = "‼️"
    case question = "❓"
}

// MARK: - Time context

/// Turns a date into learnable keys: part of day, season, calendar day, weekday/weekend and holiday.
enum TimeContext {
    static func keys(_ d: Date) -> [String] {
        let cal = Calendar.current
        let hour = cal.component(.hour, from: d)
        let month = cal.component(.month, from: d)
        let day = cal.component(.day, from: d)
        let weekday = cal.component(.weekday, from: d)
        let part = hour < 5 ? 0 : hour < 11 ? 1 : hour < 17 ? 2 : 3   // Nacht, Morgen, Mittag, Abend
        let season = (month % 12) / 3                                  // Winter, Frühling, Sommer, Herbst
        let weekend = (weekday == 1 || weekday == 7) ? 1 : 0
        var keys = ["h\(part)", "s\(season)", String(format: "d%02d-%02d", month, day), "w\(weekend)"]
        if let h = holiday(d) { keys.append("f" + h) }
        return keys
    }

    /// German holidays and special days (the same key every year, e.g. all three Christmas days).
    static func holiday(_ d: Date) -> String? {
        let cal = Calendar.current
        let m = cal.component(.month, from: d), day = cal.component(.day, from: d), y = cal.component(.year, from: d)
        switch (m, day) {
        case (1, 1): return "Neujahr"
        case (2, 14): return "Valentinstag"
        case (5, 1): return "Tag der Arbeit"
        case (10, 3): return "Tag der Deutschen Einheit"
        case (10, 31): return "Halloween"
        case (12, 24), (12, 25), (12, 26): return "Weihnachten"
        case (12, 31): return "Silvester"
        default: break
        }
        // Easter (Gauss/Meeus) and the days that depend on it
        let a = y % 19, b = y / 100, c = y % 100, dd = b / 4, e = b % 4, f = (b + 8) / 25, g = (b - f + 1) / 3
        let h = (19 * a + b - dd - g + 15) % 30, i = c / 4, k = c % 4, l = (32 + 2 * e + 2 * i - h - k) % 7
        let mm = (a + 11 * h + 22 * l) / 451
        let month = (h + l - 7 * mm + 114) / 31, dayOfMonth = (h + l - 7 * mm + 114) % 31 + 1
        guard let easter = cal.date(from: DateComponents(year: y, month: month, day: dayOfMonth)) else { return nil }
        let offset = cal.dateComponents([.day], from: easter, to: cal.startOfDay(for: d)).day ?? 999
        switch offset {
        case -2: return "Karfreitag"
        case 0, 1: return "Ostern"
        case 39: return "Christi Himmelfahrt"
        case 49, 50: return "Pfingsten"
        default: return nil
        }
    }

    static func label(_ key: String) -> String {
        switch key {
        case "h0": return "nachts"
        case "h1": return "morgens"
        case "h2": return "mittags"
        case "h3": return "abends"
        case "s0": return "im Winter"
        case "s1": return "im Frühling"
        case "s2": return "im Sommer"
        case "s3": return "im Herbst"
        case "w0": return "unter der Woche"
        case "w1": return "am Wochenende"
        default:
            if key.hasPrefix("f") { return "an " + String(key.dropFirst()) }
            if key.hasPrefix("d"), key.count == 6 {
                let p = key.dropFirst().split(separator: "-")
                if p.count == 2, let mo = Int(p[0]), let da = Int(p[1]) { return "am \(da).\(mo)." }
            }
            return key
        }
    }

    /// "Samstag 26.12. 17:41 · abends · im Winter · am Wochenende · an Weihnachten"
    static func describe(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "EEEE d.M. HH:mm"
        let parts = keys(d).filter { !$0.hasPrefix("d") }.map { label($0) }
        return ([f.string(from: d)] + parts).joined(separator: " · ")
    }

    private static func groupSize(_ prefix: String) -> Double {
        switch prefix {
        case "h", "s": return 4
        case "w": return 2
        default: return 3   // calendar days and holidays: learned for one, held back on the others
        }
    }

    /// How well a sentence's learned time profile fits `now` (0 = neutral, > 0 fits, < 0 does not).
    static func fit(_ profile: [String: Double]?, now: Date) -> Double {
        return explain(profile, now: now).0
    }

    /// Fit plus the strongest reason ("passt abends", "passt nicht an Weihnachten").
    static func explain(_ profile: [String: Double]?, now: Date) -> (Double, String?) {
        guard let p = profile, !p.isEmpty else { return (0, nil) }
        var total = 0.0
        var strongest: (Double, String)?
        for k in keys(now) {
            let prefix = String(k.prefix(1))
            let sum = p.filter { $0.key.hasPrefix(prefix) }.values.reduce(0, +)
            let part = (p[k] ?? 0) - sum / groupSize(prefix)
            total += part
            if abs(part) >= 0.15, abs(part) > abs(strongest?.0 ?? 0) { strongest = (part, k) }
        }
        guard let s = strongest else { return (total, nil) }
        return (total, (s.0 > 0 ? "passt " : "passt nicht ") + label(s.1))
    }
}

// MARK: - Sentence

struct Sentence: Codable {
    var id: String
    var text: String
    var key: String
    /// File name in the "Bilder" folder when this memory item is a picture
    var image: String?
    var up: Int = 0
    var down: Int = 0
    var uses: Int = 0
    var seen: Int = 1
    var created: Date = Date()
    var lastUsed: Date?
    /// Learned time profile (see TimeContext)
    var time: [String: Double]?
    /// written by the writing model, not by you (shown in italics)
    var byAI: Bool?
    /// how it sounds, described once by the writing model (tröstend, frech, …)
    var tone: String?
    /// written by the AI and not yet rated positively: not part of the memory, removed later
    var pending: Bool?

    var isQuestion: Bool { return text.hasSuffix("?") }
    var isImage: Bool { return image != nil }
}

struct Brain: Codable {
    var version: Int = 3
    var sentences: [Sentence] = []
    /// pairs[A][B] = how well B fits as a reply to A (learned from your answers and votes)
    var pairs: [String: [String: Double]] = [:]
    /// assoc[wordA][wordB] = learned association between word stems
    var assoc: [String: [String: Double]]?
    /// reactions[word][reaction] = how well a reaction fits messages with this word
    var reactions: [String: [String: Double]]?
}

enum Tuning {
    static let pairMin = -3.0
    static let pairMax = 6.0
}

// MARK: - Sentence store

final class SentenceStore {
    static let shared = SentenceStore()

    private(set) var sentences: [Sentence] = []
    private(set) var pairs: [String: [String: Double]] = [:]
    private(set) var assoc: [String: [String: Double]] = [:]
    private(set) var reactions: [String: [String: Double]] = [:]

    private var indexByID: [String: Int] = [:]
    private var idByKey: [String: String] = [:]
    private var stemCache: [String: Set<String>] = [:]
    private var saveWork: DispatchWorkItem?
    private let ioQueue = DispatchQueue(label: "realai.store.io")
    private let fileURL = Paths.documents.appendingPathComponent("brain.json")

    static let imageStem = "#bild"

    private init() {
        load()
    }

    // MARK: Lookup

    func sentence(_ id: String) -> Sentence? {
        guard let i = indexByID[id] else { return nil }
        return sentences[i]
    }

    func stems(for id: String) -> Set<String> {
        if let cached = stemCache[id] { return cached }
        guard let s = sentence(id) else { return [] }
        var value = TextTools.stems(s.text)
        if s.isImage { value.insert(SentenceStore.imageStem) }
        stemCache[id] = value
        return value
    }

    // MARK: Adding

    @discardableResult
    func add(_ text: String) -> (sentence: Sentence, isNew: Bool) {
        let key = TextTools.key(text)
        if let id = idByKey[key], let i = indexByID[id] {
            sentences[i].seen += 1
            sentences[i].byAI = nil      // you wrote it yourself now
            sentences[i].pending = nil
            scheduleSave()
            return (sentences[i], false)
        }
        let s = Sentence(id: UUID().uuidString, text: text, key: key)
        insert(s)
        return (s, true)
    }

    /// A sentence the writing model formulated itself.
    func addAI(_ text: String) -> Sentence {
        let key = TextTools.key(text)
        if let id = idByKey[key], let i = indexByID[id] { return sentences[i] }
        var s = Sentence(id: UUID().uuidString, text: text, key: key)
        s.byAI = true
        s.pending = true
        insert(s)
        return s
    }

    /// You rated an AI-written sentence positively: it becomes part of the memory.
    func confirm(_ id: String) {
        guard let i = indexByID[id], sentences[i].pending == true else { return }
        sentences[i].pending = nil
        scheduleSave()
    }

    /// Removes AI-written sentences you did not rate positively, except those still in `keep`.
    @discardableResult
    func removeUnconfirmed(keep: Set<String>) -> Int {
        let ids = sentences.filter { $0.pending == true && !keep.contains($0.id) }.map { $0.id }
        for id in ids { remove(id) }
        return ids.count
    }

    func setTone(id: String, tone: String) {
        guard let i = indexByID[id] else { return }
        sentences[i].tone = tone
        scheduleSave()
    }

    /// Text sentences without a tone yet (newest first).
    func untoned(limit: Int) -> [Sentence] {
        var out: [Sentence] = []
        for s in sentences.reversed() where !s.isImage && s.tone == nil && s.pending != true {
            out.append(s)
            if out.count >= limit { break }
        }
        return out
    }

    func addImage(_ fileName: String) -> Sentence {
        var s = Sentence(id: UUID().uuidString, text: "", key: "img:" + fileName)
        s.image = fileName
        insert(s)
        return s
    }

    private func insert(_ s: Sentence) {
        sentences.append(s)
        indexByID[s.id] = sentences.count - 1
        idByKey[s.key] = s.id
        scheduleSave()
    }

    // MARK: Learning

    func changeVotes(id: String, upDelta: Int, downDelta: Int) {
        guard let i = indexByID[id] else { return }
        sentences[i].up = max(0, sentences[i].up + upDelta)
        sentences[i].down = max(0, sentences[i].down + downDelta)
        scheduleSave()
    }

    func markUsed(_ id: String) {
        guard let i = indexByID[id] else { return }
        sentences[i].uses += 1
        sentences[i].lastUsed = Date()
        scheduleSave()
    }

    /// Learns that the sentence fits (delta > 0) or does not fit (delta < 0) the time `date`.
    func learnTime(id: String, date: Date, delta: Double) {
        guard let i = indexByID[id], delta != 0 else { return }
        var p = sentences[i].time ?? [:]
        for k in TimeContext.keys(date) {
            p[k] = min(6, max(-6, (p[k] ?? 0) + delta))
        }
        sentences[i].time = p
        scheduleSave()
    }

    /// Adjusts how well `to` fits as a reply to `from`.
    func link(from: String, to: String, delta: Double) {
        guard from != to, indexByID[from] != nil, indexByID[to] != nil else { return }
        var row = pairs[from] ?? [:]
        let value = min(Tuning.pairMax, max(Tuning.pairMin, (row[to] ?? 0) + delta))
        if abs(value) < 0.05 { row.removeValue(forKey: to) } else { row[to] = value }
        pairs[from] = row.isEmpty ? nil : row
        learnAssoc(from: stems(for: from), to: stems(for: to), delta: delta)
        scheduleSave()
    }

    /// Word-level learning: words of A predict words of B.
    private func learnAssoc(from a: Set<String>, to b: Set<String>, delta: Double) {
        guard !a.isEmpty, !b.isEmpty else { return }
        let step = delta / Double(a.count * b.count).squareRoot()
        for x in a {
            var row = assoc[x] ?? [:]
            for y in b { row[y] = min(5, max(-3, (row[y] ?? 0) + step)) }
            if row.count > 80 {
                let keep = row.sorted { abs($0.value) > abs($1.value) }.prefix(60)
                row = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
            }
            assoc[x] = row
        }
    }

    /// Learns how well `reaction` fits messages containing `stems`.
    func learnReaction(stems: Set<String>, reaction: String, delta: Double) {
        guard !stems.isEmpty, delta != 0 else { return }
        let step = delta / Double(stems.count).squareRoot()
        for w in stems {
            var row = reactions[w] ?? [:]
            row[reaction] = min(5, max(-3, (row[reaction] ?? 0) + step))
            reactions[w] = row
        }
        scheduleSave()
    }

    // MARK: Editing

    /// Edits a sentence. If the new text equals another stored sentence, both are merged.
    @discardableResult
    func edit(_ id: String, text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let i = indexByID[id], !sentences[i].isImage else { return false }
        let key = TextTools.key(t)
        if let other = idByKey[key], other != id, let j = indexByID[other] {
            sentences[j].up += sentences[i].up
            sentences[j].down += sentences[i].down
            sentences[j].uses += sentences[i].uses
            sentences[j].seen += sentences[i].seen
            for (to, w) in pairs[id] ?? [:] where to != other {
                var row = pairs[other] ?? [:]
                row[to] = min(Tuning.pairMax, max(Tuning.pairMin, (row[to] ?? 0) + w))
                pairs[other] = row
            }
            for (from, row) in pairs where from != other {
                if let w = row[id] {
                    var r = row
                    r[other] = min(Tuning.pairMax, max(Tuning.pairMin, (r[other] ?? 0) + w))
                    pairs[from] = r
                }
            }
            remove(id)
            return true
        }
        sentences[i].text = t
        sentences[i].key = key
        sentences[i].tone = nil      // described again by the writing model
        rebuildIndex()
        scheduleSave()
        return true
    }

    func remove(_ id: String) {
        if let s = sentence(id), let img = s.image { ImageStore.delete(img) }
        sentences.removeAll { $0.id == id }
        pairs.removeValue(forKey: id)
        for (from, row) in pairs where row[id] != nil {
            var r = row
            r.removeValue(forKey: id)
            pairs[from] = r.isEmpty ? nil : r
        }
        rebuildIndex()
        scheduleSave()
    }

    func removeAll() {
        for s in sentences { if let img = s.image { ImageStore.delete(img) } }
        sentences = []
        pairs = [:]
        assoc = [:]
        reactions = [:]
        rebuildIndex()
        scheduleSave()
    }

    private func rebuildIndex() {
        indexByID = [:]
        idByKey = [:]
        stemCache = [:]
        for (i, s) in sentences.enumerated() {
            indexByID[s.id] = i
            idByKey[s.key] = s.id
        }
    }

    // MARK: Persistence

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        do {
            let brain = try JSONDecoder().decode(Brain.self, from: data)
            sentences = brain.sentences
            pairs = brain.pairs
            assoc = brain.assoc ?? [:]
            reactions = brain.reactions ?? [:]
            rebuildIndex()
        } catch {
            let backup = Paths.documents.appendingPathComponent("brain.corrupt.json")
            try? FileManager.default.removeItem(at: backup)
            try? FileManager.default.moveItem(at: fileURL, to: backup)
        }
    }

    func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    func saveNow(sync: Bool = false) {
        saveWork?.cancel()
        saveWork = nil
        let brain = Brain(version: 3, sentences: sentences, pairs: pairs, assoc: assoc, reactions: reactions)
        guard let data = try? JSONEncoder().encode(brain) else { return }
        let url = fileURL
        let write = { try? data.write(to: url, options: .atomic) }
        if sync { ioQueue.sync { _ = write() } } else { ioQueue.async { _ = write() } }
    }
}

// MARK: - Chat log

struct ChatMessage: Codable {
    enum Kind: String, Codable {
        case user, ai, note
    }

    var id: String = UUID().uuidString
    var kind: Kind
    var text: String
    var sentenceID: String?
    /// For AI bubbles: the user sentences it was a reply to
    var contextIDs: [String] = []
    /// Your 👍/👎 on an AI bubble: +1, -1 or 0
    var vote: Int = 0
    var date: Date? = Date()
    var imageName: String?
    /// Your tapback on this bubble
    var userReaction: String?
    /// The AI's tapback on this bubble
    var aiReaction: String?
    /// k-AI reply: entry in the learning memory (all bubbles of one reply share it)
    var experienceID: String?
    /// k-AI reply: how many learned examples were used
    var learnedFrom: Int?
    /// meaning-based reply: its recorded reasoning ("Gedanken")
    var thoughtID: String?
    /// the AI formulated this itself (shown in italics)
    var byAI: Bool?

    init(kind: Kind, text: String, sentenceID: String? = nil, contextIDs: [String] = [], imageName: String? = nil) {
        self.kind = kind
        self.text = text
        self.sentenceID = sentenceID
        self.contextIDs = contextIDs
        self.imageName = imageName
    }
}

final class ChatLog {
    static let shared = ChatLog()

    private(set) var messages: [ChatMessage] = []
    private var saveWork: DispatchWorkItem?
    private let ioQueue = DispatchQueue(label: "realai.chat.io")
    private let fileURL = Paths.documents.appendingPathComponent("chat.json")

    private init() {
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([ChatMessage].self, from: data) {
            messages = decoded
            if messages.count > 1000 { messages.removeFirst(messages.count - 1000) }
        }
    }

    func index(of id: String) -> Int? {
        return messages.firstIndex { $0.id == id }
    }

    func append(_ m: ChatMessage) {
        messages.append(m)
        scheduleSave()
    }

    func update(_ m: ChatMessage) {
        if let i = index(of: m.id) {
            messages[i] = m
            scheduleSave()
        }
    }

    func clear() {
        messages = []
        scheduleSave()
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    func saveNow(sync: Bool = false) {
        saveWork?.cancel()
        saveWork = nil
        guard let data = try? JSONEncoder().encode(messages) else { return }
        let url = fileURL
        let write = { try? data.write(to: url, options: .atomic) }
        if sync { ioQueue.sync { _ = write() } } else { ioQueue.async { _ = write() } }
    }
}
