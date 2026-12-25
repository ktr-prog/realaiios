import Foundation

/// Counts the words and emojis you write per day (for the calendar).
final class DayStats {
    static let shared = DayStats()

    /// "yyyy-MM-dd" -> token -> count
    private(set) var days: [String: [String: Int]] = [:]
    private var saveWork: DispatchWorkItem?
    private let fileURL = Paths.documents.appendingPathComponent("kalender.json")

    static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private init() {
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([String: [String: Int]].self, from: data) {
            days = decoded
        } else {
            // first start: build from the existing chat history
            for m in ChatLog.shared.messages where m.kind == .user {
                if let d = m.date { add(m.text, date: d) }
            }
            if !days.isEmpty { save() }
        }
    }

    func record(_ text: String, date: Date) {
        add(text, date: date)
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.save() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    private func add(_ text: String, date: Date) {
        let key = DayStats.dayFormatter.string(from: date)
        var row = days[key] ?? [:]
        for t in TextTools.tokens(text) { row[t, default: 0] += 1 }
        days[key] = row
    }

    func save() {
        if let data = try? JSONEncoder().encode(days) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    func clear() {
        days = [:]
        save()
    }

    /// Top tokens of a day, without excluded words.
    func top(_ day: String, count: Int = 3) -> [(String, Int)] {
        let excluded = Set(Settings.excludedWords.map { TextTools.folded($0) })
        let row = days[day] ?? [:]
        return row.filter { !excluded.contains(TextTools.folded($0.key)) }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(count)
            .map { ($0.key, $0.value) }
    }

    var sortedDays: [String] {
        return days.keys.sorted(by: >)
    }
}
