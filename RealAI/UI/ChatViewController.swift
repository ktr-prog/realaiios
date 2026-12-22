import UIKit

final class ChatViewController: UIViewController, UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate {

    private let store = SentenceStore.shared
    private let log = ChatLog.shared
    private let engine = ChatEngine.shared
    private let speech = SpeechManager.shared

    private let tableView = UITableView(frame: .zero, style: .plain)
    private let inputBar = UIView()
    private let field = UITextField()
    private let sendButton = UIButton(type: .system)
    private var inputBottom: NSLayoutConstraint!

    private var typingVisible = false
    private var replyToken = 0

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Real AI"
        view.backgroundColor = Theme.background

        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "Einstellungen", style: .plain,
                                                           target: self, action: #selector(openSettings))
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Gedächtnis", style: .plain,
                                                            target: self, action: #selector(openMemory))
        navigationItem.backBarButtonItem = UIBarButtonItem(title: "Chat", style: .plain, target: nil, action: nil)

        setUpTable()
        setUpInputBar()

        NotificationCenter.default.addObserver(self, selector: #selector(refreshDates),
                                               name: UIApplication.willEnterForegroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillChange(_:)),
                                               name: UIResponder.keyboardWillChangeFrameNotification, object: nil)

        if log.messages.isEmpty {
            appendMessage(ChatMessage(kind: .note,
                                      text: "Schreib mir einfach. Jeder Satz, den du schickst, landet in meinem Gedächtnis, " +
                                            "und ich antworte mit Sätzen daraus. Bewerte meine Antworten mit 👍 oder 👎 – " +
                                            "so lerne ich, was passt und was nicht."))
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        tableView.reloadData()   // memory or settings may have changed
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        scrollToBottom(animated: false)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            self?.tableView.reloadData()
            self?.scrollToBottom(animated: false)
        }
    }

    // MARK: Layout

    private func setUpTable() {
        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.backgroundColor = Theme.background
        tableView.indicatorStyle = .white
        tableView.separatorStyle = .none
        tableView.allowsSelection = false
        tableView.keyboardDismissMode = .interactive
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 60
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(BubbleCell.self, forCellReuseIdentifier: BubbleCell.reuseID)
        tableView.register(TypingCell.self, forCellReuseIdentifier: TypingCell.reuseID)
        tableView.register(NoteCell.self, forCellReuseIdentifier: NoteCell.reuseID)
        view.addSubview(tableView)
    }

    private func setUpInputBar() {
        inputBar.translatesAutoresizingMaskIntoConstraints = false
        inputBar.backgroundColor = Theme.surface
        view.addSubview(inputBar)

        let line = UIView()
        line.translatesAutoresizingMaskIntoConstraints = false
        line.backgroundColor = Theme.separator
        inputBar.addSubview(line)

        field.translatesAutoresizingMaskIntoConstraints = false
        field.attributedPlaceholder = NSAttributedString(string: "Nachricht",
                                                         attributes: [.foregroundColor: Theme.secondary])
        field.borderStyle = .none
        field.backgroundColor = Theme.aiBubble
        field.keyboardAppearance = .dark
        field.tintColor = Theme.accent
        field.layer.cornerRadius = 18
        field.layer.borderWidth = 0.5
        field.layer.borderColor = Theme.separator.cgColor
        field.font = UIFont.systemFont(ofSize: 16)
        field.textColor = Theme.text
        field.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 14, height: 36))
        field.leftViewMode = .always
        field.rightView = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 36))
        field.rightViewMode = .always
        field.returnKeyType = .send
        field.autocapitalizationType = .sentences
        field.delegate = self
        inputBar.addSubview(field)

        sendButton.translatesAutoresizingMaskIntoConstraints = false
        sendButton.setTitle("Senden", for: .normal)
        sendButton.titleLabel?.font = UIFont.boldSystemFont(ofSize: 16)
        sendButton.addTarget(self, action: #selector(sendTapped), for: .touchUpInside)
        sendButton.setContentHuggingPriority(.required, for: .horizontal)
        inputBar.addSubview(sendButton)

        inputBottom = inputBar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)

        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: inputBar.topAnchor),

            inputBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            inputBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            inputBottom,

            line.topAnchor.constraint(equalTo: inputBar.topAnchor),
            line.leadingAnchor.constraint(equalTo: inputBar.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: inputBar.trailingAnchor),
            line.heightAnchor.constraint(equalToConstant: 0.5),

            field.topAnchor.constraint(equalTo: inputBar.topAnchor, constant: 8),
            field.bottomAnchor.constraint(equalTo: inputBar.bottomAnchor, constant: -8),
            field.heightAnchor.constraint(equalToConstant: 36),
            field.leadingAnchor.constraint(equalTo: inputBar.safeAreaLayoutGuide.leadingAnchor, constant: 10),
            field.trailingAnchor.constraint(equalTo: sendButton.leadingAnchor, constant: -8),

            sendButton.trailingAnchor.constraint(equalTo: inputBar.safeAreaLayoutGuide.trailingAnchor, constant: -12),
            sendButton.centerYAnchor.constraint(equalTo: field.centerYAnchor)
        ])
    }

    @objc private func refreshDates() {
        tableView.reloadData()   // "Heute" may have become "Gestern"
    }

    @objc private func keyboardWillChange(_ note: Notification) {
        guard let info = note.userInfo,
              let endFrame = (info[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue else { return }
        let duration = (info[UIResponder.keyboardAnimationDurationUserInfoKey] as? NSNumber)?.doubleValue ?? 0.25
        let curveRaw = (info[UIResponder.keyboardAnimationCurveUserInfoKey] as? NSNumber)?.uintValue ?? 7
        let local = view.convert(endFrame, from: nil)
        let overlap = max(0, view.bounds.maxY - local.minY)
        inputBottom.constant = -max(0, overlap - view.safeAreaInsets.bottom)
        UIView.animate(withDuration: duration, delay: 0,
                       options: [UIView.AnimationOptions(rawValue: curveRaw << 16), .beginFromCurrentState],
                       animations: {
                           self.view.layoutIfNeeded()
                       }, completion: { _ in
                           self.scrollToBottom(animated: false)
                       })
    }

    // MARK: Navigation

    @objc private func openSettings() {
        field.resignFirstResponder()
        navigationController?.pushViewController(SettingsViewController(), animated: true)
    }

    @objc private func openMemory() {
        field.resignFirstResponder()
        navigationController?.pushViewController(MemoryViewController(), animated: true)
    }

    // MARK: Table

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return log.messages.count + (typingVisible ? 1 : 0)
    }

    private var maxBubbleWidth: CGFloat {
        return min(520, tableView.bounds.width * 0.78)
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if indexPath.row >= log.messages.count {
            let cell = tableView.dequeueReusableCell(withIdentifier: TypingCell.reuseID, for: indexPath) as! TypingCell
            return cell
        }
        let m = log.messages[indexPath.row]
        if m.kind == .note {
            let cell = tableView.dequeueReusableCell(withIdentifier: NoteCell.reuseID, for: indexPath) as! NoteCell
            cell.configure(text: m.text)
            return cell
        }

        let cell = tableView.dequeueReusableCell(withIdentifier: BubbleCell.reuseID, for: indexPath) as! BubbleCell
        let isUser = (m.kind == .user)
        var votes: (up: Int, down: Int, mine: Int)?
        var caption: String?
        // Only the AI's sentences are rated: that is how it learns what fits and what doesn't.
        if !isUser, let sid = m.sentenceID {
            if let s = store.sentence(sid) {
                votes = (s.up, s.down, m.vote)
                if s.score <= Tuning.muteBelow { caption = "stummgeschaltet" }
            } else {
                caption = "aus dem Gedächtnis gelöscht"
            }
        }
        if let d = m.date {
            let t = ChatDates.time(d)
            caption = caption.map { "\(t) · \($0)" } ?? t
        }
        cell.configure(text: m.text, isUser: isUser, votes: votes, captionText: caption,
                       headerText: headerText(at: indexPath.row), maxBubbleWidth: maxBubbleWidth)

        let id = m.id
        cell.onUp = { [weak self] in self?.vote(messageID: id, value: 1) }
        cell.onDown = { [weak self] in self?.vote(messageID: id, value: -1) }
        if m.kind == .ai {
            let text = m.text
            cell.onTap = { [weak self] in self?.speech.speak(text) }
        }
        return cell
    }

    /// iMessage-style header ("Heute 23:45") on a new day or after a pause of 30+ minutes.
    private func headerText(at row: Int) -> String? {
        guard let d = log.messages[row].date else { return nil }
        var i = row - 1
        while i >= 0 {
            let p = log.messages[i]
            if p.kind != .note, let pd = p.date {
                if Calendar.current.isDate(pd, inSameDayAs: d) && d.timeIntervalSince(pd) < 30 * 60 { return nil }
                break
            }
            i -= 1
        }
        return ChatDates.header(d)
    }

    func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        if let typing = cell as? TypingCell { typing.startAnimating() }
    }

    private func scrollToBottom(animated: Bool) {
        let n = tableView.numberOfRows(inSection: 0)
        guard n > 0 else { return }
        tableView.scrollToRow(at: IndexPath(row: n - 1, section: 0), at: .bottom, animated: animated)
    }

    private func appendMessage(_ m: ChatMessage) {
        log.append(m)
        let ip = IndexPath(row: log.messages.count - 1, section: 0)
        tableView.insertRows(at: [ip], with: .fade)
        scrollToBottom(animated: true)
    }

    private func setTyping(_ on: Bool) {
        guard on != typingVisible else { return }
        let ip = IndexPath(row: log.messages.count, section: 0)
        typingVisible = on
        if on { tableView.insertRows(at: [ip], with: .fade) } else { tableView.deleteRows(at: [ip], with: .fade) }
        if on { scrollToBottom(animated: true) }
    }

    // MARK: Sending

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        sendTapped()
        return false
    }

    @objc private func sendTapped() {
        let text = (field.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        field.text = ""

        cancelPendingReply()
        speech.stop()

        // The AI sentence the user is answering (if the last real bubble is an AI one)
        var lastAI: String?
        if let last = log.messages.last(where: { $0.kind != .note }), last.kind == .ai {
            lastAI = last.sentenceID
        }

        var context: [String] = []
        for seg in engine.learn(from: text, afterAI: lastAI) {
            appendMessage(ChatMessage(kind: .user, text: seg.text, sentenceID: seg.sentence?.id))
            if let id = seg.sentence?.id { context.append(id) }
        }
        scheduleReply(query: text, context: context)
    }

    // MARK: Replying (with typing delay)

    /// Sentences visible in the last bubbles: the AI must not echo them right back.
    private func recentSentenceIDs() -> Set<String> {
        return Set(log.messages.suffix(10).compactMap { $0.sentenceID })
    }

    private func cancelPendingReply() {
        replyToken += 1
        setTyping(false)
    }

    private func typingDuration(for text: String) -> TimeInterval {
        let factor: Double
        switch Settings.typingSpeed {
        case 0: return 0
        case 1: factor = 0.5
        case 3: factor = 1.6
        default: factor = 1.0
        }
        let base = 0.6 + Double(text.count) * 0.055
        return min(6.0, max(0.5, base * factor * Double.random(in: 0.85...1.2)))
    }

    private func readingDelay() -> TimeInterval {
        return Settings.typingSpeed == 0 ? 0 : Double.random(in: 0.5...1.2)
    }

    private func scheduleReply(query: String, context: [String]) {
        let token = replyToken
        DispatchQueue.main.asyncAfter(deadline: .now() + readingDelay()) { [weak self] in
            guard let self = self, token == self.replyToken else { return }
            guard self.store.sentences.isEmpty == false, self.engine.hasUsableSentences else {
                self.appendNote(self.store.sentences.isEmpty
                    ? "Ich kenne noch keine Sätze. Schreib mir etwas, dann lerne ich daraus."
                    : "Alle gespeicherten Sätze sind stummgeschaltet. Schreib mir neue Sätze oder bewerte alte im Gedächtnis.")
                return
            }
            let avoid = self.recentSentenceIDs()
            guard let first = self.engine.pickReply(query: query, contextIDs: context, avoid: avoid) else {
                self.appendNote("Mir fehlen noch genug Sätze für eine Antwort. Schreib mir mehr.")
                return
            }
            self.showReply(first, context: context, token: token) { [weak self] in
                guard let self = self else { return }
                // sometimes a second sentence, but only one that was learned as a follow-up
                if Double.random(in: 0..<1) < 0.25,
                   let second = self.engine.pickFollowUp(after: first, avoid: self.recentSentenceIDs()) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + self.readingDelay() * 0.6) { [weak self] in
                        guard let self = self, token == self.replyToken else { return }
                        self.showReply(second, context: [first.id], token: token, completion: nil)
                    }
                }
            }
        }
    }

    /// Shows the typing indicator, waits, then posts the sentence as an AI bubble.
    private func showReply(_ sentence: Sentence, context: [String], token: Int, completion: (() -> Void)?) {
        let duration = typingDuration(for: sentence.text)
        if duration > 0 { setTyping(true) }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self = self, token == self.replyToken else { return }
            self.setTyping(false)
            self.appendMessage(ChatMessage(kind: .ai, text: sentence.text, sentenceID: sentence.id, contextIDs: context))
            if Settings.speechEnabled { self.speech.speak(sentence.text) }
            completion?()
        }
    }

    private func appendNote(_ text: String) {
        appendMessage(ChatMessage(kind: .note, text: text))
    }

    // MARK: Voting

    private func vote(messageID: String, value: Int) {
        guard let index = log.index(of: messageID) else { return }
        var m = log.messages[index]
        guard m.kind == .ai, let sid = m.sentenceID, store.sentence(sid) != nil else { return }
        let new = (m.vote == value) ? 0 : value
        engine.applyVote(sentenceID: sid, old: m.vote, new: new, contextIDs: m.contextIDs, isAI: m.kind == .ai)
        m.vote = new
        log.update(m)

        // every bubble that shows this sentence has new counts
        var rows: [IndexPath] = []
        for (i, other) in log.messages.enumerated() where other.sentenceID == sid && other.kind == .ai {
            rows.append(IndexPath(row: i, section: 0))
        }
        UIView.performWithoutAnimation {
            tableView.reloadRows(at: rows, with: .none)
        }
    }
}
