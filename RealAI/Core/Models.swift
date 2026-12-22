import Foundation
import UIKit

// MARK: - Sentence

struct Sentence: Codable {
    var id: String
    var text: String
    var key: String
    var up: Int = 0
    var down: Int = 0
    var uses: Int = 0
    var seen: Int = 1
    var created: Date = Date()
    var lastUsed: Date?

    /// Net rating: upvotes minus downvotes.
    var score: Int { return up - down }
    var isQuestion: Bool { return text.hasSuffix("?") }
}

struct Brain: Codable {
    var version: Int = 1
    var sentences: [Sentence] = []
    /// pairs[A][B] = how well sentence B fits as a reply to sentence A (learned from typing order and votes)
    var pairs: [String: [String: Double]] = [:]
    /// assoc[wordA][wordB] = learned association between word stems (generalises pairs to new sentences)
    var assoc: [String: [String: Double]]?
}

enum Tuning {
    /// Sentences with a net rating at or below this are muted (never used by the AI).
    static let muteBelow = -3
    static let pairMin = -3.0
    static let pairMax = 6.0
}

// MARK: - Sentence store

final class SentenceStore {
    static let shared = SentenceStore()

    private(set) var sentences: [Sentence] = []
    private(set) var pairs: [String: [String: Double]] = [:]
    private(set) var assoc: [String: [String: Double]] = [:]

    private var indexByID: [String: Int] = [:]
    private var idByKey: [String: String] = [:]
    private var stemCache: [String: Set<String>] = [:]
    private var saveWork: DispatchWorkItem?
    private let ioQueue = DispatchQueue(label: "realai.store.io")
    private let fileURL = Paths.documents.appendingPathComponent("brain.json")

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
        let value = TextTools.stems(s.text)
        stemCache[id] = value
        return value
    }

    // MARK: Mutation

    /// Stores a sentence. Duplicates (same normalised text) are not stored twice.
    @discardableResult
    func add(_ text: String) -> (sentence: Sentence, isNew: Bool) {
        let key = TextTools.key(text)
        if let id = idByKey[key], let i = indexByID[id] {
            sentences[i].seen += 1
            scheduleSave()
            return (sentences[i], false)
        }
        let s = Sentence(id: UUID().uuidString, text: text, key: key)
        sentences.append(s)
        indexByID[s.id] = sentences.count - 1
        idByKey[key] = s.id
        scheduleSave()
        return (s, true)
    }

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

    /// Adjusts how well `to` fits as a reply to `from`.
    func link(from: String, to: String, delta: Double) {
        guard from != to, indexByID[from] != nil, indexByID[to] != nil else { return }
        var row = pairs[from] ?? [:]
        let value = min(Tuning.pairMax, max(Tuning.pairMin, (row[to] ?? 0) + delta))
        if abs(value) < 0.05 { row.removeValue(forKey: to) } else { row[to] = value }
        learnAssoc(from: stems(for: from), to: stems(for: to), delta: delta)
        pairs[from] = row.isEmpty ? nil : row
        scheduleSave()
    }

    func remove(_ id: String) {
        sentences.removeAll { $0.id == id }
        pairs.removeValue(forKey: id)
        for (from, row) in pairs {
            if row[id] != nil {
                var r = row
                r.removeValue(forKey: id)
                pairs[from] = r.isEmpty ? nil : r
            }
        }
        rebuildIndex()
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

    /// Edits a sentence. If the new text equals another stored sentence, both are merged.
    @discardableResult
    func edit(_ id: String, text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let i = indexByID[id] else { return false }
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
        rebuildIndex()
        scheduleSave()
        return true
    }

    func removeAll() {
        sentences = []
        pairs = [:]
        assoc = [:]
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

    /// Call on the main thread. `sync` = wait until the file is written (used when going to background).
    func saveNow(sync: Bool = false) {
        saveWork?.cancel()
        saveWork = nil
        let brain = Brain(version: 2, sentences: sentences, pairs: pairs, assoc: assoc)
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
    /// Stored sentence this bubble shows (nil for fragments and notes)
    var sentenceID: String?
    /// For AI bubbles: the user sentences it was a reply to
    var contextIDs: [String] = []
    /// This bubble's vote: +1, -1 or 0
    var vote: Int = 0
    /// When the bubble was posted (nil for messages from older versions)
    var date: Date? = Date()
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
            if messages.count > 300 { messages.removeFirst(messages.count - 300) }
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
