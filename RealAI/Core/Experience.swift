import Foundation

/// k-AI's learning memory: every reply with the message it answered, your 👍/👎, your reactions and
/// the time. Before each reply the most similar good and bad examples are read from here (and from
/// Real AI's learned sentence pairs) and given to the model, so its answers follow your feedback.
/// File: Documents/k-AI-lernen.json
struct Experience: Codable {
    var id: String
    var context: String
    var reply: String
    var date: Date
    var up: Int = 0
    var down: Int = 0
    var reactions: [String: Int] = [:]
    /// time profile like Real AI's sentences (part of day, season, calendar day, weekend)
    var time: [String: Double]?

    /// > 0 = fitted, < 0 = did not fit
    var score: Double {
        var s = Double(up - down)
        for (r, n) in reactions {
            switch r {
            case "❤️", "😂", "‼️", "👍": s += 0.5 * Double(n)
            case "👎": s -= 1.0 * Double(n)
            case "❓": s -= 0.5 * Double(n)
            default: break
            }
        }
        return s
    }
}

struct LearnedExamples {
    var good: [(String, String)] = []
    var bad: [(String, String)] = []
    var count: Int { return good.count + bad.count }

    /// Block for the newest user turn.
    var promptBlock: String {
        guard count > 0 else { return "" }
        var s = "[Gelernt aus meinem Feedback – richte dich danach]"
        if !good.isEmpty {
            s += "\nDas kam gut an, antworte in diesem Stil:"
            for (c, r) in good { s += "\nIch: \(c)\nDu: \(r)" }
        }
        if !bad.isEmpty {
            s += "\nDas kam schlecht an, so NICHT antworten:"
            for (c, r) in bad { s += "\nIch: \(c)\nDu: \(r)" }
        }
        return s
    }
}

final class ExperienceStore {
    static let shared = ExperienceStore()

    private(set) var items: [Experience] = []
    private var index: [String: Int] = [:]
    private var saveWork: DispatchWorkItem?
    private let fileURL = Paths.documents.appendingPathComponent("k-AI-lernen.json")

    private init() {
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([Experience].self, from: data) {
            items = decoded
        }
        rebuild()
    }

    private func rebuild() {
        index = [:]
        for (i, e) in items.enumerated() { index[e.id] = i }
    }

    func add(context: String, reply: String, date: Date) -> String {
        let e = Experience(id: UUID().uuidString, context: context, reply: reply, date: date)
        items.append(e)
        if items.count > 3000 {
            // forget the oldest unrated ones first
            if let i = items.firstIndex(where: { $0.score == 0 }) { items.remove(at: i) } else { items.removeFirst() }
            rebuild()
        } else {
            index[e.id] = items.count - 1
        }
        scheduleSave()
        return e.id
    }

    func vote(id: String, old: Int, new: Int, date: Date) {
        guard let i = index[id] else { return }
        if old == 1 { items[i].up -= 1 } else if old == -1 { items[i].down -= 1 }
        if new == 1 { items[i].up += 1 } else if new == -1 { items[i].down += 1 }
        learnTime(i, date: date, delta: 0.7 * Double(new - old))
        scheduleSave()
    }

    func react(id: String, old: String?, new: String?, date: Date) {
        guard let i = index[id] else { return }
        let before = items[i].score
        if let o = old { items[i].reactions[o] = max(0, (items[i].reactions[o] ?? 0) - 1) }
        if let n = new { items[i].reactions[n, default: 0] += 1 }
        learnTime(i, date: date, delta: 0.5 * (items[i].score - before))
        scheduleSave()
    }

    private func learnTime(_ i: Int, date: Date, delta: Double) {
        guard delta != 0 else { return }
        var p = items[i].time ?? [:]
        for k in TimeContext.keys(date) { p[k] = min(6, max(-6, (p[k] ?? 0) + delta)) }
        items[i].time = p
    }

    func removeAll() {
        items = []
        rebuild()
        scheduleSave()
    }

    // MARK: Reading examples

    /// The most similar rated examples for this message (k-AI replies + Real AI sentence pairs).
    func examples(for message: String, date: Date, maxGood: Int = 3, maxBad: Int = 2) -> LearnedExamples {
        let q = TextTools.stems(message)
        var good: [(Double, String, String)] = []
        var bad: [(Double, String, String)] = []

        for e in items {
            let s = e.score
            guard s != 0 else { continue }
            let sim = TextTools.dice(q, TextTools.stems(e.context))
            guard sim >= 0.15 else { continue }
            let weight = sim * (1 + min(3, abs(s)) / 3) * exp(0.3 * max(-3, min(3, TimeContext.fit(e.time, now: date))))
            if s > 0 { good.append((weight, e.context, e.reply)) } else { bad.append((weight, e.context, e.reply)) }
        }

        // Real AI: sentence pairs learned from your answers and 👍/👎
        let store = SentenceStore.shared
        for (from, row) in store.pairs {
            guard let a = store.sentence(from), !a.isImage else { continue }
            let sim = TextTools.dice(q, store.stems(for: from))
            guard sim >= 0.25 else { continue }
            for (to, w) in row where abs(w) >= 1.0 {
                guard let b = store.sentence(to), !b.isImage else { continue }
                let weight = sim * (1 + min(3, abs(w)) / 3) * exp(0.3 * max(-3, min(3, TimeContext.fit(b.time, now: date))))
                if w > 0 { good.append((weight, a.text, b.text)) } else { bad.append((weight, a.text, b.text)) }
            }
        }

        func top(_ list: [(Double, String, String)], _ n: Int) -> [(String, String)] {
            var seen = Set<String>()
            var out: [(String, String)] = []
            for (_, c, r) in list.sorted(by: { $0.0 > $1.0 }) where !seen.contains(r) {
                seen.insert(r)
                out.append((String(c.prefix(160)), String(r.prefix(200))))
                if out.count >= n { break }
            }
            return out
        }
        return LearnedExamples(good: top(good, maxGood), bad: top(bad, maxBad))
    }

    // MARK: Saving

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    func saveNow() {
        saveWork?.cancel()
        saveWork = nil
        if let data = try? JSONEncoder().encode(items) { try? data.write(to: fileURL, options: .atomic) }
    }
}
