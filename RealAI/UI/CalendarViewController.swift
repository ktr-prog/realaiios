import UIKit

/// Calendar filled only from the memories (dates, birthdays, plans): one source, no differences.
/// Swipe left/right for the next/previous month, tap a day to see what is on it.
final class CalendarViewController: UIViewController, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout,
                                    UITableViewDataSource, UITableViewDelegate {

    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.locale = Locale(identifier: "de_DE")
        c.firstWeekday = 2
        return c
    }()
    private var month = Date()
    private var selected = Calendar.current.startOfDay(for: Date())
    private var days: [Date?] = []

    private let card = UIView()
    private let monthLabel = UILabel()
    private let yearLabel = UILabel()
    private let grid: UICollectionView
    private let list = UITableView(frame: .zero, style: .grouped)
    private var gridHeight: NSLayoutConstraint!
    private var sections: [(String, [UserFacts.Fact])] = []
    private var dayMoods: [String: MoodModel.DayMood] = [:]
    private var selectedMood: MoodModel.DayMood? { return dayMoods[MoodModel.dayKey.string(from: selected)] }

    static func color(for category: String) -> UIColor {
        switch category {
        case "Geburtstage": return UIColor(red: 1.0, green: 0.42, blue: 0.62, alpha: 1)
        case "Vorhaben": return UIColor(red: 0.30, green: 0.82, blue: 0.48, alpha: 1)
        case "Termine": return UIColor(red: 0.04, green: 0.52, blue: 1.0, alpha: 1)
        default: return UIColor(red: 1.0, green: 0.72, blue: 0.25, alpha: 1)
        }
    }

    init() {
        let layout = UICollectionViewFlowLayout()
        layout.minimumInteritemSpacing = 0
        layout.minimumLineSpacing = 2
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
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Heute", style: .plain, target: self, action: #selector(goToday))

        card.backgroundColor = Theme.surface
        card.layer.cornerRadius = 18
        card.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(card)

        monthLabel.font = UIFont.systemFont(ofSize: 24, weight: .bold)
        monthLabel.textColor = Theme.text
        yearLabel.font = UIFont.systemFont(ofSize: 24, weight: .regular)
        yearLabel.textColor = Theme.secondary
        let prev = arrow("‹", #selector(prevMonth))
        let next = arrow("›", #selector(nextMonth))
        let titleRow = UIStackView(arrangedSubviews: [monthLabel, yearLabel, UIView(), prev, next])
        titleRow.spacing = 6
        titleRow.alignment = .center
        titleRow.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(titleRow)

        let weekdays = UIStackView(arrangedSubviews: ["MO", "DI", "MI", "DO", "FR", "SA", "SO"].map { t -> UILabel in
            let l = UILabel()
            l.text = t
            l.font = UIFont.systemFont(ofSize: 11, weight: .semibold)
            l.textColor = Theme.secondary
            l.textAlignment = .center
            return l
        })
        weekdays.distribution = .fillEqually
        weekdays.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(weekdays)

        grid.backgroundColor = .clear
        grid.dataSource = self
        grid.delegate = self
        grid.isScrollEnabled = false
        grid.register(CalendarDayCell.self, forCellWithReuseIdentifier: "day")
        grid.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(grid)

        for (dir, sel) in [(UISwipeGestureRecognizer.Direction.left, #selector(nextMonth)), (.right, #selector(prevMonth))] {
            let swipe = UISwipeGestureRecognizer(target: self, action: sel)
            swipe.direction = dir
            card.addGestureRecognizer(swipe)
        }

        list.dataSource = self
        list.delegate = self
        list.backgroundColor = .clear
        list.separatorColor = Theme.separator
        list.rowHeight = UITableView.automaticDimension
        list.estimatedRowHeight = 56
        list.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(list)

        gridHeight = grid.heightAnchor.constraint(equalToConstant: 280)
        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: g.topAnchor, constant: 8),
            card.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 10),
            card.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -10),
            titleRow.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            titleRow.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            titleRow.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -8),
            weekdays.topAnchor.constraint(equalTo: titleRow.bottomAnchor, constant: 10),
            weekdays.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 6),
            weekdays.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -6),
            grid.topAnchor.constraint(equalTo: weekdays.bottomAnchor, constant: 4),
            grid.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 6),
            grid.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -6),
            grid.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -8),
            gridHeight,
            list.topAnchor.constraint(equalTo: card.bottomAnchor, constant: 4),
            list.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            list.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reload()     // memories may have changed
        MoodModel.shared.prepare { [weak self] in self?.reload() }
        NotificationCenter.default.addObserver(self, selector: #selector(reload), name: MoodModel.didChange, object: nil)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        NotificationCenter.default.removeObserver(self, name: MoodModel.didChange, object: nil)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let rows = CGFloat((days.count + 6) / 7)
        let h = rows * (cellSide + 16)
        if abs(gridHeight.constant - h) > 0.5 {
            gridHeight.constant = h
            grid.collectionViewLayout.invalidateLayout()
        }
    }

    private var cellSide: CGFloat {
        let w = floor(max(1, grid.bounds.width) / 7)
        return min(w, 46)
    }

    private func arrow(_ t: String, _ sel: Selector) -> UIButton {
        let b = UIButton(type: .system)
        b.setTitle(t, for: .normal)
        b.titleLabel?.font = UIFont.systemFont(ofSize: 30, weight: .light)
        b.tintColor = Theme.accent
        b.widthAnchor.constraint(equalToConstant: 36).isActive = true
        b.addTarget(self, action: sel, for: .touchUpInside)
        return b
    }

    // MARK: Data (only from the memories)

    private func entries(on day: Date) -> [UserFacts.Fact] {
        return UserFacts.shared.facts.filter { UserFacts.falls($0, on: day) }
    }

    private func monthEntries() -> [UserFacts.Fact] {
        return UserFacts.shared.facts.filter { f in
            guard let d = f.eventDate, f.monthOnly == true else { return false }
            return cal.isDate(d, equalTo: month, toGranularity: .month)
        }
    }

    /// The next dated memories from today on (birthdays: their next date).
    private func upcoming(_ n: Int) -> [(Date, UserFacts.Fact)] {
        let today = cal.startOfDay(for: Date())
        var out: [(Date, UserFacts.Fact)] = []
        for f in UserFacts.shared.facts {
            guard let d = f.eventDate, f.monthOnly != true else { continue }
            var when = cal.startOfDay(for: d)
            if UserFacts.isYearly(f) {
                var c = cal.dateComponents([.month, .day], from: d)
                c.year = cal.component(.year, from: today)
                if let x = cal.date(from: c) { when = x < today ? cal.date(byAdding: .year, value: 1, to: x)! : x }
            }
            if when >= today { out.append((when, f)) }
        }
        return Array(out.sorted { $0.0 < $1.0 }.prefix(n))
    }

    @objc private func reload() {
        dayMoods = MoodModel.shared.moods()
        let first = cal.date(from: cal.dateComponents([.year, .month], from: month))!
        let count = cal.range(of: .day, in: .month, for: first)!.count
        let offset = (cal.component(.weekday, from: first) - cal.firstWeekday + 7) % 7
        days = Array(repeating: nil, count: offset) + (0..<count).map { cal.date(byAdding: .day, value: $0, to: first) }
        let mf = DateFormatter()
        mf.locale = Locale(identifier: "de_DE")
        mf.dateFormat = "LLLL"
        monthLabel.text = mf.string(from: first)
        yearLabel.text = String(cal.component(.year, from: first))
        grid.reloadData()
        view.setNeedsLayout()

        let df = DateFormatter()
        df.locale = Locale(identifier: "de_DE")
        df.dateFormat = "EEEE, d. MMMM"
        sections = []
        let day = entries(on: selected)
        sections.append((cal.isDateInToday(selected) ? "Heute · " + df.string(from: selected) : df.string(from: selected), day))
        let me = monthEntries()
        if !me.isEmpty { sections.append(("Irgendwann im " + mf.string(from: first), me)) }
        let next = upcoming(6).filter { !cal.isDate($0.0, inSameDayAs: selected) }.map { $0.1 }
        if !next.isEmpty { sections.append(("Demnächst", next)) }
        list.reloadData()
    }

    @objc private func prevMonth() {
        month = cal.date(byAdding: .month, value: -1, to: month)!
        animateMonth(from: -1)
    }

    @objc private func nextMonth() {
        month = cal.date(byAdding: .month, value: 1, to: month)!
        animateMonth(from: 1)
    }

    private func animateMonth(from direction: CGFloat) {
        reload()
        grid.transform = CGAffineTransform(translationX: 40 * direction, y: 0)
        grid.alpha = 0.3
        UIView.animate(withDuration: 0.22) {
            self.grid.transform = .identity
            self.grid.alpha = 1
        }
    }

    @objc private func goToday() {
        month = Date()
        selected = cal.startOfDay(for: Date())
        reload()
    }

    // MARK: Grid

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        return days.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "day", for: indexPath) as! CalendarDayCell
        if let d = days[indexPath.item] {
            let colors = entries(on: d).prefix(3).map { CalendarViewController.color(for: $0.category) }
            let mood = dayMoods[MoodModel.dayKey.string(from: d)]?.level
            cell.configure(day: cal.component(.day, from: d), mood: mood, dots: Array(colors), today: cal.isDateInToday(d),
                           selected: cal.isDate(d, inSameDayAs: selected),
                           weekend: cal.isDateInWeekend(d))
        } else {
            cell.configure(day: nil, mood: nil, dots: [], today: false, selected: false, weekend: false)
        }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout,
                        sizeForItemAt indexPath: IndexPath) -> CGSize {
        return CGSize(width: floor(collectionView.bounds.width / 7), height: cellSide + 14)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let d = days[indexPath.item] else { return }
        selected = d
        UISelectionFeedbackGenerator().selectionChanged()
        reload()
    }

    // MARK: List

    // section 0 = the day's mood, then the sections with memories

    func numberOfSections(in tableView: UITableView) -> Int { return sections.count + 1 }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        return section == 0 ? "Stimmung" : sections[section - 1].0
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if section == 0 { return 1 }
        return max(sections[section - 1].1.count, section == 1 ? 1 : 0)
    }

    private func pct(_ x: Double) -> String { return "\(Int((x * 100).rounded())) %" }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard indexPath.section == 0, let m = selectedMood else { return }
        let day = selected
        let sheet = UIAlertController(title: "Wie war der Tag?", message: "Die App lernt daraus, welche Nachrichten zu welcher Stimmung gehören.", preferredStyle: .actionSheet)
        for level in MoodModel.levels {
            let mark = level == m.level ? "  ✓" : ""
            let action = UIAlertAction(title: "\(level) – " + (MoodFace.names[level] ?? "") + mark, style: .default) { _ in
                MoodModel.shared.correct(day: day, to: level)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
            action.setValue(MoodFace.image(level: level, size: 30), forKey: "image")
            sheet.addAction(action)
        }
        if m.byYou {
            sheet.addAction(UIAlertAction(title: "Wieder automatisch", style: .destructive) { _ in
                MoodModel.shared.resetOverride(day: day)
            })
        }
        sheet.addAction(UIAlertAction(title: "Abbrechen", style: .cancel, handler: nil))
        sheet.popoverPresentationController?.sourceView = list
        sheet.popoverPresentationController?.sourceRect = list.rectForRow(at: indexPath)
        present(sheet, animated: true, completion: nil)
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        Theme.style(cell)
        if indexPath.section == 0 {
            cell.textLabel?.numberOfLines = 0
            cell.detailTextLabel?.numberOfLines = 0
            cell.detailTextLabel?.textColor = Theme.secondary
            guard let m = selectedMood else {
                cell.textLabel?.text = MoodModel.shared.isReady ? "Keine Nachrichten an diesem Tag" : "Das Bedeutungs-Modell wird für die Stimmung gebraucht"
                cell.textLabel?.textColor = Theme.secondary
                cell.selectionStyle = .none
                return cell
            }
            let name = MoodFace.names[m.level] ?? ""
            cell.imageView?.image = MoodFace.image(level: m.level, size: 42)
            cell.textLabel?.font = UIFont.systemFont(ofSize: 20, weight: .semibold)
            cell.textLabel?.textColor = MoodFace.color(m.level)
            cell.textLabel?.text = name + (m.messages > 0 ? String(format: " · %.1f von 5", m.score).replacingOccurrences(of: ".", with: ",") : "")
            var detail = m.shares.filter { $0.1 >= 0.03 }.map { "\(MoodFace.names[$0.0] ?? "") \(pct($0.1))" }.joined(separator: " · ")
            if !detail.isEmpty { detail += "\n" }
            detail += m.byYou ? "✓ von dir festgelegt – tippen zum Ändern" : "aus \(m.messages) Nachrichten – stimmt nicht? Tippen zum Ändern"
            cell.detailTextLabel?.text = detail
            cell.accessoryType = .disclosureIndicator
            return cell
        }
        let items = sections[indexPath.section - 1].1
        guard indexPath.row < items.count else {
            cell.textLabel?.text = "Nichts eingetragen"
            cell.textLabel?.textColor = Theme.secondary
            cell.selectionStyle = .none
            return cell
        }
        let f = items[indexPath.row]
        let icon = UserFacts.icons[f.category] ?? "•"
        cell.textLabel?.numberOfLines = 0
        cell.textLabel?.text = icon + "  " + UserFacts.display(f.value)
        cell.detailTextLabel?.text = [f.category, f.dateLabel].compactMap { $0 }.joined(separator: " · ")
        cell.detailTextLabel?.textColor = CalendarViewController.color(for: f.category)
        cell.selectionStyle = .none
        return cell
    }
}

private final class CalendarDayCell: UICollectionViewCell {
    private let circle = UIView()
    private let number = UILabel()
    private let moodView = UIImageView()
    private let dots = UIStackView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        circle.translatesAutoresizingMaskIntoConstraints = false
        circle.layer.cornerRadius = 17
        contentView.addSubview(circle)
        number.translatesAutoresizingMaskIntoConstraints = false
        number.textAlignment = .center
        contentView.addSubview(number)
        moodView.translatesAutoresizingMaskIntoConstraints = false
        moodView.contentMode = .scaleAspectFit
        contentView.addSubview(moodView)
        dots.axis = .horizontal
        dots.spacing = 3
        dots.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(dots)
        NSLayoutConstraint.activate([
            circle.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            circle.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 2),
            circle.widthAnchor.constraint(equalToConstant: 34),
            circle.heightAnchor.constraint(equalToConstant: 34),
            number.centerXAnchor.constraint(equalTo: circle.centerXAnchor),
            number.centerYAnchor.constraint(equalTo: circle.centerYAnchor),
            moodView.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            moodView.topAnchor.constraint(equalTo: circle.bottomAnchor, constant: 0),
            moodView.widthAnchor.constraint(equalToConstant: 21),
            moodView.heightAnchor.constraint(equalToConstant: 14),
            dots.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            dots.topAnchor.constraint(equalTo: moodView.bottomAnchor, constant: 1),
            dots.heightAnchor.constraint(equalToConstant: 5)
        ])
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    func configure(day: Int?, mood: Int?, dots colors: [UIColor], today: Bool, selected: Bool, weekend: Bool) {
        number.text = day.map(String.init) ?? ""
        moodView.image = mood.map { MoodFace.image(level: $0, size: 21) }
        number.font = UIFont.systemFont(ofSize: 17, weight: today || selected ? .semibold : .regular)
        if selected {
            circle.backgroundColor = today ? Theme.destructive : Theme.text
            number.textColor = today ? .white : .black
        } else {
            circle.backgroundColor = .clear
            number.textColor = today ? Theme.destructive : (weekend ? Theme.secondary : Theme.text)
        }
        dots.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for c in colors {
            let d = UIView()
            d.backgroundColor = c
            d.layer.cornerRadius = 2.5
            d.translatesAutoresizingMaskIntoConstraints = false
            d.widthAnchor.constraint(equalToConstant: 5).isActive = true
            d.heightAnchor.constraint(equalToConstant: 5).isActive = true
            dots.addArrangedSubview(d)
        }
    }
}
