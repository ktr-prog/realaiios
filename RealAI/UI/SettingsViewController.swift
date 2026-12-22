import UIKit

final class SettingsViewController: UITableViewController {

    private let speech = SpeechManager.shared

    private enum Section: Int, CaseIterable {
        case voice, chat, data, info
    }

    init() {
        super.init(style: .grouped)
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Einstellungen"
        Theme.style(tableView)
    }

    private func typingName(_ v: Int) -> String {
        switch v {
        case 0: return "Aus"
        case 1: return "Schnell"
        case 3: return "Langsam"
        default: return "Normal"
        }
    }

    // MARK: Table

    override func numberOfSections(in tableView: UITableView) -> Int {
        return Section.allCases.count
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section(rawValue: section)! {
        case .voice: return 2
        case .chat: return 1
        case .data: return 2
        case .info: return 1
        }
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch Section(rawValue: section)! {
        case .voice: return "Sprachausgabe (Deutsch)"
        case .chat: return "Chat"
        case .data: return "Daten"
        case .info: return "Info"
        }
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        guard Section(rawValue: section)! == .voice else { return nil }
        return "Benutzt die deutsche iOS-Systemstimme. Weitere Stimmen: iOS-Einstellungen › Bedienungshilfen › Gesprochene Inhalte › Stimmen."
    }

    override func tableView(_ tableView: UITableView, willDisplayHeaderView view: UIView, forSection section: Int) {
        Theme.styleHeaderFooter(view)
    }

    override func tableView(_ tableView: UITableView, willDisplayFooterView view: UIView, forSection section: Int) {
        Theme.styleHeaderFooter(view)
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
        Theme.style(cell)
        switch Section(rawValue: indexPath.section)! {
        case .voice:
            if indexPath.row == 0 {
                cell.textLabel?.text = "Antworten vorlesen"
                let sw = UISwitch()
                sw.isOn = Settings.speechEnabled
                sw.addTarget(self, action: #selector(speechSwitchChanged(_:)), for: .valueChanged)
                cell.accessoryView = sw
                cell.selectionStyle = .none
            } else {
                cell.textLabel?.text = "Stimme testen"
                cell.textLabel?.textColor = Theme.accent
            }
        case .chat:
            cell.textLabel?.text = "Tipp-Verzögerung"
            cell.detailTextLabel?.text = typingName(Settings.typingSpeed)
            cell.accessoryType = .disclosureIndicator
        case .data:
            cell.textLabel?.text = indexPath.row == 0 ? "Gedächtnis löschen" : "Chatverlauf löschen"
            cell.textLabel?.textColor = Theme.destructive
        case .info:
            cell.textLabel?.numberOfLines = 0
            cell.textLabel?.font = UIFont.systemFont(ofSize: 13)
            cell.textLabel?.textColor = Theme.secondary
            cell.textLabel?.text =
                "Alle Antworten stammen von einer KI, die nur Sätze benutzt, die du ihr geschrieben hast. " +
                "Gedächtnis und Chat liegen als brain.json und chat.json im Ordner „Real AI“ der Dateien-App.\n\n" +
                "Idee und ursprüngliche Logik: „Real AI (text)“ von Oblivionburn."
            cell.selectionStyle = .none
        }
        return cell
    }

    @objc private func speechSwitchChanged(_ sender: UISwitch) {
        Settings.speechEnabled = sender.isOn
        if !sender.isOn { speech.stop() }
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch Section(rawValue: indexPath.section)! {
        case .voice:
            if indexPath.row == 1 { speech.speak("Hallo, ich bin Real AI. So klinge ich.") }
        case .chat:
            pickTypingSpeed()
        case .data:
            if indexPath.row == 0 { confirmClearMemory() } else { confirmClearChat() }
        case .info:
            break
        }
    }

    // MARK: Actions

    private func pickTypingSpeed() {
        let alert = UIAlertController(title: "Tipp-Verzögerung", message: "Wie lange die KI „tippt“, bevor die Antwort erscheint.", preferredStyle: .alert)
        for v in [0, 1, 2, 3] {
            let mark = (v == Settings.typingSpeed) ? "✓ " : ""
            alert.addAction(UIAlertAction(title: "\(mark)\(typingName(v))", style: .default) { [weak self] _ in
                Settings.typingSpeed = v
                self?.tableView.reloadData()
            })
        }
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel, handler: nil))
        present(alert, animated: true, completion: nil)
    }

    private func confirmClearMemory() {
        let alert = UIAlertController(title: "Gedächtnis löschen?",
                                      message: "Alle gespeicherten Sätze und Bewertungen gehen verloren.", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Löschen", style: .destructive) { _ in
            SentenceStore.shared.removeAll()
            ChatEngine.shared.resetRecent()
        })
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel, handler: nil))
        present(alert, animated: true, completion: nil)
    }

    private func confirmClearChat() {
        let alert = UIAlertController(title: "Chatverlauf löschen?",
                                      message: "Das Gedächtnis bleibt erhalten.", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Löschen", style: .destructive) { _ in
            ChatLog.shared.clear()
        })
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel, handler: nil))
        present(alert, animated: true, completion: nil)
    }
}
