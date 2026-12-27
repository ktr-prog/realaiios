import UIKit

/// "Gedanken": what the meaning model understood and why it chose each answer.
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
