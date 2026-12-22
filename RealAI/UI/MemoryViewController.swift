import UIKit

/// Shows every remembered sentence with the rating it got as an AI reply. Tap = edit or delete, swipe = delete.
final class MemoryViewController: UITableViewController {

    private let store = SentenceStore.shared
    private var items: [Sentence] = []
    private let sortControl = UISegmentedControl(items: ["Beste", "Neueste", "Schlechteste"])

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
        sortControl.addTarget(self, action: #selector(sortChanged), for: .valueChanged)
        navigationItem.titleView = sortControl
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 64
        Theme.style(tableView)
    }

    override func tableView(_ tableView: UITableView, willDisplayHeaderView view: UIView, forSection section: Int) {
        Theme.styleHeaderFooter(view)
        (view as? UITableViewHeaderFooterView)?.backgroundView?.backgroundColor = Theme.background
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reload()
    }

    @objc private func sortChanged() {
        reload()
    }

    private func reload() {
        switch sortControl.selectedSegmentIndex {
        case 1:
            items = store.sentences.sorted { $0.created > $1.created }
        case 2:
            items = store.sentences.sorted { ($0.score, $1.created) < ($1.score, $0.created) }
        default:
            items = store.sentences.sorted { ($0.score, $0.created) > ($1.score, $1.created) }
        }
        tableView.reloadData()

        if items.isEmpty {
            let label = UILabel()
            label.text = "Noch nichts gespeichert.\nSchreib im Chat etwas."
            label.numberOfLines = 0
            label.textAlignment = .center
            label.textColor = Theme.secondary
            tableView.backgroundView = label
            tableView.separatorStyle = .none
        } else {
            tableView.backgroundView = nil
            tableView.separatorStyle = .singleLine
        }
    }

    // MARK: Table

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return items.count
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        return items.isEmpty ? nil : "\(items.count) Sätze gespeichert"
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        let s = items[indexPath.row]
        Theme.style(cell)
        cell.textLabel?.numberOfLines = 0
        cell.textLabel?.text = s.text
        cell.detailTextLabel?.numberOfLines = 0
        let sign = s.score > 0 ? "+" : ""
        var detail = "Bewertung \(sign)\(s.score)  (👍 \(s.up)  👎 \(s.down))  ·  \(s.uses)× benutzt"
        if s.score <= Tuning.muteBelow {
            detail += "  ·  stummgeschaltet"
            cell.detailTextLabel?.textColor = Theme.destructive
        } else {
            cell.detailTextLabel?.textColor = Theme.secondary
        }
        cell.detailTextLabel?.text = detail
        cell.accessoryType = .disclosureIndicator
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let s = items[indexPath.row]
        let sheet = UIAlertController(title: nil, message: s.text, preferredStyle: .alert)
        sheet.addAction(UIAlertAction(title: "Bearbeiten", style: .default) { [weak self] _ in
            self?.editSentence(s)
        })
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
