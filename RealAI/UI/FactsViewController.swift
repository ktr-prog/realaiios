import UIKit

/// "Über dich": short notes the writing model wrote about you, grouped by category.
/// Tap to edit, swipe to delete (the model is told not to write such notes again), + to add.
final class FactsViewController: UITableViewController, UISearchResultsUpdating {

    private let store = UserFacts.shared
    /// (category, indices into store.facts, newest first)
    private var groups: [(String, [Int])] = []

    init() {
        super.init(style: .grouped)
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
        let search = UISearchController(searchResultsController: nil)
        search.searchResultsUpdater = self
        search.obscuresBackgroundDuringPresentation = false
        search.searchBar.placeholder = "Erinnerungen suchen"
        search.searchBar.keyboardAppearance = .dark
        search.searchBar.barStyle = .black
        navigationItem.searchController = search
        navigationItem.hidesSearchBarWhenScrolling = false
        definesPresentationContext = true
    }

    private var query = ""

    func updateSearchResults(for searchController: UISearchController) {
        query = searchController.searchBar.text ?? ""
        reload()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reload()
    }

    private func reload() {
        var map: [String: [Int]] = [:]
        let q = TextTools.folded(query.trimmingCharacters(in: .whitespaces))
        for (i, f) in store.facts.enumerated() where q.isEmpty || TextTools.folded(UserFacts.display(f.value) + " " + f.category).contains(q) {
            map[f.category, default: []].append(i)
        }
        groups = UserFacts.categories.compactMap { c in map[c].map { (c, Array($0.reversed())) } }
        for (c, list) in map where !UserFacts.categories.contains(c) { groups.append((c, Array(list.reversed()))) }
        tableView.reloadData()
        if let p = store.profile {
            let label = UILabel()
            label.numberOfLines = 0
            label.font = UIFont.systemFont(ofSize: 14)
            label.textColor = Theme.text
            label.text = "👤 " + UserFacts.display(p)
            let box = UIView(frame: CGRect(x: 0, y: 0, width: tableView.bounds.width, height: 10))
            label.translatesAutoresizingMaskIntoConstraints = false
            box.addSubview(label)
            NSLayoutConstraint.activate([
                label.topAnchor.constraint(equalTo: box.topAnchor, constant: 12),
                label.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -4),
                label.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 20),
                label.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -20)
            ])
            let size = box.systemLayoutSizeFitting(CGSize(width: tableView.bounds.width, height: 0),
                                                   withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
            box.frame.size.height = size.height
            tableView.tableHeaderView = box
        } else {
            tableView.tableHeaderView = nil
        }
        if store.facts.isEmpty {
            let label = UILabel()
            label.text = WriterService.shared.isReady
                ? "Noch nichts gemerkt.\nErzähl einfach von dir – wie es dir geht, was du erlebt hast, was ansteht.\nDas Schreib-Modell fasst es hier kurz zusammen."
                : "Noch nichts gemerkt.\nErinnerungen schreibt das Schreib-Modell. Lade es in den Einstellungen."
            label.numberOfLines = 0
            label.textAlignment = .center
            label.textColor = Theme.secondary
            tableView.backgroundView = label
        } else {
            tableView.backgroundView = nil
        }
    }

    private func factIndex(_ ip: IndexPath) -> Int { return groups[ip.section].1[ip.row] }

    private func editor(title: String, text: String, category: String, save: @escaping (String, String) -> Void) {
        let alert = UIAlertController(title: title, message: "Kurz in der dritten Person, z. B. „User mag keine Pilze“.", preferredStyle: .alert)
        alert.addTextField { f in
            f.text = text.isEmpty ? "User " : text
            f.keyboardAppearance = .dark
            f.autocapitalizationType = .sentences
        }
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel, handler: nil))
        alert.addAction(UIAlertAction(title: "Weiter", style: .default) { [weak self, weak alert] _ in
            let v = (alert?.textFields?[0].text ?? "").trimmingCharacters(in: .whitespaces)
            guard v.count > 5 else { return }
            let pick = UIAlertController(title: "Kategorie", message: nil, preferredStyle: .alert)
            for c in UserFacts.categories {
                let mark = c == category ? "✓ " : ""
                pick.addAction(UIAlertAction(title: mark + (UserFacts.icons[c] ?? "") + " " + c, style: .default) { _ in save(v, c) })
            }
            pick.addAction(UIAlertAction(title: "Abbrechen", style: .cancel, handler: nil))
            self?.present(pick, animated: true, completion: nil)
        })
        present(alert, animated: true, completion: nil)
    }

    private func embedFact(at index: Int) {
        guard MeaningService.shared.isReady, store.facts.indices.contains(index) else { return }
        let text = store.facts[index].value
        MeaningService.shared.embed([text]) { [weak self] vectors in
            guard let self = self, let v = vectors.first ?? nil, self.store.facts.indices.contains(index),
                  self.store.facts[index].value == text else { return }
            self.store.setVector(v, at: index)
        }
    }

    @objc private func addFact() {
        editor(title: "Neue Erinnerung", text: "", category: "Über mich") { [weak self] text, category in
            guard let self = self else { return }
            self.store.add(category: category, text: text, eventDate: nil, hasTime: false, vector: nil, reason: "von dir hinzugefügt")
            self.store.learnTaught(category: category, text: text)
            self.embedFact(at: self.store.facts.count - 1)
            self.reload()
        }
    }

    override func numberOfSections(in tableView: UITableView) -> Int {
        return groups.count
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        let c = groups[section].0
        return (UserFacts.icons[c] ?? "•") + " " + c
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return groups[section].1.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        Theme.style(cell)
        let f = store.facts[factIndex(indexPath)]
        cell.textLabel?.numberOfLines = 0
        cell.textLabel?.text = UserFacts.display(f.value)
        var parts: [String] = []
        if let d = f.dateLabel { parts.append("📅 " + d) }
        parts.append("notiert " + ChatDates.header(f.date))
        if let m = f.merged, m > 0 { parts.append("\(m + 1)× erzählt") }
        if let r = f.reason { parts.append(r) }
        cell.detailTextLabel?.numberOfLines = 0
        cell.detailTextLabel?.text = parts.joined(separator: " · ")
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let index = factIndex(indexPath)
        let f = store.facts[index]
        editor(title: "Erinnerung bearbeiten", text: f.value, category: f.category) { [weak self] text, category in
            self?.store.edit(at: index, text: text, category: category)
            self?.embedFact(at: index)
            self?.reload()
        }
    }

    override func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle,
                            forRowAt indexPath: IndexPath) {
        guard editingStyle == .delete else { return }
        store.remove(at: factIndex(indexPath))
        reload()
    }
}
