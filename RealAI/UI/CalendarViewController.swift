import UIKit

/// One row per day: your 3 most used words/emojis of that day (without excluded words).
final class CalendarViewController: UITableViewController {

    private var days: [String] = []

    private static let titleFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "EEEE, d. MMMM yyyy"
        return f
    }()

    init() {
        super.init(style: .plain)
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Kalender"
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Ausschlüsse", style: .plain,
                                                            target: self, action: #selector(openExclusions))
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 60
        Theme.style(tableView)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        days = DayStats.shared.sortedDays.filter { !DayStats.shared.top($0).isEmpty }
        tableView.reloadData()
        if days.isEmpty {
            let label = UILabel()
            label.text = "Noch keine Einträge."
            label.textAlignment = .center
            label.textColor = Theme.secondary
            tableView.backgroundView = label
        } else {
            tableView.backgroundView = nil
        }
    }

    @objc private func openExclusions() {
        navigationController?.pushViewController(ExclusionsViewController(), animated: true)
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return days.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        Theme.style(cell)
        cell.selectionStyle = .none
        let key = days[indexPath.row]
        if let d = DayStats.dayFormatter.date(from: key) {
            cell.detailTextLabel?.text = CalendarViewController.titleFormatter.string(from: d)
        } else {
            cell.detailTextLabel?.text = key
        }
        cell.textLabel?.numberOfLines = 0
        cell.textLabel?.font = UIFont.systemFont(ofSize: 17, weight: .medium)
        cell.textLabel?.text = DayStats.shared.top(key).map { "\($0.0) (\($0.1))" }.joined(separator: "  ·  ")
        return cell
    }
}

/// Words that never appear in the calendar (filler words etc.). Editable.
final class ExclusionsViewController: UITableViewController {

    private var words: [String] = []

    init() {
        super.init(style: .plain)
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Ausschlüsse"
        navigationItem.rightBarButtonItems = [
            UIBarButtonItem(barButtonSystemItem: .add, target: self, action: #selector(addWord)),
            UIBarButtonItem(title: "Standard", style: .plain, target: self, action: #selector(resetWords))
        ]
        Theme.style(tableView)
        reload()
    }

    private func reload() {
        words = Settings.excludedWords.sorted()
        tableView.reloadData()
    }

    private func save() {
        Settings.excludedWords = words
    }

    @objc private func addWord() {
        let alert = UIAlertController(title: "Wort ausschließen", message: "Mehrere Wörter mit Leerzeichen trennen.", preferredStyle: .alert)
        alert.addTextField { f in
            f.keyboardAppearance = .dark
            f.autocapitalizationType = .none
        }
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel, handler: nil))
        alert.addAction(UIAlertAction(title: "Hinzufügen", style: .default) { [weak self, weak alert] _ in
            guard let self = self, let text = alert?.textFields?.first?.text else { return }
            let new = text.split(whereSeparator: { $0 == " " || $0 == "," }).map { TextTools.folded(String($0)) }
            self.words = Array(Set(self.words + new.filter { !$0.isEmpty }))
            self.save()
            self.reload()
        })
        present(alert, animated: true, completion: nil)
    }

    @objc private func resetWords() {
        Settings.excludedWords = TextTools.defaultExcluded
        reload()
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return words.count
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        return "Wischen zum Entfernen"
    }

    override func tableView(_ tableView: UITableView, willDisplayHeaderView view: UIView, forSection section: Int) {
        Theme.styleHeaderFooter(view)
        (view as? UITableViewHeaderFooterView)?.backgroundView?.backgroundColor = Theme.background
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        Theme.style(cell)
        cell.selectionStyle = .none
        cell.textLabel?.text = words[indexPath.row]
        return cell
    }

    override func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle,
                            forRowAt indexPath: IndexPath) {
        guard editingStyle == .delete else { return }
        words.remove(at: indexPath.row)
        save()
        tableView.deleteRows(at: [indexPath], with: .automatic)
    }
}
