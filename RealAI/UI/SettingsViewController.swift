import UIKit

final class SettingsViewController: UITableViewController, UIDocumentPickerDelegate {

    private let speech = SpeechManager.shared
    private let meaning = MeaningService.shared

    private enum Section: Int, CaseIterable {
        case model, voice, chat, data, info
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
        NotificationCenter.default.addObserver(self, selector: #selector(modelChanged), name: MeaningService.didChange, object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func modelChanged() {
        UIView.performWithoutAnimation {
            tableView.reloadSections(IndexSet(integer: Section.model.rawValue), with: .none)
        }
    }

    private func typingName(_ v: Int) -> String {
        switch v {
        case 0: return "Aus"
        case 1: return "Schnell"
        case 3: return "Langsam"
        default: return "Normal"
        }
    }

    private var modelStatusText: String {
        switch meaning.status {
        case .notInBuild: return "Nicht im Build"
        case .notDownloaded: return "Laden (\(MeaningService.approxSize))"
        case .downloading(let p): return "Lädt … \(Int(p * 100)) %"
        case .importing: return "Wird importiert …"
        case .indexing(let a, let b): return "Liest ein … \(a)/\(b)"
        case .ready: return "Bereit"
        case .failed: return "Fehler – tippen"
        }
    }

    // MARK: Table

    override func numberOfSections(in tableView: UITableView) -> Int {
        return Section.allCases.count
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section(rawValue: section)! {
        case .model: return 4
        case .voice: return 2
        case .chat: return 1
        case .data: return 4
        case .info: return 1
        }
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch Section(rawValue: section)! {
        case .model: return "Bedeutungs-Modell"
        case .voice: return "Vorlesen"
        case .chat: return "Chat"
        case .data: return "Daten"
        case .info: return "Info"
        }
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        switch Section(rawValue: section)! {
        case .model:
            switch meaning.status {
            case .notInBuild:
                return "Dieser Build enthält llama.cpp nicht. Real AI vergleicht dann nur Wörter."
            case .failed(let e):
                return e
            default:
                return "Das Bedeutungs-Modell (\(MeaningService.modelDescription)) schreibt keinen Text. Es erkennt, was ein Satz bedeutet, " +
                       "auch bei ganz anderer Wortwahl. Damit lernt Real AI aus deinen Antworten, 👍/👎 und Reaktionen, welcher Satz in welche Situation passt. " +
                       "Was dabei passiert, siehst du im Tab 💭 Gedanken.\n\n" +
                       "Die Datei „\(MeaningService.fileName)“ liegt in der Dateien-App unter „Real AI“ und lässt sich per AirDrop teilen und hier importieren."
            }
        case .voice:
            return "Benutzt die deutsche iOS-Systemstimme."
        default:
            return nil
        }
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
        case .model:
            switch indexPath.row {
            case 0:
                cell.textLabel?.text = "Bedeutung verstehen"
                let sw = UISwitch()
                sw.isOn = Settings.llmEnabled
                sw.isEnabled = MeaningModel.isAvailable
                sw.addTarget(self, action: #selector(modelSwitchChanged(_:)), for: .valueChanged)
                cell.accessoryView = sw
                cell.selectionStyle = .none
            case 1:
                cell.textLabel?.text = "Modell"
                cell.detailTextLabel?.text = modelStatusText
                cell.accessoryType = .disclosureIndicator
            case 2:
                cell.textLabel?.text = "Modell importieren (Dateien)"
                cell.textLabel?.textColor = Theme.accent
            default:
                cell.textLabel?.text = "Modell teilen (AirDrop, Dateien)"
                cell.textLabel?.textColor = meaning.modelURL != nil ? Theme.accent : Theme.secondary
            }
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
            cell.textLabel?.text = ["Gedächtnis löschen", "Erinnerungen über dich löschen", "Gedanken und Erfahrungen löschen", "Chatverlauf löschen"][indexPath.row]
            cell.textLabel?.textColor = Theme.destructive
        case .info:
            cell.textLabel?.numberOfLines = 0
            cell.textLabel?.font = UIFont.systemFont(ofSize: 13)
            cell.textLabel?.textColor = Theme.secondary
            cell.textLabel?.text =
                "Real AI antwortet nur mit Sätzen und Bildern, die du ihr gegeben hast, und lernt aus deinem Feedback. " +
                "Alles bleibt auf diesem Gerät (Ordner „Real AI“ in der Dateien-App).\n\n" +
                "Bedeutungs-Modell: multilingual-e5-small (MIT-Lizenz), läuft über llama.cpp. " +
                "Idee und ursprüngliche Logik: „Real AI (text)“ von Oblivionburn."
            cell.selectionStyle = .none
        }
        return cell
    }

    @objc private func speechSwitchChanged(_ sender: UISwitch) {
        Settings.speechEnabled = sender.isOn
        if !sender.isOn { speech.stop() }
    }

    @objc private func modelSwitchChanged(_ sender: UISwitch) {
        Settings.llmEnabled = sender.isOn
        if sender.isOn { meaning.indexAll() }
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch Section(rawValue: indexPath.section)! {
        case .model:
            switch indexPath.row {
            case 1: modelTapped()
            case 2: importModel()
            case 3: shareModel(from: tableView.cellForRow(at: indexPath))
            default: break
            }
        case .voice:
            if indexPath.row == 1 { speech.speak("Hallo, ich bin Real AI. So klinge ich.") }
        case .chat:
            pickTypingSpeed()
        case .data:
            confirmClear(indexPath.row)
        case .info:
            break
        }
    }

    // MARK: Actions

    private func simpleAlert(_ title: String, _ message: String?) {
        let a = UIAlertController(title: title, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .cancel, handler: nil))
        present(a, animated: true, completion: nil)
    }

    private func modelTapped() {
        switch meaning.status {
        case .notInBuild:
            simpleAlert("Nicht verfügbar", "Dieser Build enthält kein Bedeutungs-Modell.")
        case .importing:
            simpleAlert("Import läuft", "Bitte warten, die Datei wird kopiert.")
        case .indexing:
            simpleAlert("Liest ein", "Deine gespeicherten Sätze werden gerade verstanden. Das passiert nur einmal.")
        case .notDownloaded:
            let a = UIAlertController(title: "Bedeutungs-Modell laden?",
                                      message: "Etwa \(MeaningService.approxSize) von Hugging Face. Der Download läuft auch weiter, wenn die App geschlossen ist.",
                                      preferredStyle: .alert)
            a.addAction(UIAlertAction(title: "Laden", style: .default) { [weak self] _ in self?.meaning.startDownload() })
            a.addAction(UIAlertAction(title: "Abbrechen", style: .cancel, handler: nil))
            present(a, animated: true, completion: nil)
        case .failed(let e):
            let a = UIAlertController(title: "Fehler", message: e, preferredStyle: .alert)
            if meaning.modelURL == nil {
                a.addAction(UIAlertAction(title: "Erneut laden", style: .default) { [weak self] _ in self?.meaning.startDownload() })
            } else {
                a.addAction(UIAlertAction(title: "Nochmal versuchen", style: .default) { [weak self] _ in self?.meaning.retry() })
                a.addAction(UIAlertAction(title: "Modell löschen", style: .destructive) { [weak self] _ in self?.meaning.deleteModel() })
            }
            a.addAction(UIAlertAction(title: "Schließen", style: .cancel, handler: nil))
            present(a, animated: true, completion: nil)
        case .downloading:
            let a = UIAlertController(title: "Download pausieren?", message: "Er kann später fortgesetzt werden.", preferredStyle: .alert)
            a.addAction(UIAlertAction(title: "Pausieren", style: .destructive) { [weak self] _ in self?.meaning.cancelDownload() })
            a.addAction(UIAlertAction(title: "Weiter laden", style: .cancel, handler: nil))
            present(a, animated: true, completion: nil)
        case .ready:
            let cov = SemanticMemory.shared.coverage
            let a = UIAlertController(title: "Bedeutungs-Modell", message: "Installiert. \(cov.have)/\(cov.total) Sätze verstanden.", preferredStyle: .alert)
            a.addAction(UIAlertAction(title: "Modell löschen", style: .destructive) { [weak self] _ in self?.meaning.deleteModel() })
            a.addAction(UIAlertAction(title: "OK", style: .cancel, handler: nil))
            present(a, animated: true, completion: nil)
        }
    }

    private func importModel() {
        guard MeaningModel.isAvailable else {
            simpleAlert("Nicht verfügbar", "Dieser Build enthält kein Bedeutungs-Modell.")
            return
        }
        let picker = UIDocumentPickerViewController(documentTypes: ["de.realai.gguf", "public.data"], in: .import)
        picker.delegate = self
        present(picker, animated: true, completion: nil)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        if let url = urls.first { meaning.importModel(from: url) }
    }

    private func shareModel(from cell: UIView?) {
        guard !meaning.shareURLs.isEmpty else {
            simpleAlert("Kein Modell", "Lade oder importiere zuerst das Modell.")
            return
        }
        let sheet = UIActivityViewController(activityItems: meaning.shareURLs, applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = cell ?? view
        sheet.popoverPresentationController?.sourceRect = (cell ?? view).bounds
        present(sheet, animated: true, completion: nil)
    }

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

    private func confirmClear(_ row: Int) {
        let titles = ["Gedächtnis löschen?", "Erinnerungen über dich löschen?", "Gedanken und Erfahrungen löschen?", "Chatverlauf löschen?"]
        let messages = ["Alle gespeicherten Sätze, Bilder und Gelerntes gehen verloren.",
                        "Alles, was sich die KI über dich gemerkt hat, wird gelöscht.",
                        "Alles, was die KI aus deinem Feedback gelernt hat, und ihre Gedankengänge werden gelöscht. Die Sätze bleiben.",
                        "Gedächtnis und Erinnerungen bleiben erhalten."]
        let alert = UIAlertController(title: titles[row], message: messages[row], preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Löschen", style: .destructive) { _ in
            switch row {
            case 0:
                SentenceStore.shared.removeAll()
                SemanticMemory.shared.removeAll()
            case 1: UserFacts.shared.removeAll()
            case 2: SemanticMemory.shared.removeAll()
            default: ChatLog.shared.clear()
            }
        })
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel, handler: nil))
        present(alert, animated: true, completion: nil)
    }
}
