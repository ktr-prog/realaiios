import UIKit

final class SettingsViewController: UITableViewController, UIDocumentPickerDelegate {

    private let speech = SpeechManager.shared
    private let llm = LLMService.shared

    private enum Section: Int, CaseIterable {
        case model, persona, voice, chat, data, info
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
        NotificationCenter.default.addObserver(self, selector: #selector(llmChanged), name: LLMService.didChange, object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func llmChanged() {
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
        switch llm.status {
        case .notInBuild: return "Nicht im Build"
        case .notDownloaded: return "Laden (\(LLMService.approxSize))"
        case .importing: return "Wird importiert …"
        case .preparing(let p): return "Wird vorbereitet … \(Int(p * 100)) %"
        case .downloading(let p): return "Lädt … \(Int(p * 100)) %"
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
        case .persona: return 2
        case .voice: return 2
        case .chat: return 1
        case .data: return 4
        case .info: return 1
        }
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch Section(rawValue: section)! {
        case .model: return "Sprachmodell (\(LLMService.modelDescription))"
        case .persona: return "Figur"
        case .voice: return "Vorlesen"
        case .chat: return "Chat"
        case .data: return "Daten"
        case .info: return "Info"
        }
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        switch Section(rawValue: section)! {
        case .model:
            switch llm.status {
            case .notInBuild:
                return "Dieser Build enthält llama.cpp nicht (der Bau für iOS 12 ist gescheitert). Die KI antwortet mit deinen eigenen Sätzen."
            case .failed(let e):
                return e
            case .ready where llm.isBigModel:
                return "Installiert ist noch das große Gemma 4 – auf älteren iPhones sehr langsam. Tippe auf das Modell, um zu \(LLMService.modelDescription) (\(LLMService.approxSize)) zu wechseln."
            default:
                return "Mit Modell schreibt \(Persona.name) eigene Antworten, komplett auf dem Gerät. Ohne Modell antwortet die Satz-KI mit deinen Sätzen.\n\n" +
                       "Die Datei „\(LLMService.fileName)“ liegt in der Dateien-App unter „Auf meinem iPhone › Real AI“. Du kannst sie kopieren, " +
                       "per AirDrop an ein anderes Gerät schicken („Modell teilen“) und dort über „Modell importieren“ oder „Öffnen in Real AI“ einspielen – ganz ohne Internet. " +
                       "Der Download läuft auch weiter, wenn die App geschlossen ist."
            }
        case .persona:
            return "Der Name kostet keine Leistung. Ein längerer Prompt verlängert nur das erste Einlesen."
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
            if indexPath.row == 0 {
                cell.textLabel?.text = "Zum Chatten nutzen"
                let sw = UISwitch()
                sw.isOn = Settings.llmEnabled
                sw.isEnabled = LlamaEngine.isAvailable
                sw.addTarget(self, action: #selector(llmSwitchChanged(_:)), for: .valueChanged)
                cell.accessoryView = sw
                cell.selectionStyle = .none
            } else if indexPath.row == 1 {
                cell.textLabel?.text = LLMService.displayName
                cell.detailTextLabel?.text = modelStatusText
                cell.accessoryType = .disclosureIndicator
            } else if indexPath.row == 2 {
                cell.textLabel?.text = "Modell importieren (Dateien)"
                cell.textLabel?.textColor = Theme.accent
            } else {
                cell.textLabel?.text = "Modell teilen (AirDrop, Dateien)"
                cell.textLabel?.textColor = llm.isDownloaded ? Theme.accent : Theme.secondary
            }
        case .persona:
            if indexPath.row == 0 {
                cell.textLabel?.text = "Name"
                cell.detailTextLabel?.text = Persona.name
            } else {
                cell.textLabel?.text = "Prompt bearbeiten"
                cell.detailTextLabel?.text = Settings.customPrompt == nil ? "Standard" : "Eigener"
            }
            cell.accessoryType = .disclosureIndicator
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
            cell.textLabel?.text = ["Gedächtnis löschen", "Erinnerungen über dich löschen", "Lerngedächtnis von \(Persona.name) löschen", "Chatverlauf löschen"][indexPath.row]
            cell.textLabel?.textColor = Theme.destructive
        case .info:
            cell.textLabel?.numberOfLines = 0
            cell.textLabel?.font = UIFont.systemFont(ofSize: 13)
            cell.textLabel?.textColor = Theme.secondary
            cell.textLabel?.text =
                "\(Persona.name) ist eine KI. Antworten des Sprachmodells sind maschinell erzeugt und können falsch sein. " +
                "Alles bleibt auf diesem Gerät (Ordner „Real AI“ in der Dateien-App).\n\n" +
                "Modell: Gemma 3 270M von Google (Gemma-Lizenz), läuft über llama.cpp. \(Persona.name) lernt aus deinen Bewertungen und Reaktionen (Datei k-AI-lernen.json). " +
                "Idee und ursprüngliche Logik: „Real AI (text)“ von Oblivionburn."
            cell.selectionStyle = .none
        }
        return cell
    }

    @objc private func speechSwitchChanged(_ sender: UISwitch) {
        Settings.speechEnabled = sender.isOn
        if !sender.isOn { speech.stop() }
    }

    @objc private func llmSwitchChanged(_ sender: UISwitch) {
        Settings.llmEnabled = sender.isOn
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
        case .persona:
            if indexPath.row == 0 { editName() } else { navigationController?.pushViewController(PromptEditorViewController(), animated: true) }
        case .voice:
            if indexPath.row == 1 { speech.speak("Hallo, ich bin \(Persona.name). So klinge ich.") }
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
        switch llm.status {
        case .notInBuild:
            simpleAlert("Nicht verfügbar", "Dieser Build enthält kein Sprachmodell.")
        case .importing:
            simpleAlert("Import läuft", "Bitte warten, die Datei wird kopiert.")
        case .preparing:
            simpleAlert("Vorbereitung läuft", "k-AI wird einmalig für dein iPhone umgebaut. Bitte die App geöffnet lassen.")
        case .notDownloaded, .failed:
            let a = UIAlertController(title: "\(LLMService.displayName) laden?",
                                      message: "Etwa \(LLMService.approxSize) von Hugging Face. Am besten im WLAN, mit genug freiem Speicher. App bitte geöffnet lassen.",
                                      preferredStyle: .alert)
            a.addAction(UIAlertAction(title: "Laden", style: .default) { [weak self] _ in self?.llm.startDownload(fresh: true) })
            a.addAction(UIAlertAction(title: "Abbrechen", style: .cancel, handler: nil))
            present(a, animated: true, completion: nil)
        case .downloading:
            let a = UIAlertController(title: "Download pausieren?", message: "Er kann später fortgesetzt werden.", preferredStyle: .alert)
            a.addAction(UIAlertAction(title: "Pausieren", style: .destructive) { [weak self] _ in self?.llm.cancelDownload() })
            a.addAction(UIAlertAction(title: "Weiter laden", style: .cancel, handler: nil))
            present(a, animated: true, completion: nil)
        case .ready:
            let a = UIAlertController(title: LLMService.displayName, message: "Das Modell ist installiert.", preferredStyle: .alert)
            if llm.isBigModel {
                a.addAction(UIAlertAction(title: "Zu \(LLMService.modelDescription) wechseln (\(LLMService.approxSize))", style: .default) { [weak self] _ in
                    self?.llm.deleteModel()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self?.llm.startDownload(fresh: true) }
                })
            }
            a.addAction(UIAlertAction(title: "Modell löschen", style: .destructive) { [weak self] _ in self?.llm.deleteModel() })
            a.addAction(UIAlertAction(title: "OK", style: .cancel, handler: nil))
            present(a, animated: true, completion: nil)
        }
    }

    private func importModel() {
        guard LlamaEngine.isAvailable else {
            simpleAlert("Nicht verfügbar", "Dieser Build enthält kein Sprachmodell.")
            return
        }
        let picker = UIDocumentPickerViewController(documentTypes: ["de.realai.gguf", "de.realai.ple", "public.data"], in: .import)
        picker.delegate = self
        picker.allowsMultipleSelection = true
        present(picker, animated: true, completion: nil)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        // the model first, then its side file
        for url in urls.sorted(by: { $0.pathExtension.lowercased() == "gguf" && $1.pathExtension.lowercased() != "gguf" }) {
            llm.importModel(from: url)
        }
    }

    private func shareModel(from cell: UIView?) {
        guard let url = llm.modelURL else {
            simpleAlert("Kein Modell", "Lade oder importiere zuerst das Modell.")
            return
        }
        _ = url
        let sheet = UIActivityViewController(activityItems: llm.shareURLs, applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = cell ?? view
        sheet.popoverPresentationController?.sourceRect = (cell ?? view).bounds
        present(sheet, animated: true, completion: nil)
    }

    private func editName() {
        let a = UIAlertController(title: "Name", message: "Wie soll die KI heißen?", preferredStyle: .alert)
        a.addTextField { f in
            f.text = Persona.name
            f.keyboardAppearance = .dark
            f.clearButtonMode = .whileEditing
        }
        a.addAction(UIAlertAction(title: "Abbrechen", style: .cancel, handler: nil))
        a.addAction(UIAlertAction(title: "Sichern", style: .default) { [weak self, weak a] _ in
            let n = (a?.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            Settings.personaName = n.isEmpty ? "k-AI" : n
            LLMService.shared.resetConversation()
            self?.tableView.reloadData()
        })
        present(a, animated: true, completion: nil)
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
        let titles = ["Gedächtnis löschen?", "Erinnerungen über dich löschen?", "Lerngedächtnis löschen?", "Chatverlauf löschen?"]
        let messages = ["Alle gespeicherten Sätze, Bilder und Gelerntes gehen verloren.",
                        "Alles, was sich die KI über dich gemerkt hat, wird gelöscht.",
                        "Alle bewerteten Antworten von \(Persona.name) werden vergessen – sie fängt beim Lernen von vorn an.",
                        "Gedächtnis und Erinnerungen bleiben erhalten."]
        let alert = UIAlertController(title: titles[row], message: messages[row], preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Löschen", style: .destructive) { _ in
            switch row {
            case 0: SentenceStore.shared.removeAll()
            case 1: UserFacts.shared.removeAll()
            case 2: ExperienceStore.shared.removeAll()
            default:
                ChatLog.shared.clear()
                LLMService.shared.resetConversation()
            }
        })
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel, handler: nil))
        present(alert, animated: true, completion: nil)
    }
}
