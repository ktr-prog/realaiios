import UIKit

/// "Über dich": what the AI remembers about you. Swipe to delete, + to add.
final class FactsViewController: UITableViewController {

    private let store = UserFacts.shared

    init() {
        super.init(style: .plain)
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Über dich"
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .add, target: self, action: #selector(addFact))
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 56
        Theme.style(tableView)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reload()
    }

    private func reload() {
        tableView.reloadData()
        if store.facts.isEmpty {
            let label = UILabel()
            label.text = "Noch nichts gemerkt.\nErzähl einfach von dir – Name, Wohnort, was du magst, Pläne …\nLöschst du eine falsche Erinnerung, lernt die KI daraus."
            label.numberOfLines = 0
            label.textAlignment = .center
            label.textColor = Theme.secondary
            tableView.backgroundView = label
        } else {
            tableView.backgroundView = nil
        }
    }

    @objc private func addFact() {
        let alert = UIAlertController(title: "Neue Erinnerung", message: nil, preferredStyle: .alert)
        alert.addTextField { f in
            f.placeholder = "Kategorie (z. B. Name, Mag, Notiz)"
            f.keyboardAppearance = .dark
        }
        alert.addTextField { f in
            f.placeholder = "Inhalt"
            f.keyboardAppearance = .dark
        }
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel, handler: nil))
        alert.addAction(UIAlertAction(title: "Sichern", style: .default) { [weak self, weak alert] _ in
            let c = (alert?.textFields?[0].text ?? "").trimmingCharacters(in: .whitespaces)
            let v = (alert?.textFields?[1].text ?? "").trimmingCharacters(in: .whitespaces)
            guard !v.isEmpty else { return }
            let category = c.isEmpty ? "Notiz" : c
            guard MeaningService.shared.isReady else {
                self?.store.add(category: category, value: v)
                self?.reload()
                return
            }
            // by meaning: also becomes a new example, so similar sentences are remembered in future
            MeaningService.shared.embed([v]) { vectors in
                if let vec = vectors.first ?? nil {
                    self?.store.addSemantic(text: v, category: category, vector: vec, reason: "von dir hinzugefügt")
                    SemanticFacts.shared.learnMemory(category: category, text: v, vector: vec)
                } else {
                    self?.store.add(category: category, value: v)
                }
                self?.reload()
            }
        })
        present(alert, animated: true, completion: nil)
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return store.facts.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        Theme.style(cell)
        cell.selectionStyle = .none
        let f = store.facts[indexPath.row]
        cell.textLabel?.numberOfLines = 0
        cell.textLabel?.text = f.value
        var detail = f.category
        if let d = f.eventDate { detail += " · " + ChatDates.header(d) }
        if let r = f.reason { detail += " · " + r }
        cell.detailTextLabel?.numberOfLines = 0
        cell.detailTextLabel?.text = detail
        return cell
    }

    override func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle,
                            forRowAt indexPath: IndexPath) {
        guard editingStyle == .delete else { return }
        // deleting teaches the meaning model: sentences like this are not memories
        let f = store.facts[indexPath.row]
        if let v = f.vector, f.reason != "von dir hinzugefügt" { SemanticFacts.shared.learnNotAMemory(text: f.value, vector: v) }
        store.remove(at: indexPath.row)
        tableView.deleteRows(at: [indexPath], with: .automatic)
        if store.facts.isEmpty { reload() }
    }
}
