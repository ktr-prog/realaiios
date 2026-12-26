import UIKit

final class ChatViewController: UIViewController, UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate,
                                UIImagePickerControllerDelegate, UINavigationControllerDelegate {

    private let store = SentenceStore.shared
    private let log = ChatLog.shared
    private let engine = ChatEngine.shared
    private let speech = SpeechManager.shared

    private let tableView = UITableView(frame: .zero, style: .plain)
    private let inputBar = UIView()
    private let field = UITextField()
    private let sendButton = UIButton(type: .system)
    private let photoButton = UIButton(type: .system)
    private let face = UIImageView(image: UIImage(named: "face_neutral"))
    private var faceReset: DispatchWorkItem?
    private var inputBottom: NSLayoutConstraint!

    private var typingVisible = false
    private var modelStatus: String?
    private var replyToken = 0

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Real AI"
        view.backgroundColor = Theme.background

        // the old face sits where the name used to be
        face.contentMode = .scaleAspectFit
        face.layer.magnificationFilter = .nearest
        face.translatesAutoresizingMaskIntoConstraints = false
        face.widthAnchor.constraint(equalToConstant: 36).isActive = true
        face.heightAnchor.constraint(equalToConstant: 36).isActive = true
        navigationItem.titleView = face

        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "⚙️", style: .plain, target: self, action: #selector(openSettings))
        navigationItem.rightBarButtonItems = [
            UIBarButtonItem(title: "🧠", style: .plain, target: self, action: #selector(openMemory)),
            UIBarButtonItem(title: "📅", style: .plain, target: self, action: #selector(openCalendar))
        ]
        navigationItem.backBarButtonItem = UIBarButtonItem(title: "Chat", style: .plain, target: nil, action: nil)

        setUpTable()
        setUpInputBar()

        NotificationCenter.default.addObserver(self, selector: #selector(modelProgress(_:)),
                                               name: LLMService.progress, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(refreshDates),
                                               name: UIApplication.willEnterForegroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillChange(_:)),
                                               name: UIResponder.keyboardWillChangeFrameNotification, object: nil)

        if log.messages.isEmpty {
            appendMessage(ChatMessage(kind: .note,
                                      text: "Schreib mir einfach oder schick mir Bilder. Alles landet in meinem Gedächtnis, " +
                                            "und ich antworte damit. Bewerte meine Antworten mit 👍/👎 und halte eine Blase gedrückt, " +
                                            "um zu reagieren – so lerne ich, was wann passt."))
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        tableView.reloadData()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        scrollToBottom(animated: false)
        LLMService.shared.warmUp(facts: UserFacts.shared.promptBlock())   // load the model while you type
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

    // MARK: Face

    private func showFace(_ name: String) {
        faceReset?.cancel()
        face.image = UIImage(named: name)
        let work = DispatchWorkItem { [weak self] in self?.face.image = UIImage(named: "face_neutral") }
        faceReset = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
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

        photoButton.translatesAutoresizingMaskIntoConstraints = false
        photoButton.setTitle("📷", for: .normal)
        photoButton.titleLabel?.font = UIFont.systemFont(ofSize: 22)
        photoButton.addTarget(self, action: #selector(photoTapped), for: .touchUpInside)
        photoButton.setContentHuggingPriority(.required, for: .horizontal)
        inputBar.addSubview(photoButton)

        field.translatesAutoresizingMaskIntoConstraints = false
        field.attributedPlaceholder = NSAttributedString(string: "Nachricht", attributes: [.foregroundColor: Theme.secondary])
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

            photoButton.leadingAnchor.constraint(equalTo: inputBar.safeAreaLayoutGuide.leadingAnchor, constant: 8),
            photoButton.centerYAnchor.constraint(equalTo: field.centerYAnchor),

            field.topAnchor.constraint(equalTo: inputBar.topAnchor, constant: 8),
            field.bottomAnchor.constraint(equalTo: inputBar.bottomAnchor, constant: -8),
            field.heightAnchor.constraint(equalToConstant: 36),
            field.leadingAnchor.constraint(equalTo: photoButton.trailingAnchor, constant: 6),
            field.trailingAnchor.constraint(equalTo: sendButton.leadingAnchor, constant: -8),

            sendButton.trailingAnchor.constraint(equalTo: inputBar.safeAreaLayoutGuide.trailingAnchor, constant: -12),
            sendButton.centerYAnchor.constraint(equalTo: field.centerYAnchor)
        ])
    }

    @objc private func modelProgress(_ note: Notification) {
        modelStatus = note.object as? String
        guard typingVisible else { return }
        let ip = IndexPath(row: log.messages.count, section: 0)
        (tableView.cellForRow(at: ip) as? TypingCell)?.setStatus(modelStatus)
    }

    @objc private func refreshDates() {
        tableView.reloadData()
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
                       animations: { self.view.layoutIfNeeded() },
                       completion: { _ in self.scrollToBottom(animated: false) })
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

    @objc private func openCalendar() {
        field.resignFirstResponder()
        navigationController?.pushViewController(CalendarViewController(), animated: true)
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
            cell.setStatus(modelStatus)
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
        var caption = m.date.map { ChatDates.time($0) }
        var vote: Int?
        if !isUser, m.experienceID != nil {
            vote = m.vote
            if let n = m.learnedFrom { caption = (caption.map { $0 + " · " } ?? "") + "gelernt aus \(n) Beispiel\(n == 1 ? "" : "en")" }
        } else if !isUser, let sid = m.sentenceID {
            if store.sentence(sid) != nil {
                vote = m.vote
            } else {
                caption = (caption.map { $0 + " · " } ?? "") + "aus dem Gedächtnis gelöscht"
            }
        }
        var image: UIImage?
        var text = m.text
        if let name = m.imageName {
            image = ImageStore.load(name)
            if image == nil { text = "📷 Bild nicht mehr vorhanden" }
        }
        let reactionList = [m.aiReaction, m.userReaction].compactMap { $0 }
        cell.configure(text: text, image: image, isUser: isUser, vote: vote, captionText: caption,
                       headerText: headerText(at: indexPath.row),
                       reactions: reactionList.isEmpty ? nil : reactionList.joined(separator: " "),
                       maxBubbleWidth: maxBubbleWidth)

        let id = m.id
        cell.onUp = { [weak self] in self?.vote(messageID: id, value: 1) }
        cell.onDown = { [weak self] in self?.vote(messageID: id, value: -1) }
        cell.onLongPress = { [weak self] source in self?.chooseReaction(messageID: id, source: source) }
        cell.onReactionTap = { [weak self] source in self?.reactionTapped(messageID: id, source: source) }
        if m.kind == .ai, m.imageName == nil {
            let t = m.text
            cell.onTap = { [weak self] in self?.speech.speak(t) }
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
        tableView.insertRows(at: [IndexPath(row: log.messages.count - 1, section: 0)], with: .fade)
        scrollToBottom(animated: true)
    }

    private func reloadMessage(_ id: String) {
        guard let i = log.index(of: id) else { return }
        UIView.performWithoutAnimation {
            tableView.reloadRows(at: [IndexPath(row: i, section: 0)], with: .none)
        }
    }

    private func setTyping(_ on: Bool) {
        guard on != typingVisible else { return }
        let ip = IndexPath(row: log.messages.count, section: 0)
        typingVisible = on
        if on { tableView.insertRows(at: [ip], with: .fade) } else { tableView.deleteRows(at: [ip], with: .fade) }
        if on { scrollToBottom(animated: true) }
    }

    private func stems(of m: ChatMessage) -> Set<String> {
        if let sid = m.sentenceID, store.sentence(sid) != nil { return store.stems(for: sid) }
        var s = TextTools.stems(m.text)
        if m.imageName != nil { s.insert(SentenceStore.imageStem) }
        return s
    }

    /// The AI sentence you are answering (if the last real bubble is from the AI)
    private func lastAISentence() -> String? {
        if let last = log.messages.last(where: { $0.kind != .note }), last.kind == .ai { return last.sentenceID }
        return nil
    }

    // MARK: Sending text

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

        let now = Date()
        var context: [String] = []
        var lastID: String?
        for seg in engine.learn(from: text, afterAI: lastAISentence(), date: now) {
            let m = ChatMessage(kind: .user, text: seg.text, sentenceID: seg.sentence?.id)
            appendMessage(m)
            lastID = m.id
            if let id = seg.sentence?.id { context.append(id) }
        }
        DayStats.shared.record(text, date: now)
        let newFacts = UserFacts.shared.learn(from: text)
        if !newFacts.isEmpty {
            appendNote("💾 Gemerkt: " + newFacts.map { "\($0.category): \($0.value)" }.joined(separator: " · "))
        }
        scheduleReply(query: text, context: context, reactTo: lastID)
    }

    // MARK: Sending pictures

    @objc private func photoTapped() {
        guard UIImagePickerController.isSourceTypeAvailable(.photoLibrary) else { return }
        field.resignFirstResponder()
        let picker = UIImagePickerController()
        picker.sourceType = .photoLibrary
        picker.delegate = self
        picker.modalPresentationStyle = .popover
        picker.popoverPresentationController?.sourceView = photoButton
        picker.popoverPresentationController?.sourceRect = photoButton.bounds
        present(picker, animated: true, completion: nil)
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        picker.dismiss(animated: true, completion: nil)
    }

    func imagePickerController(_ picker: UIImagePickerController,
                               didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        picker.dismiss(animated: true, completion: nil)
        guard let img = info[.originalImage] as? UIImage, let name = ImageStore.save(img) else { return }
        cancelPendingReply()
        speech.stop()
        let s = engine.learnImage(name, afterAI: lastAISentence(), date: Date())
        let m = ChatMessage(kind: .user, text: "", sentenceID: s.id, imageName: name)
        appendMessage(m)
        scheduleReply(query: "", context: [s.id], reactTo: m.id)
    }

    // MARK: Replying (typing time grows with the length of the reply)

    private func cancelPendingReply() {
        replyToken += 1
        LLMService.shared.cancelReply()
        setTyping(false)
    }

    private func typingDuration(for s: Sentence) -> TimeInterval {
        let factor: Double
        switch Settings.typingSpeed {
        case 0: return 0
        case 1: factor = 0.5
        case 3: factor = 1.6
        default: factor = 1.0
        }
        if s.isImage { return 1.5 * factor }
        return min(10, max(0.4, (0.3 + Double(s.text.count) * 0.06) * factor))
    }

    private func readingDelay() -> TimeInterval {
        return Settings.typingSpeed == 0 ? 0 : Double.random(in: 0.5...1.2)
    }

    private func scheduleReply(query: String, context: [String], reactTo messageID: String?) {
        let token = replyToken
        DispatchQueue.main.asyncAfter(deadline: .now() + readingDelay()) { [weak self] in
            guard let self = self, token == self.replyToken else { return }

            // the AI may react to your message, if it learned that a reaction fits
            if let mid = messageID, let i = self.log.index(of: mid) {
                var m = self.log.messages[i]
                if m.aiReaction == nil, let r = self.engine.predictReaction(stems: self.stems(of: m)) {
                    m.aiReaction = r
                    self.log.update(m)
                    self.reloadMessage(mid)
                }
            }

            if LLMService.shared.isUsable {
                self.modelReply(query: query, context: context, token: token)
                return
            }
            self.sentenceReply(query: query, context: context, token: token)
        }
    }

    /// Reply from the Gemma language model (several short bubbles), plus a fitting picture from memory.
    private func modelReply(query: String, context: [String], token: Int) {
        setTyping(true)
        let now = Date()
        // what k-AI learned: similar situations with your 👍/👎 and reactions, plus things due now
        let examples = ExperienceStore.shared.examples(for: query, date: now)
        let extra = [UserFacts.shared.dueBlock(now: now), examples.promptBlock].filter { !$0.isEmpty }.joined(separator: "\n")
        LLMService.shared.respond(messages: log.messages, facts: UserFacts.shared.promptBlock(), extra: extra) { [weak self] result in
            guard let self = self, token == self.replyToken else { return }
            switch result {
            case .success(let lines) where !lines.isEmpty:
                let expID = ExperienceStore.shared.add(context: query.isEmpty ? "(Foto)" : query,
                                                        reply: lines.joined(separator: "\n"), date: now)
                self.postLines(lines, index: 0, token: token, experienceID: expID, learnedFrom: examples.count) { [weak self] in
                    guard let self = self else { return }
                    if Settings.speechEnabled { self.speech.speak(lines.joined(separator: " ")) }
                    if let img = self.engine.pickImage(query: query, contextIDs: context, date: Date()) {
                        self.showReply(img, context: context, token: token, completion: nil)
                    }
                }
            case .success:
                self.setTyping(false)
                self.sentenceReply(query: query, context: context, token: token)
            case .failure(let error):
                self.setTyping(false)
                self.appendNote("Sprachmodell: \(error.localizedDescription) – ich antworte mit der Satz-KI.")
                self.sentenceReply(query: query, context: context, token: token)
            }
        }
    }

    private func postLines(_ lines: [String], index: Int, token: Int, experienceID: String, learnedFrom: Int,
                           completion: @escaping () -> Void) {
        guard index < lines.count else {
            completion()
            return
        }
        let line = lines[index]
        let factor: Double = [0: 0.0, 1: 0.5, 3: 1.6][Settings.typingSpeed] ?? 1.0
        let delay = index == 0 ? 0 : min(4, (0.3 + Double(line.count) * 0.04) * factor)
        if delay > 0 { setTyping(true) }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self, token == self.replyToken else { return }
            self.setTyping(false)
            var m = ChatMessage(kind: .ai, text: line)
            m.experienceID = experienceID
            if index == lines.count - 1, learnedFrom > 0 { m.learnedFrom = learnedFrom }
            self.appendMessage(m)
            self.postLines(lines, index: index + 1, token: token, experienceID: experienceID,
                           learnedFrom: learnedFrom, completion: completion)
        }
    }

    /// Reply from the sentence AI (your own remembered sentences and pictures).
    private func sentenceReply(query: String, context: [String], token: Int) {
        do {
            guard self.engine.hasSentences else {
                self.appendNote("Ich kenne noch nichts. Schreib mir etwas, dann lerne ich daraus.")
                return
            }
            let now = Date()
            guard let first = self.engine.pickReply(query: query, contextIDs: context, date: now) else { return }
            self.showReply(first, context: context, token: token) { [weak self] in
                guard let self = self else { return }
                if Double.random(in: 0..<1) < 0.25, let second = self.engine.pickFollowUp(after: first, date: now) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + self.readingDelay() * 0.6) { [weak self] in
                        guard let self = self, token == self.replyToken else { return }
                        self.showReply(second, context: [first.id], token: token, completion: nil)
                    }
                }
            }
        }
    }

    private func showReply(_ s: Sentence, context: [String], token: Int, completion: (() -> Void)?) {
        let duration = typingDuration(for: s)
        if duration > 0 { setTyping(true) }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self = self, token == self.replyToken else { return }
            self.setTyping(false)
            self.appendMessage(ChatMessage(kind: .ai, text: s.text, sentenceID: s.id, contextIDs: context, imageName: s.image))
            if Settings.speechEnabled, !s.isImage { self.speech.speak(s.text) }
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
        if m.kind == .ai, let exp = m.experienceID {
            // one vote per k-AI reply: all its bubbles show the same vote
            let new = (m.vote == value) ? 0 : value
            ExperienceStore.shared.vote(id: exp, old: m.vote, new: new, date: m.date ?? Date())
            for (i, other) in log.messages.enumerated() where other.experienceID == exp {
                var o = other
                o.vote = new
                log.update(o)
                UIView.performWithoutAnimation {
                    tableView.reloadRows(at: [IndexPath(row: i, section: 0)], with: .none)
                }
            }
            if new == 1 { showFace("face_encourage") } else if new == -1 { showFace("face_discourage") }
            return
        }
        guard m.kind == .ai, let sid = m.sentenceID, store.sentence(sid) != nil else { return }
        let new = (m.vote == value) ? 0 : value
        engine.applyVote(sentenceID: sid, old: m.vote, new: new, contextIDs: m.contextIDs, date: m.date ?? Date())
        m.vote = new
        log.update(m)
        reloadMessage(messageID)
        if new == 1 { showFace("face_encourage") } else if new == -1 { showFace("face_discourage") }
    }

    // MARK: Reactions

    private func chooseReaction(messageID: String, source: UIView) {
        guard let i = log.index(of: messageID) else { return }
        let current = log.messages[i].userReaction
        let sheet = UIAlertController(title: nil, message: "Reaktion", preferredStyle: .actionSheet)
        for r in Reaction.allCases {
            let title = r.rawValue + (r.rawValue == current ? "  ✓" : "")
            sheet.addAction(UIAlertAction(title: title, style: .default) { [weak self] _ in
                self?.setUserReaction(messageID: messageID, to: r.rawValue == current ? nil : r.rawValue)
            })
        }
        if current != nil {
            sheet.addAction(UIAlertAction(title: "Reaktion entfernen", style: .destructive) { [weak self] _ in
                self?.setUserReaction(messageID: messageID, to: nil)
            })
        }
        sheet.addAction(UIAlertAction(title: "Abbrechen", style: .cancel, handler: nil))
        sheet.popoverPresentationController?.sourceView = source
        sheet.popoverPresentationController?.sourceRect = source.bounds
        present(sheet, animated: true, completion: nil)
    }

    private func setUserReaction(messageID: String, to new: String?) {
        guard let i = log.index(of: messageID) else { return }
        var m = log.messages[i]
        engine.learnUserReaction(stems: stems(of: m), old: m.userReaction, new: new)
        if let exp = m.experienceID {
            ExperienceStore.shared.react(id: exp, old: m.userReaction, new: new, date: m.date ?? Date())
        }
        m.userReaction = new
        log.update(m)
        reloadMessage(messageID)
        if new != nil { showFace("face_encourage") }
    }

    private func reactionTapped(messageID: String, source: UIView) {
        guard let i = log.index(of: messageID) else { return }
        let m = log.messages[i]
        guard let ai = m.aiReaction else {
            chooseReaction(messageID: messageID, source: source)
            return
        }
        let alert = UIAlertController(title: "Die KI hat mit \(ai) reagiert", message: "Passt die Reaktion?", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Passt 👍", style: .default) { [weak self] _ in
            guard let self = self else { return }
            self.engine.rateAIReaction(stems: self.stems(of: m), reaction: ai, fits: true)
            self.showFace("face_encourage")
        })
        alert.addAction(UIAlertAction(title: "Passt nicht – entfernen", style: .destructive) { [weak self] _ in
            guard let self = self, let j = self.log.index(of: messageID) else { return }
            var mm = self.log.messages[j]
            self.engine.rateAIReaction(stems: self.stems(of: mm), reaction: ai, fits: false)
            mm.aiReaction = nil
            self.log.update(mm)
            self.reloadMessage(messageID)
            self.showFace("face_discourage")
        })
        alert.addAction(UIAlertAction(title: "Eigene Reaktion …", style: .default) { [weak self] _ in
            self?.chooseReaction(messageID: messageID, source: source)
        })
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel, handler: nil))
        present(alert, animated: true, completion: nil)
    }
}
