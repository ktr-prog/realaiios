import UIKit

/// Edit the character's prompt. "{name}" stands for the configured name.
final class PromptEditorViewController: UIViewController {

    private let textView = UITextView()

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Prompt"
        view.backgroundColor = Theme.background
        navigationItem.rightBarButtonItems = [
            UIBarButtonItem(barButtonSystemItem: .save, target: self, action: #selector(save)),
            UIBarButtonItem(title: "Standard", style: .plain, target: self, action: #selector(reset))
        ]
        textView.translatesAutoresizingMaskIntoConstraints = false
        textView.backgroundColor = Theme.surface
        textView.textColor = Theme.text
        textView.tintColor = Theme.accent
        textView.font = UIFont.systemFont(ofSize: 14)
        textView.keyboardAppearance = .dark
        textView.autocorrectionType = .no
        textView.text = Persona.promptTemplate
        view.addSubview(textView)

        let hint = UILabel()
        hint.translatesAutoresizingMaskIntoConstraints = false
        hint.numberOfLines = 0
        hint.font = UIFont.systemFont(ofSize: 12)
        hint.textColor = Theme.secondary
        hint.text = "{name} wird durch den Namen ersetzt. Ein längerer Prompt macht nur das allererste Einlesen langsamer, danach bleibt er zwischengespeichert."
        view.addSubview(hint)

        NSLayoutConstraint.activate([
            hint.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            hint.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 14),
            hint.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -14),
            textView.topAnchor.constraint(equalTo: hint.bottomAnchor, constant: 8),
            textView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            textView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        ])
    }

    @objc private func save() {
        let t = textView.text.trimmingCharacters(in: .whitespacesAndNewlines)
        Settings.customPrompt = (t.isEmpty || t == Persona.defaultPrompt) ? nil : t
        LLMService.shared.resetConversation()
        navigationController?.popViewController(animated: true)
    }

    @objc private func reset() {
        textView.text = Persona.defaultPrompt
    }
}
