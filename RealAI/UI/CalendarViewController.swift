import UIKit

/// Month view: every day with a one-sentence summary (writing model) and the dates from the memories.
final class CalendarViewController: UIViewController, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {

    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.locale = Locale(identifier: "de_DE")
        c.firstWeekday = 2
        return c
    }()
    private var month = Date()
    private var selected = Date()
    private var days: [Date?] = []

    private let monthLabel = UILabel()
    private let grid: UICollectionView
    private let detail = UITextView()
    private let summarizeButton = UIButton(type: .system)
    private var gridHeight: NSLayoutConstraint!

    init() {
        let layout = UICollectionViewFlowLayout()
        layout.minimumInteritemSpacing = 0
        layout.minimumLineSpacing = 4
        grid = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Kalender"
        view.backgroundColor = Theme.background

        let prev = UIButton(type: .system)
        prev.setTitle("‹", for: .normal)
        prev.titleLabel?.font = UIFont.systemFont(ofSize: 28)
        prev.addTarget(self, action: #selector(prevMonth), for: .touchUpInside)
        let next = UIButton(type: .system)
        next.setTitle("›", for: .normal)
        next.titleLabel?.font = UIFont.systemFont(ofSize: 28)
        next.addTarget(self, action: #selector(nextMonth), for: .touchUpInside)
        monthLabel.font = UIFont.systemFont(ofSize: 18, weight: .semibold)
        monthLabel.textColor = Theme.text
        monthLabel.textAlignment = .center
        let top = UIStackView(arrangedSubviews: [prev, monthLabel, next])
        top.distribution = .equalCentering
        top.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(top)

        let weekdays = UIStackView(arrangedSubviews: ["Mo", "Di", "Mi", "Do", "Fr", "Sa", "So"].map { t -> UILabel in
            let l = UILabel()
            l.text = t
            l.font = UIFont.systemFont(ofSize: 12)
            l.textColor = Theme.secondary
            l.textAlignment = .center
            return l
        })
        weekdays.distribution = .fillEqually
        weekdays.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(weekdays)

        grid.backgroundColor = .clear
        grid.dataSource = self
        grid.delegate = self
        grid.isScrollEnabled = false
        grid.register(DayCell.self, forCellWithReuseIdentifier: "day")
        grid.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(grid)

        summarizeButton.setTitle("Diesen Tag jetzt zusammenfassen", for: .normal)
        summarizeButton.addTarget(self, action: #selector(summarizeSelected), for: .touchUpInside)
        summarizeButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(summarizeButton)

        detail.backgroundColor = .clear
        detail.textColor = Theme.text
        detail.font = UIFont.systemFont(ofSize: 15)
        detail.isEditable = false
        detail.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(detail)

        gridHeight = grid.heightAnchor.constraint(equalToConstant: 300)
        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: g.topAnchor, constant: 8),
            top.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 16),
            top.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -16),
            weekdays.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 6),
            weekdays.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 8),
            weekdays.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -8),
            grid.topAnchor.constraint(equalTo: weekdays.bottomAnchor, constant: 4),
            grid.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 8),
            grid.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -8),
            gridHeight,
            summarizeButton.topAnchor.constraint(equalTo: grid.bottomAnchor, constant: 4),
            summarizeButton.centerXAnchor.constraint(equalTo: g.centerXAnchor),
            detail.topAnchor.constraint(equalTo: summarizeButton.bottomAnchor, constant: 4),
            detail.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 12),
            detail.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -12),
            detail.bottomAnchor.constraint(equalTo: g.bottomAnchor)
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(reload), name: DayJournal.didChange, object: nil)
        DayJournal.shared.catchUp()
        reload()
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    @objc private func reload() {
        let comps = cal.dateComponents([.year, .month], from: month)
        let first = cal.date(from: comps)!
        let count = cal.range(of: .day, in: .month, for: first)!.count
        let offset = (cal.component(.weekday, from: first) - cal.firstWeekday + 7) % 7
        days = Array(repeating: nil, count: offset) + (0..<count).map { cal.date(byAdding: .day, value: $0, to: first) }
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "LLLL yyyy"
        monthLabel.text = f.string(from: first)
        grid.reloadData()
        view.layoutIfNeeded()
        let rows = CGFloat((days.count + 6) / 7)
        let w = max(1, grid.bounds.width / 7)
        gridHeight.constant = rows * (min(w, 48) + 4)
        showDetail()
    }

    private func events(on day: Date) -> [UserFacts.Fact] {
        return UserFacts.shared.facts.filter { f in
            guard let d = f.eventDate, f.monthOnly != true else { return false }
            return cal.isDate(d, inSameDayAs: day)
        }
    }

    private func monthEvents() -> [UserFacts.Fact] {
        return UserFacts.shared.facts.filter { f in
            guard let d = f.eventDate, f.monthOnly == true else { return false }
            return cal.isDate(d, equalTo: month, toGranularity: .month)
        }
    }

    private func showDetail() {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "EEEE, d. MMMM yyyy"
        var s = f.string(from: selected) + "\n\n"
        if let e = DayJournal.shared.entry(for: selected) {
            s += "📝 " + e + "\n\n"
        } else if !DayJournal.shared.messages(on: selected).isEmpty {
            s += cal.isDateInToday(selected) ? "📝 Der Tag läuft noch – morgen wird er zusammengefasst.\n\n"
                                              : "📝 Noch nicht zusammengefasst.\n\n"
        } else {
            s += "Keine Nachrichten an diesem Tag.\n\n"
        }
        for e in events(on: selected) {
            s += "📅 " + e.value + (e.eventHasTime == true ? " (" + UserFacts.label(e.eventDate!, monthOnly: false, hasTime: true) + ")" : "") + "\n"
        }
        let me = monthEvents()
        if !me.isEmpty {
            s += "\nIrgendwann in diesem Monat:\n" + me.map { "📅 " + $0.value }.joined(separator: "\n") + "\n"
        }
        // upcoming dates
        let today = cal.startOfDay(for: Date())
        let upcoming = UserFacts.shared.facts.filter { ($0.eventDate ?? .distantPast) >= today }
            .sorted { $0.eventDate! < $1.eventDate! }.prefix(5)
        if !upcoming.isEmpty {
            s += "\nDemnächst:\n" + upcoming.map { "• \($0.dateLabel ?? ""): \($0.value)" }.joined(separator: "\n")
        }
        detail.text = s
        summarizeButton.isHidden = DayJournal.shared.messages(on: selected).isEmpty || !WriterService.shared.isReady
    }

    @objc private func prevMonth() {
        month = cal.date(byAdding: .month, value: -1, to: month)!
        reload()
    }

    @objc private func nextMonth() {
        month = cal.date(byAdding: .month, value: 1, to: month)!
        reload()
    }

    @objc private func summarizeSelected() {
        summarizeButton.isEnabled = false
        summarizeButton.setTitle("Schreib-Modell fasst zusammen …", for: .normal)
        DayJournal.shared.summarize(selected) { [weak self] s in
            self?.summarizeButton.isEnabled = true
            self?.summarizeButton.setTitle("Diesen Tag jetzt zusammenfassen", for: .normal)
            if s == nil { self?.detail.text = (self?.detail.text ?? "") + "\n\n⚠️ Zusammenfassen hat nicht geklappt." }
            self?.reload()
        }
    }

    // MARK: Grid

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        return days.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "day", for: indexPath) as! DayCell
        if let d = days[indexPath.item] {
            cell.configure(day: cal.component(.day, from: d),
                           summary: DayJournal.shared.entry(for: d) != nil,
                           event: !events(on: d).isEmpty,
                           today: cal.isDateInToday(d),
                           selected: cal.isDate(d, inSameDayAs: selected))
        } else {
            cell.configure(day: nil, summary: false, event: false, today: false, selected: false)
        }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout,
                        sizeForItemAt indexPath: IndexPath) -> CGSize {
        let w = floor(collectionView.bounds.width / 7)
        return CGSize(width: w, height: min(w, 48))
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let d = days[indexPath.item] else { return }
        selected = d
        grid.reloadData()
        showDetail()
    }
}

private final class DayCell: UICollectionViewCell {
    private let number = UILabel()
    private let dots = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.layer.cornerRadius = 10
        number.textAlignment = .center
        number.font = UIFont.systemFont(ofSize: 16)
        dots.textAlignment = .center
        dots.font = UIFont.systemFont(ofSize: 8)
        let stack = UIStackView(arrangedSubviews: [number, dots])
        stack.axis = .vertical
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: contentView.centerYAnchor)
        ])
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    func configure(day: Int?, summary: Bool, event: Bool, today: Bool, selected: Bool) {
        number.text = day.map(String.init) ?? ""
        number.textColor = today ? Theme.accent : Theme.text
        number.font = today ? UIFont.boldSystemFont(ofSize: 16) : UIFont.systemFont(ofSize: 16)
        dots.text = (summary ? "🟢" : "") + (event ? "🟠" : "") + (summary || event ? "" : " ")
        contentView.backgroundColor = selected ? Theme.pill : .clear
    }
}
