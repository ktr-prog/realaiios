import Foundation

/// One sentence per day, written by the writing model from your messages of that day.
final class DayJournal {
    static let shared = DayJournal()
    static let didChange = Notification.Name("DayJournalDidChange")

    private(set) var entries: [String: String] = [:]     // "2026-12-27" → "User hatte …"
    private let fileURL = Paths.documents.appendingPathComponent("tagebuch.json")
    private var running = false

    static let keyFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func key(_ d: Date) -> String { return keyFormat.string(from: d) }

    private init() {
        if let d = try? Data(contentsOf: fileURL), let e = try? JSONDecoder().decode([String: String].self, from: d) { entries = e }
    }

    func entry(for day: Date) -> String? { return entries[DayJournal.key(day)] }

    /// Your messages of one day.
    func messages(on day: Date) -> [String] {
        let cal = Calendar.current
        return ChatLog.shared.messages.filter { m in
            m.kind == .user && !m.text.isEmpty && (m.date.map { cal.isDate($0, inSameDayAs: day) } ?? false)
        }.map { $0.text }
    }

    static let prompt = """
    Fasse den Tag des Users in einem einzigen kurzen Satz zusammen. Schreib in der dritten Person, der Satz beginnt mit "User". \
    Nur was in den Nachrichten steht, nichts erfinden. Antworte nur mit dem Satz.
    """

    /// Writes the sentence for one day (also today, on request). `completion` on the main thread.
    func summarize(_ day: Date, completion: ((String?) -> Void)? = nil) {
        let lines = messages(on: day)
        guard !lines.isEmpty, WriterService.shared.isReady else { completion?(nil); return }
        var text = ""
        for l in lines where text.count < 1400 { text += "- " + String(l.prefix(200)) + "\n" }
        let label = UserFacts.label(day, monthOnly: false, hasTime: false)
        WriterService.shared.generate(fixedSystem: DayJournal.prompt, system: "",
                                      user: "Nachrichten des Users am \(label):\n\(text)", maxTokens: 60, threads: 1) { [weak self] out, _, _ in
            var s = (out ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            s = s.trimmingCharacters(in: CharacterSet(charactersIn: "\"„“"))
            if let nl = s.firstIndex(of: "\n") { s = String(s[..<nl]) }
            guard s.lowercased().hasPrefix("user"), s.count > 8, let self = self else { completion?(nil); return }
            self.entries[DayJournal.key(day)] = s
            self.save()
            NotificationCenter.default.post(name: DayJournal.didChange, object: nil)
            completion?(s)
        }
    }

    /// Writes the missing sentences of the last two weeks, one after another.
    func catchUp(completion: (() -> Void)? = nil) {
        guard !running, WriterService.shared.isReady else { completion?(); return }
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let missing = (1...14).compactMap { cal.date(byAdding: .day, value: -$0, to: today) }
            .filter { entries[DayJournal.key($0)] == nil && !messages(on: $0).isEmpty }
        guard !missing.isEmpty else { completion?(); return }
        running = true
        func step(_ i: Int) {
            guard i < missing.count else { running = false; completion?(); return }
            summarize(missing[i]) { _ in step(i + 1) }
        }
        step(0)
    }

    private func save() {
        if let d = try? JSONEncoder().encode(entries) { try? d.write(to: fileURL, options: .atomic) }
    }
}
