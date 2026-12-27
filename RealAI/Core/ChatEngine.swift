import Foundation

struct LearnedSegment {
    let text: String
    let sentence: Sentence?
}

/// Sentence-level "brain": remembers everything you send and answers with stored sentences or pictures.
/// What fits is learned purely from context: your answers, your 👍/👎, your reactions, and the time
/// (part of day, season, calendar day, weekend) at which something was said or rated.
final class ChatEngine {
    static let shared = ChatEngine()

    private let store = SentenceStore.shared

    private init() {}

    // MARK: Learning from you

    /// Remembers every sentence of `raw`. `lastAI` = the AI sentence you are answering:
    /// your first sentence is learned as a good follow-up to it.
    func learn(from raw: String, afterAI lastAI: String?, date: Date) -> [LearnedSegment] {
        var out: [LearnedSegment] = []
        var linked = false
        // one message stays one message (a full stop does not split it)
        let whole = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for text in whole.isEmpty ? [] : [whole] {
            let result = store.add(text)
            store.learnTime(id: result.sentence.id, date: date, delta: 0.3)
            if !linked, let ai = lastAI {
                store.link(from: ai, to: result.sentence.id, delta: 0.6)
                linked = true
            }
            out.append(LearnedSegment(text: text, sentence: result.sentence))
        }
        return out
    }

    func learnImage(_ fileName: String, afterAI lastAI: String?, date: Date) -> Sentence {
        let s = store.addImage(fileName)
        store.learnTime(id: s.id, date: date, delta: 0.3)
        if let ai = lastAI { store.link(from: ai, to: s.id, delta: 0.6) }
        return s
    }

    // MARK: Answering

    var hasSentences: Bool {
        return !store.sentences.isEmpty
    }

    /// Picks one stored sentence (or picture) as the reply.
    func pickReply(query: String, contextIDs: [String], date: Date) -> Sentence? {
        var qStems = TextTools.stems(query)
        for c in contextIDs { qStems.formUnion(store.stems(for: c)) }
        let qIsQuestion = query.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?")
        let boost = pairBoost(contexts: contextIDs, queryStems: qStems)

        var expected: [String: Double] = [:]
        for q in qStems {
            for (w, v) in store.assoc[q] ?? [:] { expected[w, default: 0] += v }
        }
        let qNorm = Double(max(1, qStems.count))

        var scored: [(Sentence, Double)] = []
        for s in store.sentences {
            let sStems = store.stems(for: s.id)

            // 1. context: word overlap, learned pairs, learned word associations
            let sim = TextTools.dice(qStems, sStems)
            let b = max(-3.0, min(6.0, boost[s.id] ?? 0))
            var a = 0.0
            for c in sStems { a += expected[c] ?? 0 }
            a = max(-2, min(3, a / (qNorm * Double(max(1, sStems.count))).squareRoot()))
            var w = max(0.02, 0.15 + 2.5 * sim + 1.5 * b + 1.2 * a)

            // 2. time: morning, summer, 1 January ... as learned from your messages and votes
            w *= exp(0.6 * max(-4, min(4, TimeContext.fit(s.time, now: date))))

            // 3. question answered by statement
            if qIsQuestion { w *= s.isQuestion ? 0.5 : 1.2 } else if s.isQuestion { w *= 0.8 }

            scored.append((s, w))
        }
        guard !scored.isEmpty else { return nil }
        scored.sort { $0.1 > $1.1 }
        let pick = weightedPick(Array(scored.prefix(8)))
        store.markUsed(pick.id)
        return pick
    }

    /// A picture from memory that clearly fits (learned from your answers and 👍/👎), or nil.
    func pickImage(query: String, contextIDs: [String], date: Date) -> Sentence? {
        var qStems = TextTools.stems(query)
        for c in contextIDs { qStems.formUnion(store.stems(for: c)) }
        let boost = pairBoost(contexts: contextIDs, queryStems: qStems)
        var expected: [String: Double] = [:]
        for q in qStems {
            for (w, v) in store.assoc[q] ?? [:] { expected[w, default: 0] += v }
        }
        var scored: [(Sentence, Double)] = []
        for s in store.sentences where s.isImage {
            let sStems = store.stems(for: s.id)
            var a = 0.0
            for c in sStems { a += expected[c] ?? 0 }
            a /= Double(max(1, qStems.count * sStems.count)).squareRoot()
            let fit = 1.5 * (boost[s.id] ?? 0) + 1.2 * a + 0.3 * TimeContext.fit(s.time, now: date)
            if fit > 1.0 { scored.append((s, fit)) }
        }
        guard !scored.isEmpty, Double.random(in: 0..<1) < 0.6 else { return nil }
        let pick = weightedPick(scored)
        store.markUsed(pick.id)
        return pick
    }

    /// Optional second sentence: only one that was clearly learned as a follow-up to `first`.
    func pickFollowUp(after first: Sentence, date: Date) -> Sentence? {
        guard let row = store.pairs[first.id] else { return nil }
        var scored: [(Sentence, Double)] = []
        for (id, weight) in row where weight > 1.0 {
            guard let s = store.sentence(id), s.id != first.id else { continue }
            scored.append((s, weight * exp(0.6 * max(-4, min(4, TimeContext.fit(s.time, now: date))))))
        }
        guard !scored.isEmpty else { return nil }
        let pick = weightedPick(scored)
        store.markUsed(pick.id)
        return pick
    }

    private func pairBoost(contexts: [String], queryStems: Set<String>) -> [String: Double] {
        var boost: [String: Double] = [:]
        let ctx = Set(contexts)
        for (from, row) in store.pairs {
            let s: Double
            if ctx.contains(from) {
                s = 1
            } else {
                s = TextTools.dice(queryStems, store.stems(for: from))
                if s < 0.3 { continue }
            }
            for (to, weight) in row { boost[to, default: 0] += weight * s }
        }
        return boost
    }

    private func weightedPick(_ items: [(Sentence, Double)]) -> Sentence {
        let total = items.reduce(0.0) { $0 + max(0, $1.1) }
        guard total > 0 else { return items[0].0 }
        var r = Double.random(in: 0..<total)
        for (s, w) in items {
            r -= max(0, w)
            if r < 0 { return s }
        }
        return items[items.count - 1].0
    }

    // MARK: Votes on AI bubbles

    /// old/new in -1, 0, +1. Changes how well this reply fits your message and the time it was said.
    func applyVote(sentenceID: String, old: Int, new: Int, contextIDs: [String], date: Date) {
        var up = 0
        var down = 0
        if old == 1 { up -= 1 } else if old == -1 { down -= 1 }
        if new == 1 { up += 1 } else if new == -1 { down += 1 }
        store.changeVotes(id: sentenceID, upDelta: up, downDelta: down)
        let delta = Double(new - old)
        for c in contextIDs { store.link(from: c, to: sentenceID, delta: delta) }
        store.learnTime(id: sentenceID, date: date, delta: 0.7 * delta)
    }

    // MARK: Reactions

    /// You reacted (or changed/removed your reaction) on a message with these words.
    func learnUserReaction(stems: Set<String>, old: String?, new: String?) {
        if let o = old { store.learnReaction(stems: stems, reaction: o, delta: -1) }
        if let n = new { store.learnReaction(stems: stems, reaction: n, delta: 1) }
    }

    /// You told the AI whether its reaction fitted.
    func rateAIReaction(stems: Set<String>, reaction: String, fits: Bool) {
        store.learnReaction(stems: stems, reaction: reaction, delta: fits ? 0.5 : -1.2)
    }

    /// The reaction the AI would put on a message with these words, or nil if none fits well enough.
    func predictReaction(stems: Set<String>) -> String? {
        guard !stems.isEmpty else { return nil }
        var score: [String: Double] = [:]
        for w in stems {
            for (r, v) in store.reactions[w] ?? [:] { score[r, default: 0] += v }
        }
        let norm = Double(stems.count).squareRoot()
        guard let best = score.max(by: { $0.value < $1.value }) else { return nil }
        let value = best.value / norm
        guard value >= 0.6 else { return nil }
        return Double.random(in: 0..<1) < min(0.9, value / 2) ? best.key : nil
    }
}
