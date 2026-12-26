import UIKit

/// "Gedanken": what the meaning model understood and why it chose each answer.
final class ThoughtsViewController: UITableViewController {

    private var items: [SemanticMemory.Thought] = []
    private let dateFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "d.M. HH:mm"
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
        title = "Gedanken"
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 64
        Theme.style(tableView)
        NotificationCenter.default.addObserver(self, selector: #selector(reload), name: MeaningService.didChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(reload), name: WriterService.didChange, object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reload()
    }

    @objc private func reload() {
        items = SemanticMemory.shared.thoughts.reversed()
        tableView.reloadData()
    }

    private var statusText: String {
        let mem = SemanticMemory.shared
        let cov = mem.coverage
        let state: String
        switch MeaningService.shared.status {
        case .notInBuild: state = "nicht im Build"
        case .notDownloaded: state = "nicht geladen (Einstellungen)"
        case .downloading(let p): state = "lädt \(Int(p * 100)) %"
        case .importing: state = "wird importiert"
        case .indexing(let a, let b): state = "liest ein \(a)/\(b)"
        case .ready: state = Settings.llmEnabled ? "aktiv" : "aus"
        case .failed(let e): state = "Fehler: \(e)"
        }
        let writer: String
        switch WriterService.shared.status {
        case .notInBuild: writer = "nicht im Build"
        case .notDownloaded: writer = "nicht geladen (Einstellungen)"
        case .downloading(let p): writer = "lädt \(Int(p * 100)) %"
        case .importing: writer = "wird importiert"
        case .ready: writer = "aktiv"
        case .failed(let e): writer = "Fehler: \(e)"
        }
        let tp = MemoryWriter.shared.toneProgress
        return "Bedeutungs-Modell: \(state)\nSchreib-Modell: \(writer) · \(tp.done)/\(tp.total) Sätze beschrieben (läuft beim Laden des Handys)\n\(cov.have)/\(cov.total) Sätze verstanden · \(mem.experiences.count) Erfahrungen gesammelt\n" +
               "Tippe auf einen Gedanken, um zu sehen, was die KI verstanden und abgewogen hat."
    }

    override func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        let label = UILabel()
        label.numberOfLines = 0
        label.font = UIFont.systemFont(ofSize: 12)
        label.textColor = Theme.secondary
        label.text = statusText
        let box = UIView()
        box.backgroundColor = Theme.background
        label.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: box.topAnchor, constant: 10),
            label.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -10),
            label.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -16)
        ])
        return box
    }

    override func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        return UITableView.automaticDimension
    }

    override func tableView(_ tableView: UITableView, estimatedHeightForHeaderInSection section: Int) -> CGFloat {
        return 70
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return items.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        Theme.style(cell)
        let t = items[indexPath.row]
        let chosen = t.candidates.indices.contains(t.chosen) ? t.candidates[t.chosen] : nil
        cell.textLabel?.numberOfLines = 2
        cell.textLabel?.text = "Du: \(t.input)"
        var detail = ""
        if let m = t.mood { detail += "wirkt \(m) · " }
        detail += "→ „\(chosen?.text ?? "?")“ · \(dateFormat.string(from: t.date))"
        if let c = chosen { detail += c.evidence > 0 ? " · \(c.evidence) Erfahrungen" : " · neu ausprobiert" }
        if !t.feedback.isEmpty { detail += " · \(t.feedback.last!)" }
        cell.detailTextLabel?.numberOfLines = 3
        cell.detailTextLabel?.text = detail
        cell.accessoryType = .disclosureIndicator
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        navigationController?.pushViewController(ThoughtDetailViewController(thought: items[indexPath.row]), animated: true)
    }
}

/// The full reasoning of one answer.
final class ThoughtDetailViewController: UIViewController {
    private let thought: SemanticMemory.Thought

    init(thought: SemanticMemory.Thought) {
        self.thought = thought
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Gedankengang"
        view.backgroundColor = Theme.background
        let text = UITextView()
        text.translatesAutoresizingMaskIntoConstraints = false
        text.isEditable = false
        text.backgroundColor = Theme.background
        text.textColor = Theme.text
        text.font = UIFont.systemFont(ofSize: 15)
        text.textContainerInset = UIEdgeInsets(top: 14, left: 12, bottom: 20, right: 12)
        text.text = SemanticMemory.shared.thought(thought.id)?.explanation ?? thought.explanation
        view.addSubview(text)
        NSLayoutConstraint.activate([
            text.topAnchor.constraint(equalTo: view.topAnchor),
            text.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            text.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            text.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
    }
}
