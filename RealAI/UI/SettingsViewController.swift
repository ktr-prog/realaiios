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
        NotificationCenter.default.addObserver(self, selector: #selector(speechChanged),
                                               name: SpeechManager.didChange, object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func speechChanged() {
        tableView.reloadData()
    }

    private func typingName(_ v: Int) -> String {
        switch v {
        case 0: return "Aus"
        case 1: return "Schnell"
        case 3: return "Langsam"
        default: return "Normal"
        }
    }

    private func statusText() -> String {
        switch speech.status {
        case .notInstalled: return "Nicht geladen"
        case .downloading(let p): return "Lädt … \(Int(p * 100)) %"
        case .ready: return "Supertonic 3 bereit"
        case .unavailable: return "Systemstimme (Rückfall)"
        }
    }

    // MARK: Table

    override func numberOfSections(in tableView: UITableView) -> Int {
        return Section.allCases.count
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section(rawValue: section)! {
        case .voice: return 4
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
        switch speech.status {
        case .unavailable(let reason): return reason
        case .notInstalled: return "Das Sprachmodell (mehrere hundert MB) wird einmalig geladen. Bitte im WLAN und mit geöffneter App."
        case .downloading: return "App bitte geöffnet lassen, bis der Download fertig ist."
        case .ready: return "Läuft komplett auf dem Gerät. Beim ersten Vorlesen dauert das Laden einige Sekunden."
        }
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
        switch Section(rawValue: indexPath.section)! {
        case .voice:
            switch indexPath.row {
            case 0:
                cell.textLabel?.text = "Antworten vorlesen"
                let sw = UISwitch()
                sw.isOn = Settings.speechEnabled
                sw.addTarget(self, action: #selector(speechSwitchChanged(_:)), for: .valueChanged)
                cell.accessoryView = sw
                cell.selectionStyle = .none
            case 1:
                cell.textLabel?.text = "Stimme"
                cell.detailTextLabel?.text = SupertonicFiles.voiceName(Settings.voiceID)
                cell.accessoryType = .disclosureIndicator
            case 2:
                cell.textLabel?.text = "Sprachmodell"
                cell.detailTextLabel?.text = statusText()
                cell.accessoryType = .disclosureIndicator
            default:
                cell.textLabel?.text = "Stimme testen"
                cell.textLabel?.textColor = view.tintColor
            }
        case .chat:
            cell.textLabel?.text = "Tipp-Verzögerung"
            cell.detailTextLabel?.text = typingName(Settings.typingSpeed)
            cell.accessoryType = .disclosureIndicator
        case .data:
            cell.textLabel?.text = indexPath.row == 0 ? "Gedächtnis löschen" : "Chatverlauf löschen"
            cell.textLabel?.textColor = .red
        case .info:
            cell.textLabel?.numberOfLines = 0
            cell.textLabel?.font = UIFont.systemFont(ofSize: 13)
            cell.textLabel?.text =
                "Alle Antworten stammen von einer KI, die nur Sätze benutzt, die du ihr geschrieben hast. " +
                "Die Sprachausgabe ist maschinell erzeugt (Supertonic 3, Open-Weight-Modell, OpenRAIL-M-Lizenz; " +
                "ohne Modell: iOS-Systemstimme). Gedächtnis und Chat liegen als brain.json und chat.json im " +
                "Ordner „Real AI“ der Dateien-App.\n\nIdee und ursprüngliche Logik: „Real AI (text)“ von Oblivionburn."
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
            switch indexPath.row {
            case 1: pickVoice()
            case 2: modelRowTapped()
            case 3: speech.speak("Hallo, ich bin Real AI. So klinge ich.")
            default: break
            }
        case .chat:
            pickTypingSpeed()
        case .data:
            if indexPath.row == 0 { confirmClearMemory() } else { confirmClearChat() }
        case .info:
            break
        }
    }

    // MARK: Actions

    private func pickVoice() {
        let alert = UIAlertController(title: "Stimme", message: "Eine neue Stimme lädt nur eine kleine Datei nach.", preferredStyle: .alert)
        for v in SupertonicFiles.voices {
            let mark = (v.id == Settings.voiceID) ? "✓ " : ""
            alert.addAction(UIAlertAction(title: "\(mark)\(v.name)", style: .default) { [weak self] _ in
                self?.speech.selectVoice(v.id)
                self?.tableView.reloadData()
            })
        }
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel, handler: nil))
        present(alert, animated: true, completion: nil)
    }

    private func modelRowTapped() {
        switch speech.status {
        case .downloading:
            let alert = UIAlertController(title: "Download abbrechen?", message: nil, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Abbrechen", style: .destructive) { [weak self] _ in self?.speech.cancelDownload() })
            alert.addAction(UIAlertAction(title: "Weiter laden", style: .cancel, handler: nil))
            present(alert, animated: true, completion: nil)
        case .notInstalled:
            askDownload()
        case .ready:
            let alert = UIAlertController(title: "Supertonic 3", message: "Das Sprachmodell ist installiert.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Modell löschen", style: .destructive) { [weak self] _ in self?.speech.deleteModel() })
            alert.addAction(UIAlertAction(title: "OK", style: .cancel, handler: nil))
            present(alert, animated: true, completion: nil)
        case .unavailable(let reason):
            if speech.canDownload {
                let alert = UIAlertController(title: "Supertonic nicht verfügbar", message: reason, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "Neu laden", style: .default) { [weak self] _ in
                    self?.speech.deleteModel()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self?.speech.startDownload() }
                })
                alert.addAction(UIAlertAction(title: "Schließen", style: .cancel, handler: nil))
                present(alert, animated: true, completion: nil)
            } else {
                let alert = UIAlertController(title: "Systemstimme", message: reason, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "OK", style: .cancel, handler: nil))
                present(alert, animated: true, completion: nil)
            }
        }
    }

    private func askDownload() {
        guard speech.canDownload else {
            let alert = UIAlertController(title: "Nicht verfügbar",
                                          message: "Dieser Build enthält ONNX Runtime nicht – es wird die iOS-Systemstimme benutzt.",
                                          preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .cancel, handler: nil))
            present(alert, animated: true, completion: nil)
            return
        }
        let alert = UIAlertController(title: "Sprachmodell laden?",
                                      message: "Supertonic 3 (Deutsch) wird von Hugging Face geladen – mehrere hundert MB. Am besten im WLAN. " +
                                               "Die Sprachausgabe ist maschinell erzeugt (OpenRAIL-M-Lizenz).",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Laden", style: .default) { [weak self] _ in self?.speech.startDownload() })
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel, handler: nil))
        present(alert, animated: true, completion: nil)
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
