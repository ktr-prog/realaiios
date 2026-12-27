import UIKit

/// Tidying up, while the phone is charging (once a day) or when you start it yourself:
/// merge similar memories, sort out own sentences you rated badly, describe how sentences sound,
/// write the missing day sentences and a short profile of you.
final class NightShift {
    static let shared = NightShift()
    static let didChange = Notification.Name("NightShiftDidChange")

    private(set) var running = false
    private(set) var step: String?
    private(set) var report: [String] = []

    var lastRun: Date? {
        get { return UserDefaults.standard.object(forKey: "nightshift-last") as? Date }
        set { UserDefaults.standard.set(newValue, forKey: "nightshift-last") }
    }

    static let profilePrompt = """
    Fasse zusammen, was du über den User weißt, in höchstens drei kurzen Sätzen. Dritte Person, beginne mit "User". \
    Nur was in den Notizen steht, nichts erfinden. Antworte nur mit den Sätzen.
    """

    /// AI-written sentences you did not rate positively are removed; the last 20 AI replies stay
    /// so you can still swipe them.
    @discardableResult
    static func removeUnratedOwnSentences() -> Int {
        var keep = Set<String>()
        var n = 0
        for m in ChatLog.shared.messages.reversed() where m.kind == .ai {
            if let sid = m.sentenceID { keep.insert(sid) }
            n += 1
            if n >= 20 { break }
        }
        return SentenceStore.shared.removeUnconfirmed(keep: keep)
    }

    private func set(_ s: String?) {
        step = s
        NotificationCenter.default.post(name: NightShift.didChange, object: nil)
    }

    /// Runs automatically once a day while the phone is charging and the app is open.
    func runIfCharging() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let state = UIDevice.current.batteryState
        guard state == .charging || state == .full, UIApplication.shared.applicationState == .active else { return }
        if let last = lastRun, Calendar.current.isDateInToday(last) {
            MemoryWriter.shared.describeSentences(count: 10)     // the rest of the sentences, bit by bit
            return
        }
        run()
    }

    func run(completion: (() -> Void)? = nil) {
        guard !running, WriterService.shared.isReady else { completion?(); return }
        running = true
        report = []
        set("Erinnerungen werden verglichen …")
        // 1. vectors for memories that have none, then merge the ones that mean the same
        let facts = UserFacts.shared.facts
        let missing = facts.indices.filter { facts[$0].vector == nil }
        let texts = missing.map { facts[$0].value }
        let afterVectors = { [weak self] in
            guard let self = self else { return }
            let n = UserFacts.shared.mergeSimilar()
            self.report.append(n > 0 ? "🔁 \(n) ähnliche Erinnerungen zusammengeführt" : "🔁 keine doppelten Erinnerungen")
            // 2. own sentences you rated badly are sorted out
            self.set("Schlechte eigene Sätze werden aussortiert …")
            let bad = SentenceStore.shared.sentences.filter { $0.byAI == true && SemanticMemory.shared.rewardSum(for: $0.id) <= -0.5 }
            for s in bad { SentenceStore.shared.remove(s.id) }
            let unrated = NightShift.removeUnratedOwnSentences()
            self.report.append("🗑 \(bad.count) eigene Sätze aussortiert, die dir nicht gefielen, \(unrated) unbewertete verworfen")
            // 3. tone of up to 200 sentences
            self.set("Sätze werden beschrieben …")
            let before = MemoryWriter.shared.toneProgress.done
            MemoryWriter.shared.describeSentences(count: 200) {
                let tp = MemoryWriter.shared.toneProgress
                self.report.append("🏷 \(tp.done - before) Sätze beschrieben (\(tp.done)/\(tp.total))")
                // 4. missing day sentences
                self.set("Tage werden zusammengefasst …")
                let entriesBefore = DayJournal.shared.entries.count
                DayJournal.shared.catchUp {
                    self.report.append("📅 \(DayJournal.shared.entries.count - entriesBefore) Tage zusammengefasst")
                    // 5. profile
                    self.set("Profil wird geschrieben …")
                    self.writeProfile {
                        self.lastRun = Date()
                        self.running = false
                        self.set(nil)
                        completion?()
                    }
                }
            }
        }
        if !texts.isEmpty && MeaningService.shared.isReady {
            MeaningService.shared.embed(texts) { vectors in
                for (k, idx) in missing.enumerated() where k < vectors.count {
                    if let v = vectors[k] { UserFacts.shared.setVector(v, at: idx) }
                }
                afterVectors()
            }
        } else {
            afterVectors()
        }
    }

    private func writeProfile(_ done: @escaping () -> Void) {
        let notes = UserFacts.shared.facts.suffix(30).map { f -> String in
            "- \(f.category): \(f.value)" + (f.dateLabel.map { " (\($0))" } ?? "")
        }
        guard !notes.isEmpty else {
            report.append("👤 noch kein Profil (keine Erinnerungen)")
            done()
            return
        }
        WriterService.shared.generate(fixedSystem: NightShift.profilePrompt, system: "",
                                      user: "Notizen:\n" + notes.joined(separator: "\n"), maxTokens: 100) { [weak self] out, _, _ in
            var p = (out ?? "").replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            p = p.trimmingCharacters(in: CharacterSet(charactersIn: "\"„“"))
            if p.lowercased().hasPrefix("user"), p.count > 10 {
                UserFacts.shared.profile = String(p.prefix(400))
                self?.report.append("👤 Profil aktualisiert")
            } else {
                self?.report.append("👤 Profil konnte nicht geschrieben werden")
            }
            done()
        }
    }
}
