import Foundation

struct LearnedSegment {
    let text: String
    /// nil = not a full sentence, so it is not remembered
    let sentence: Sentence?
}

/// Sentence-level "brain": stores only full user sentences, rates them by votes and
/// answers with whole stored sentences that fit the context.
final class ChatEngine {
    static let shared = ChatEngine()

    private let store = SentenceStore.shared
    private var recent: [String] = []   // ids of the last AI sentences, newest last

    private init() {}

    func resetRecent() {
        recent = []
    }

    // MARK: Learning from the user

    /// Remembers every full sentence of `raw`. `lastAI` is the AI sentence the user is answering (if any):
    /// the user's first sentence is then learned as a good follow-up to it.
    func learn(from raw: String, afterAI lastAI: String?) -> [LearnedSegment] {
        var out: [LearnedSegment] = []
        var linked = false
        for seg in TextTools.segments(from: raw) {
            if seg.isFull {
                let result = store.add(seg.text)
                if !linked, let ai = lastAI {
                    store.link(from: ai, to: result.sentence.id, delta: 0.6)
                    linked = true
                }
                out.append(LearnedSegment(text: seg.text, sentence: result.sentence))
            } else {
                out.append(LearnedSegment(text: seg.text, sentence: nil))
            }
        }
        return out
    }

    // MARK: Answering

    var hasUsableSentences: Bool {
        return store.sentences.contains { $0.score > Tuning.muteBelow }
    }

    /// Picks one stored sentence as the reply to `query`.
    /// `contextIDs` are the stored sentences of the user's message (never repeated back).
    func pickReply(query: String, contextIDs: [String], avoid: Set<String> = []) -> Sentence? {
        let qStems = TextTools.stems(query)
        let qKey = TextTools.key(query)
        let qIsQuestion = query.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?")
        let boost = pairBoost(contexts: contextIDs, queryStems: qStems)
        let blocked = Set(contextIDs).union(avoid)
        // words the AI learned to expect after the words of the query
        var expected: [String: Double] = [:]
        for q in qStems {
            for (w, v) in store.assoc[q] ?? [:] { expected[w, default: 0] += v }
        }
        let qNorm = Double(max(1, qStems.count))

        var scored: [(Sentence, Double)] = []
        for s in store.sentences {
            if s.score <= Tuning.muteBelow || blocked.contains(s.id) || s.key == qKey { continue }

            // 1. learned quality (votes)
            var w = exp(0.6 * Double(max(-6, min(8, s.score))))

            // 2. fit to the context: word overlap + learned pairs
            let sim = TextTools.dice(qStems, store.stems(for: s.id))
            let b = max(-3.0, min(6.0, boost[s.id] ?? 0))
            let cStems = store.stems(for: s.id)
            var a = 0.0
            for c in cStems { a += expected[c] ?? 0 }
            a = max(-2, min(3, a / (qNorm * Double(max(1, cStems.count))).squareRoot()))
            w *= max(0.02, 0.15 + 2.5 * sim + 1.5 * b + 1.2 * a)

            // 3. question answered by statement, not by another question
            if qIsQuestion { w *= s.isQuestion ? 0.5 : 1.2 } else if s.isQuestion { w *= 0.8 }

            // 4. avoid repeating itself
            if let pos = recent.lastIndex(of: s.id) {
                let age = recent.count - pos
                w *= age <= 3 ? 0.02 : 0.15
            }

            // 5. give unused sentences a chance
            if s.uses == 0 { w *= 1.25 }

            scored.append((s, w))
        }
        guard !scored.isEmpty else { return nil }
        scored.sort { $0.1 > $1.1 }
        let pick = weightedPick(Array(scored.prefix(6)))
        remember(pick)
        return pick
    }

    /// Optional second sentence: only a sentence that was learned as a follow-up to `first`.
    func pickFollowUp(after first: Sentence, avoid: Set<String> = []) -> Sentence? {
        guard let row = store.pairs[first.id] else { return nil }
        var scored: [(Sentence, Double)] = []
        for (id, weight) in row where weight > 1.0 {
            guard let s = store.sentence(id), s.score > Tuning.muteBelow, s.id != first.id,
                  !avoid.contains(id), s.key != first.key else { continue }
            if let pos = recent.lastIndex(of: id), recent.count - pos <= 3 { continue }
            scored.append((s, weight * exp(0.6 * Double(max(-6, min(8, s.score))))))
        }
        guard !scored.isEmpty else { return nil }
        let pick = weightedPick(scored)
        remember(pick)
        return pick
    }

    private func remember(_ s: Sentence) {
        store.markUsed(s.id)
        recent.append(s.id)
        if recent.count > 12 { recent.removeFirst(recent.count - 12) }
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

    // MARK: Votes

    /// Applies a changed vote of one chat bubble (old/new in -1, 0, +1).
    /// The sentence's rating changes for every bubble; for AI bubbles the pair
    /// "user sentence -> this reply" is also strengthened or weakened.
    func applyVote(sentenceID: String, old: Int, new: Int, contextIDs: [String], isAI: Bool) {
        var up = 0
        var down = 0
        if old == 1 { up -= 1 } else if old == -1 { down -= 1 }
        if new == 1 { up += 1 } else if new == -1 { down += 1 }
        store.changeVotes(id: sentenceID, upDelta: up, downDelta: down)
        if isAI {
            let delta = Double(new - old)
            for c in contextIDs { store.link(from: c, to: sentenceID, delta: delta) }
        }
    }
}
