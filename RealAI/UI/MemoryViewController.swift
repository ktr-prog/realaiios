import UIKit

/// Everything the AI remembers. Tap = edit or delete, swipe = delete.
final class MemoryViewController: UITableViewController, UISearchResultsUpdating {

    private let store = SentenceStore.shared
    private var items: [Sentence] = []
    private let sortControl = UISegmentedControl(items: ["Neueste", "Älteste", "A–Z"])

    init() {
        super.init(style: .plain)
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Gedächtnis"
        sortControl.selectedSegmentIndex = 0
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Sortieren", style: .plain,
                                                            target: self, action: #selector(pickSort))
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 64
        Theme.style(tableView)
        let search = UISearchController(searchResultsController: nil)
        search.searchResultsUpdater = self
        search.obscuresBackgroundDuringPresentation = false
        search.searchBar.placeholder = "Im Gedächtnis suchen"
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

    @objc private func pickSort() {
        let sheet = UIAlertController(title: "Sortieren", message: nil, preferredStyle: .actionSheet)
        for (i, name) in ["Neueste zuerst", "Älteste zuerst", "A–Z"].enumerated() {
            let mark = sortControl.selectedSegmentIndex == i ? "✓ " : ""
            sheet.addAction(UIAlertAction(title: mark + name, style: .default) { [weak self] _ in
                self?.sortControl.selectedSegmentIndex = i
                self?.reload()
            })
        }
        sheet.addAction(UIAlertAction(title: "Abbrechen", style: .cancel, handler: nil))
        sheet.popoverPresentationController?.barButtonItem = parent?.navigationItem.rightBarButtonItem ?? navigationItem.rightBarButtonItem
        present(sheet, animated: true, completion: nil)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reload()
    }

    @objc private func reload() {
        // AI-written sentences only count once you rated them positively
        let q = TextTools.folded(query.trimmingCharacters(in: .whitespaces))
        let all = store.sentences.filter { $0.pending != true && (q.isEmpty || TextTools.folded($0.text).contains(q)) }
        switch sortControl.selectedSegmentIndex {
        case 1: items = all.sorted { $0.created < $1.created }
        case 2: items = all.sorted {
            if $0.isImage != $1.isImage { return !$0.isImage }
            return $0.text.localizedCaseInsensitiveCompare($1.text) == .orderedAscending
        }
        default: items = all.sorted { $0.created > $1.created }
        }
        tableView.reloadData()
        if items.isEmpty {
            let label = UILabel()
            label.text = "Noch nichts gespeichert.\nSchreib im Chat etwas."
            label.numberOfLines = 0
            label.textAlignment = .center
            label.textColor = Theme.secondary
            tableView.backgroundView = label
        } else {
            tableView.backgroundView = nil
        }
    }

    override func tableView(_ tableView: UITableView, willDisplayHeaderView view: UIView, forSection section: Int) {
        Theme.styleHeaderFooter(view)
        (view as? UITableViewHeaderFooterView)?.backgroundView?.backgroundColor = Theme.background
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return items.count
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        return items.isEmpty ? nil : "\(items.count) Einträge"
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        let s = items[indexPath.row]
        Theme.style(cell)
        cell.textLabel?.numberOfLines = 0
        if let name = s.image {
            cell.textLabel?.text = "📷 Bild"
            cell.imageView?.image = ImageStore.load(name)
            cell.imageView?.contentMode = .scaleAspectFill
        } else {
            cell.textLabel?.text = s.text
            // sentences the AI formulated itself are italic
            cell.textLabel?.font = s.byAI == true ? UIFont.italicSystemFont(ofSize: 17) : UIFont.systemFont(ofSize: 17)
        }
        var detail = "\(s.uses)× benutzt · 👍 \(s.up) 👎 \(s.down)"
        if s.byAI == true { detail = "✍️ selbst formuliert · " + detail }
        if let t = s.tone { detail += " · klingt \(t)" }
        cell.detailTextLabel?.text = detail
        cell.accessoryType = .disclosureIndicator
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let s = items[indexPath.row]
        let sheet = UIAlertController(title: nil, message: s.isImage ? "Bild" : s.text, preferredStyle: .alert)
        if !s.isImage {
            sheet.addAction(UIAlertAction(title: "Bearbeiten", style: .default) { [weak self] _ in self?.editSentence(s) })
        }
        sheet.addAction(UIAlertAction(title: "Löschen", style: .destructive) { [weak self] _ in
            self?.store.remove(s.id)
            self?.reload()
        })
        sheet.addAction(UIAlertAction(title: "Abbrechen", style: .cancel, handler: nil))
        present(sheet, animated: true, completion: nil)
    }

    private func editSentence(_ s: Sentence) {
        let alert = UIAlertController(title: "Satz bearbeiten", message: nil, preferredStyle: .alert)
        alert.addTextField { field in
            field.text = s.text
            field.keyboardAppearance = .dark
            field.autocapitalizationType = .sentences
            field.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel, handler: nil))
        alert.addAction(UIAlertAction(title: "Sichern", style: .default) { [weak self, weak alert] _ in
            guard let text = alert?.textFields?.first?.text else { return }
            self?.store.edit(s.id, text: text)
            self?.reload()
        })
        present(alert, animated: true, completion: nil)
    }

    override func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle,
                            forRowAt indexPath: IndexPath) {
        guard editingStyle == .delete else { return }
        store.remove(items[indexPath.row].id)
        reload()
    }
}
