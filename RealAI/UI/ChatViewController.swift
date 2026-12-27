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
    private let thinkBubble = UILabel()
    private var faceReset: DispatchWorkItem?
    private var talkTimer: Timer?
    private var talkUntil = Date.distantPast
    private var talkFrame = 0
    private let thinkingTexts = ["denkt nach …", "hmm …", "überlegt …", "sucht Worte …", "erinnert sich …"]
    private var inputBottom: NSLayoutConstraint!

    private var typingVisible = false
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

        // face in the middle, a small thought bubble next to it while the AI thinks
        let titleBox = UIView(frame: CGRect(x: 0, y: 0, width: 200, height: 40))
        titleBox.translatesAutoresizingMaskIntoConstraints = false
        titleBox.addSubview(face)
        thinkBubble.translatesAutoresizingMaskIntoConstraints = false
        thinkBubble.font = UIFont.italicSystemFont(ofSize: 11)
        thinkBubble.textColor = Theme.secondary
        thinkBubble.backgroundColor = Theme.aiBubble
        thinkBubble.layer.cornerRadius = 9
        thinkBubble.layer.masksToBounds = true
        thinkBubble.textAlignment = .center
        thinkBubble.alpha = 0
        titleBox.addSubview(thinkBubble)
        NSLayoutConstraint.activate([
            titleBox.widthAnchor.constraint(equalToConstant: 200),
            titleBox.heightAnchor.constraint(equalToConstant: 40),
            face.centerXAnchor.constraint(equalTo: titleBox.centerXAnchor),
            face.centerYAnchor.constraint(equalTo: titleBox.centerYAnchor),
            thinkBubble.leadingAnchor.constraint(equalTo: face.trailingAnchor, constant: 2),
            thinkBubble.bottomAnchor.constraint(equalTo: face.centerYAnchor, constant: -1),
            thinkBubble.heightAnchor.constraint(equalToConstant: 18)
        ])
        navigationItem.titleView = titleBox
        NotificationCenter.default.addObserver(self, selector: #selector(speechStarted), name: SpeechManager.started, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(speechFinished), name: SpeechManager.finished, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(speechFailed(_:)), name: SpeechManager.failed, object: nil)

        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "⚙️", style: .plain, target: self, action: #selector(openSettings))
        navigationItem.rightBarButtonItems = [
            UIBarButtonItem(title: "🧠", style: .plain, target: self, action: #selector(openMemory)),
            UIBarButtonItem(title: "📅", style: .plain, target: self, action: #selector(openCalendar)),

        ]
        navigationItem.backBarButtonItem = UIBarButtonItem(title: "Chat", style: .plain, target: nil, action: nil)

        setUpTable()
        setUpInputBar()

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
        MeaningService.shared.indexAll()   // reads new sentences into the meaning memory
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

    // MARK: Face: talking and thinking

    /// Moves the mouth for `duration` seconds (or while the voice is speaking).
    private func talk(for duration: TimeInterval) {
        talkUntil = max(talkUntil, Date().addingTimeInterval(duration))
        guard talkTimer == nil else { return }
        faceReset?.cancel()
        let t = Timer(timeInterval: 0.13, repeats: true) { [weak self] timer in
            guard let self = self else { timer.invalidate(); return }
            if Date() > self.talkUntil && !self.speech.isSpeaking {
                timer.invalidate()
                self.talkTimer = nil
                self.face.image = UIImage(named: "face_neutral")
                return
            }
            self.talkFrame = (self.talkFrame + 1) % 4
            let frames = ["face_talk1", "face_talk2", "face_talk1", "face_neutral"]
            self.face.image = UIImage(named: frames[self.talkFrame])
        }
        RunLoop.main.add(t, forMode: .common)
        talkTimer = t
    }

    @objc private func speechStarted() {
        talk(for: 0.5)
    }

    @objc private func speechFinished() {
        talkUntil = Date()
    }

    @objc private func speechFailed(_ note: Notification) {
        if let text = note.object as? String { appendNote("🔇 " + text) }
    }

    private func setThinking(_ on: Bool) {
        if on {
            thinkBubble.text = "  💭 " + (thinkingTexts.randomElement() ?? "denkt nach …") + "  "
            thinkBubble.layer.removeAllAnimations()
            UIView.animate(withDuration: 0.25, animations: { self.thinkBubble.alpha = 1 }) { _ in
                UIView.animate(withDuration: 0.8, delay: 0, options: [.repeat, .autoreverse, .allowUserInteraction],
                               animations: { self.thinkBubble.alpha = 0.55 }, completion: nil)
            }
        } else {
            thinkBubble.layer.removeAllAnimations()
            UIView.animate(withDuration: 0.25) { self.thinkBubble.alpha = 0 }
        }
    }

    private func showFace(_ name: String) {
        guard talkTimer == nil else { return }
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
        navigationController?.pushViewController(MemoryHomeViewController(), animated: true)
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
            cell.setStatus(nil)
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
        var thoughtID: String?
        if !isUser, let tid = m.thoughtID, let t = SemanticMemory.shared.thought(tid) {
            thoughtID = tid
            let n = t.candidates.indices.contains(t.chosen) ? t.candidates[t.chosen].evidence : 0
            caption = (caption.map { $0 + " · " } ?? "") + (n > 0 ? "aus \(n) Erfahrung\(n == 1 ? "" : "en")" : "neu ausprobiert")
        }
        if !isUser, let sid = m.sentenceID {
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
        let own = !isUser && (m.byAI == true || m.sentenceID.flatMap { store.sentence($0)?.byAI } == true)
        if own { caption = (caption.map { $0 + " · " } ?? "") + "✍️ selbst formuliert" }
        cell.configure(text: text, image: image, isUser: isUser, vote: vote, captionText: caption,
                       headerText: headerText(at: indexPath.row),
                       reactions: reactionList.isEmpty ? nil : reactionList.joined(separator: " "),
                       maxBubbleWidth: maxBubbleWidth, showThought: thoughtID != nil, italic: own)
        if let tid = thoughtID {
            cell.onThought = { [weak self] in
                guard let t = SemanticMemory.shared.thought(tid) else { return }
                self?.navigationController?.pushViewController(ThoughtDetailViewController(thought: t), animated: true)
            }
        }

        let id = m.id
        cell.onUp = { [weak self] in self?.vote(messageID: id, value: 1) }
        if !isUser, m.sentenceID.flatMap({ store.sentence($0) }) != nil {
            cell.onSwipe = { [weak self] v in self?.vote(messageID: id, value: v) }
        }
        cell.onDown = { [weak self] in self?.vote(messageID: id, value: -1) }
        cell.onLongPress = { [weak self] source in self?.chooseReaction(messageID: id, source: source) }
        cell.onReactionTap = { [weak self] source in self?.reactionTapped(messageID: id, source: source) }
        if let img = image {
            // tap a picture to see it large, like in a chat app
            cell.onTap = { [weak self] in self?.present(ImageViewerController(image: img), animated: true, completion: nil) }
        } else if m.kind == .ai, m.imageName == nil {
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
        setThinking(on)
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

    /// Your sentence that the last AI message answered (for the situation of that message).
    private func sentenceBeforeLastAI() -> String? {
        guard let i = log.messages.lastIndex(where: { $0.kind == .ai }) else { return nil }
        return log.messages[..<i].last(where: { $0.kind == .user && $0.sentenceID != nil })?.sentenceID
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
        let answered = lastAISentence()
        let before = sentenceBeforeLastAI()
        for seg in engine.learn(from: text, afterAI: answered, date: now) {
            let m = ChatMessage(kind: .user, text: seg.text, sentenceID: seg.sentence?.id)
            appendMessage(m)
            lastID = m.id
            if let id = seg.sentence?.id { context.append(id) }
        }
        // memories come only from the meaning model (in meaningReply) – no text-rule fallback
        scheduleReply(query: text, context: context, reactTo: lastID, answered: answered, before: before)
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

    private func scheduleReply(query: String, context: [String], reactTo messageID: String?,
                               answered: String? = nil, before: String? = nil) {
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

            // everything goes through the meaning model – without it there is no answer
            guard MeaningService.shared.isReady else {
                self.appendNote("Ohne Bedeutungs-Modell kann ich nicht antworten. Lade oder aktiviere es in den Einstellungen.")
                return
            }
            if query.isEmpty {
                // a photo: pictures stay on the picture system (learned pairs and votes)
                if let img = self.engine.pickImage(query: query, contextIDs: context, date: Date()) {
                    self.showReply(img, context: context, token: token, completion: nil)
                }
                return
            }
            self.meaningReply(query: query, context: context, token: token, answered: answered, before: before)
        }
    }

    /// What the writing model read in one message; it may arrive before or after the reply.
    private final class Turn {
        var analysis: MemoryWriter.Analysis?
        var lines: [String] = []
        var thoughtID: String?
        var proceeded = false
        var ownID: String?              // reply the writing model formulated (stored, italic)
        var intentVector: [Float]?      // meaning of "what you mean", in the writing model's words
        var checkLines: [String] = []   // self-check of the own reply
        var askBack = false
        var exampleLines: [String] = []
        var moodGuess: String?          // mood read from an earlier message (the writing model is not waited for)
        var ownTexts: [String] = []     // new reply options added to the memory
    }

    private static func average(_ vectors: [[Float]]) -> [Float]? {
        guard let first = vectors.first else { return nil }
        var sum = [Float](repeating: 0, count: first.count)
        for v in vectors { for i in sum.indices where i < v.count { sum[i] += v[i] } }
        return SemanticMemory.normalized(sum)
    }

    private var writerHintShown = false

    private func writerStatusText(_ a: MemoryWriter.Analysis) -> String {
        var t = a.error.map { "Schreib-Modell: \($0)" } ?? "gelesen vom Schreib-Modell"
        t += String(format: " · %.1f s", a.seconds)
        if !a.raw.isEmpty { t += "\n✍️ Rohausgabe: " + String(a.raw.prefix(600)) }
        return t
    }

    private func annotate(_ turn: Turn) {
        guard let tid = turn.thoughtID, let a = turn.analysis else { return }
        SemanticMemory.shared.annotate(thoughtID: tid, mood: a.mood, intent: a.intent, remembered: turn.lines + turn.checkLines,
                                       writer: writerStatusText(a))
        SemanticMemory.shared.setOwnOptions(thoughtID: tid, texts: turn.ownTexts, askedBack: turn.askBack, examples: turn.exampleLines)
    }

    /// Reply chosen by meaning and learned experience. The writing model reads the message
    /// (mood, meaning, memories) at the same time and adds its notes to the thought when done.
    /// A question about a memory that is missing something; asked as soon as the chat allows it.
    private var pendingQuestion: (text: String, date: Date)?

    private func flushQuestion() {
        guard let p = pendingQuestion else { return }
        if Date().timeIntervalSince(p.date) > 24 * 3600 { pendingQuestion = nil; return }
        // only right after an AI reply, not while it is typing or while you are writing
        guard !typingVisible, (field.text ?? "").isEmpty,
              let last = log.messages.last(where: { $0.kind != .note }), last.kind == .ai else { return }
        pendingQuestion = nil
        let token = replyToken
        setTyping(true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
            guard let self = self else { return }
            self.setTyping(false)
            guard token == self.replyToken else { self.pendingQuestion = p; return }
            var m = ChatMessage(kind: .ai, text: p.text)
            m.byAI = true
            self.appendMessage(m)
            self.talk(for: min(4, 0.4 + Double(p.text.count) * 0.05))
            if Settings.speechEnabled { self.speech.speak(p.text) }
        }
    }

    /// Mood the writing model read last (it works in the background, so the reply uses the latest one it has).
    private var lastMood: (mood: String, date: Date)?

    /// Reply chosen by meaning and learned experience – right away. The writing model works in the
    /// background: it notes memories and dates and adds new reply options to the memory for later.
    private func meaningReply(query: String, context: [String], token: Int, answered: String?, before: String?) {
        setTyping(true)
        let ids = context + [answered, before].compactMap { $0 }
        let turn = Turn()
        MeaningService.shared.ensureVectors(ids) { [weak self] in
            guard let self = self else { return }
            if let lm = self.lastMood, Date().timeIntervalSince(lm.date) < 30 * 60 { turn.moodGuess = lm.mood }
            turn.proceeded = true
            self.meaningReplyStep(query: query, context: context, token: token, answered: answered, before: before, turn: turn)
            self.backgroundWriter(query: query, context: context, answered: answered, turn: turn)
        }
    }

    private func backgroundWriter(query: String, context: [String], answered: String?, turn: Turn) {
        guard WriterService.shared.isReady else {
            if !writerHintShown {
                writerHintShown = true
                appendNote("Ohne Schreib-Modell merke ich mir nichts, lese keine Stimmung und lerne keine neuen Antworten dazu. Du kannst es in den Einstellungen laden.")
            }
            return
        }
        let text = context.compactMap { store.sentence($0)?.text }.joined(separator: "\n")
        let message = text.isEmpty ? query : text
        guard MemoryWriter.worthReading(message) else {
            var a = MemoryWriter.Analysis(raw: "")
            a.error = "Nachricht zu kurz, nicht gelesen"
            turn.analysis = a
            annotate(turn)
            return
        }
        let mem = SemanticMemory.shared
        var ctx = MemoryWriter.Context()
        let q = ChatViewController.average(context.compactMap { mem.vector($0) })
        var situation: [Float]?
        if let q = q {
            ctx.known = UserFacts.shared.recall(situation: q, now: Date()).map { f in f.dateLabel.map { "\(f.value) (\($0))" } ?? f.value }
            let c = mem.situation(latest: q, previous: answered.flatMap { mem.vector($0) })
            situation = c
            // rated situations like this one as a model for the new reply options
            let ex = mem.examples(near: c)
            ctx.good = ex.good
            ctx.bad = ex.bad
            turn.exampleLines = ex.good.map { "👍 „\($0.0)“ → „\($0.1)“" } + ex.bad.map { "👎 „\($0.0)“ → „\($0.1)“" }
            // nothing like it known yet: one option is a question back
            if SentenceStore.shared.sentences.count > 5 && mem.familiarity(q, exclude: Set(context)) < 0.83 {
                ctx.askBack = true
                turn.askBack = true
            }
        }
        // the chat of the last 48 hours (as much as fits)
        ctx.history = historyLines(before: context, hours: 48, maxChars: 1200)
        ctx.boundaries = UserFacts.shared.facts.filter { $0.category == "Grenzen" }.map { $0.value }
        ctx.profile = UserFacts.shared.profile
        MemoryWriter.shared.analyze(message: message, ctx: ctx, now: Date()) { [weak self] a in
            guard let self = self else { return }
            turn.analysis = a
            if let m = a.mood { self.lastMood = (m, Date()) }
            MemoryWriter.shared.store(a, source: message) { lines, saved in
                turn.lines = lines
                if !saved.isEmpty { self.appendNote("💾 Gemerkt: " + saved.map { UserFacts.display($0) }.joined(separator: " · ")) }
                self.addReplyOptions(a.replies, q: q, situation: situation, turn: turn)
                // something important is missing in a memory (e.g. when): ask about it
                if let question = a.question, !saved.isEmpty {
                    self.pendingQuestion = (question, Date())
                    turn.checkLines.append("❓ Rückfrage dazu: \(question)")
                    self.flushQuestion()
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { MemoryWriter.shared.upkeep() }
        }
    }

    /// New reply options go into the memory (italic when used) and are linked to this kind of situation,
    /// so they come into the draw in similar conversations later.
    private func addReplyOptions(_ replies: [String], q: [Float]?, situation: [Float]?, turn: Turn) {
        guard !replies.isEmpty, MeaningService.shared.isReady else {
            annotate(turn)
            return
        }
        let mem = SemanticMemory.shared
        MeaningService.shared.embed(replies) { [weak self] vectors in
            guard let self = self else { return }
            var added: [String] = []
            for (i, r) in replies.enumerated() {
                guard i < vectors.count, let v = vectors[i] else { continue }
                let fit = q.map { SemanticMemory.dot($0, v) } ?? 1
                let repeats = self.recentAISentences(5).contains { id in mem.vector(id).map { SemanticMemory.dot($0, v) > 0.96 } ?? false }
                if fit > 0.94 {
                    turn.checkLines.append("▫️ Antwortmöglichkeit verworfen (sagt nur deine Nachricht nach): \(r)")
                } else if fit < 0.76 && !turn.askBack {
                    turn.checkLines.append("▫️ Antwortmöglichkeit verworfen (passt nicht zur Nachricht, \(SemanticMemory.percent(fit)) %): \(r)")
                } else if repeats {
                    turn.checkLines.append("▫️ Antwortmöglichkeit verworfen (wiederholt eine der letzten Antworten): \(r)")
                } else {
                    let own = SentenceStore.shared.addAI(r)
                    mem.setVector(v, for: own)
                    if let c = situation {
                        mem.addExperience(sentenceID: own.id, context: c, reward: 0.5,
                                          reason: "vom Schreib-Modell für so eine Situation formuliert")
                    }
                    added.append(r)
                }
            }
            turn.ownTexts = added
            self.annotate(turn)
        }
    }

    /// The chat of the last `hours` before the current messages, newest kept when it is too long.
    private func historyLines(before context: [String], hours: Double, maxChars: Int) -> [String] {
        let current = Set(context)
        let since = Date().addingTimeInterval(-hours * 3600)
        var out: [String] = []
        var chars = 0
        for m in log.messages.reversed() where m.kind != .note && !m.text.isEmpty {
            if let d = m.date, d < since { break }
            if m.kind == .user, let sid = m.sentenceID, current.contains(sid) { continue }
            let line = (m.kind == .user ? "User: " : "KI: ") + String(m.text.prefix(150))
            if chars + line.count > maxChars { break }
            chars += line.count
            out.insert(line, at: 0)
        }
        return out
    }

    /// What you wrote in your last `n` messages: the AI does not say it straight back.
    private func recentUserSentences(_ n: Int) -> Set<String> {
        var out = Set<String>()
        var count = 0
        for m in log.messages.reversed() where m.kind == .user {
            if let sid = m.sentenceID { out.insert(sid) }
            count += 1
            if count >= n { break }
        }
        return out
    }

    /// Sentences of the last `n` AI replies: they are not in the draw (no repeats within 5 replies).
    private func recentAISentences(_ n: Int) -> Set<String> {
        var out = Set<String>()
        var count = 0
        for m in log.messages.reversed() where m.kind == .ai {
            if let sid = m.sentenceID { out.insert(sid) }
            count += 1
            if count >= n { break }
        }
        return out
    }

    private func meaningReplyStep(query: String, context: [String], token: Int, answered: String?, before: String?, turn: Turn) {
        do {
            let mem = SemanticMemory.shared
            guard token == self.replyToken else { return }
            // learn from your answer: "after something like A, I say B"
            if let a = answered, let va = mem.vector(a), let aText = self.store.sentence(a)?.text {
                let situationA = mem.situation(latest: va, previous: before.flatMap { mem.vector($0) })
                for id in context where id != a {
                    mem.addExperience(sentenceID: id, context: situationA, reward: 0.6,
                                      reason: "deine Antwort auf „\(aText.prefix(60))“")
                }
            }
            let vectors = context.compactMap { mem.vector($0) }
            guard vectors.first != nil else {
                self.setTyping(false)
                self.appendNote("Das Bedeutungs-Modell konnte deine Nachricht nicht verarbeiten" +
                                (MeaningService.shared.lastError.map { ": \($0)" } ?? "."))
                return
            }
            var q = ChatViewController.average(vectors)!
            // "what you mean" in the writing model's words helps to understand slang and emojis
            if let iv = turn.intentVector, iv.count == q.count {
                q = SemanticMemory.normalized(zip(q, iv).map { $0 + 0.6 * $1 })
            }
            let situation = mem.situation(latest: q, previous: answered.flatMap { mem.vector($0) })
            let isQuestion = query.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?")
            let recalled = UserFacts.shared.recall(situation: q, now: Date())
                .map { f -> (String, [Float]) in
                    var label = "\(UserFacts.icons[f.category] ?? "•") \(f.value)"
                    if let d = f.dateLabel { label += " (" + d + ")" }
                    return (label, f.vector ?? q)
                }
            let boundaries = UserFacts.shared.facts.filter { $0.category == "Grenzen" }.map { $0.value }
            guard let result = mem.choose(message: query, messageVector: q, situation: situation,
                                          exclude: Set(context), isQuestion: isQuestion, date: Date(),
                                          remembered: [], recalled: recalled,
                                          mood: turn.moodGuess, boundaries: boundaries, ownID: nil,
                                          recent: self.recentAISentences(5).union(self.recentUserSentences(10)),
                                          echo: vectors) else {
                self.setTyping(false)
                self.appendNote("Ich kenne noch keine Sätze, die ich sagen könnte. Schreib mir mehr.")
                return
            }
            turn.thoughtID = result.1.id
            if turn.analysis != nil {
                annotate(turn)
            } else if WriterService.shared.isReady {
                mem.annotate(thoughtID: result.1.id, mood: nil, intent: nil, remembered: [],
                             writer: "Schreib-Modell liest im Hintergrund … (öffne den Gedanken gleich nochmal)")
            } else {
                mem.annotate(thoughtID: result.1.id, mood: nil, intent: nil, remembered: [],
                             writer: "Schreib-Modell nicht geladen – keine Stimmung, keine Erinnerungen.")
            }
            self.showReply(result.0, context: context, token: token, thoughtID: result.1.id) { [weak self] in
                guard let self = self else { return }
                if let img = self.engine.pickImage(query: query, contextIDs: context, date: Date()) {
                    self.showReply(img, context: context, token: token, completion: nil)
                } else {
                    self.flushQuestion()
                }
            }
        }
    }

    private func showReply(_ s: Sentence, context: [String], token: Int, thoughtID: String? = nil, completion: (() -> Void)?) {
        let duration = typingDuration(for: s)
        if duration > 0 { setTyping(true) }
        // the voice starts computing while the AI is still "typing"
        if Settings.speechEnabled, !s.isImage { speech.prepare(s.text) }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self = self, token == self.replyToken else { return }
            self.setTyping(false)
            // never two AI texts in a row: a text reply needs a message of yours right before it,
            // a picture may follow the reply once
            let last = self.log.messages.last(where: { $0.kind != .note })
            if let last = last, last.kind == .ai {
                if !s.isImage || last.imageName != nil || last.sentenceID == s.id {
                    completion?()
                    return
                }
            }
            if !s.isImage { self.talk(for: min(4, 0.4 + Double(s.text.count) * 0.05)) }
            var m = ChatMessage(kind: .ai, text: s.text, sentenceID: s.id, contextIDs: context, imageName: s.image)
            if s.byAI == true { m.byAI = true }
            m.thoughtID = thoughtID
            self.appendMessage(m)
            if Settings.speechEnabled, !s.isImage { self.speech.speak(s.text) }
            completion?()
        }
    }

    private func appendNote(_ text: String) {
        appendMessage(ChatMessage(kind: .note, text: text))
    }

    // MARK: Voting (swipe right = fits, swipe left = does not fit)

    func tableView(_ tableView: UITableView, leadingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        return UISwipeActionsConfiguration(actions: [])     // swiping is handled by the bubble itself
    }

    func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        return UISwipeActionsConfiguration(actions: [])
    }

    private func vote(messageID: String, value: Int) {
        guard let index = log.index(of: messageID) else { return }
        var m = log.messages[index]
        guard m.kind == .ai, let sid = m.sentenceID, store.sentence(sid) != nil else { return }
        let new = (m.vote == value) ? 0 : value
        engine.applyVote(sentenceID: sid, old: m.vote, new: new, contextIDs: m.contextIDs, date: m.date ?? Date())
        if let tid = m.thoughtID, new != m.vote {
            let note = new == 1 ? "👍 von dir: passt in solchen Situationen" : new == -1 ? "👎 von dir: passt hier nicht" : "Bewertung zurückgenommen"
            SemanticMemory.shared.feedback(thoughtID: tid, reward: Float(new - m.vote), note: note)
        }
        m.vote = new
        log.update(m)
        // a reply option the writing model formulated is deleted completely as soon as you rate it badly
        if new == -1, store.sentence(sid)?.byAI == true {
            store.remove(sid)
            appendNote("🗑 Die selbst formulierte Antwort „\(m.text.prefix(60))“ ist aus dem Gedächtnis gelöscht.")
        }
        reloadMessage(messageID)
        if new == 1 { showFace("face_encourage") } else if new == -1 { showFace("face_discourage") }
    }

    // MARK: Reactions

    private func chooseReaction(messageID: String, source: UIView) {
        guard let i = log.index(of: messageID) else { return }
        let current = log.messages[i].userReaction
        let sheet = UIAlertController(title: nil, message: "Reaktion", preferredStyle: .actionSheet)
        let msg = log.messages[i]
        if msg.kind == .ai, let tid = msg.thoughtID, SemanticMemory.shared.thought(tid) != nil {
            sheet.addAction(UIAlertAction(title: "💭 Gedankengang", style: .default) { [weak self] _ in
                guard let t = SemanticMemory.shared.thought(tid) else { return }
                self?.navigationController?.pushViewController(ThoughtDetailViewController(thought: t), animated: true)
            })
        }
        if msg.kind == .user, msg.imageName == nil, msg.sentenceID != nil {
            sheet.addAction(UIAlertAction(title: "✏️ Bearbeiten", style: .default) { [weak self] _ in
                self?.editUserMessage(messageID)
            })
        }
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

    /// Edits one of your messages; the sentence in the memory and every bubble with it change too.
    private func editUserMessage(_ messageID: String) {
        guard let i = log.index(of: messageID), let sid = log.messages[i].sentenceID else { return }
        let alert = UIAlertController(title: "Nachricht bearbeiten",
                                      message: "Wird überall geändert: im Chat und im Gedächtnis.", preferredStyle: .alert)
        alert.addTextField { f in
            f.text = self.log.messages[i].text
            f.keyboardAppearance = .dark
            f.autocapitalizationType = .sentences
        }
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel, handler: nil))
        alert.addAction(UIAlertAction(title: "Speichern", style: .default) { [weak self, weak alert] _ in
            guard let self = self else { return }
            let t = (alert?.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty, self.store.edit(sid, text: t) else { return }
            // if it now equals another sentence, both were merged into that one
            let key = TextTools.key(t)
            let newID = self.store.sentence(sid) != nil ? sid : (self.store.sentences.first { $0.key == key }?.id ?? sid)
            for var m in self.log.messages where m.sentenceID == sid && m.kind == .user {
                m.text = t
                m.sentenceID = newID
                self.log.update(m)
            }
            self.tableView.reloadData()
            MeaningService.shared.ensureVectors([newID]) {}
        })
        present(alert, animated: true, completion: nil)
    }

    private func setUserReaction(messageID: String, to new: String?) {
        guard let i = log.index(of: messageID) else { return }
        var m = log.messages[i]
        engine.learnUserReaction(stems: stems(of: m), old: m.userReaction, new: new)
        if let tid = m.thoughtID {
            func reward(_ r: String?) -> Float {
                switch r {
                case "❤️"?, "👍"?: return 0.7
                case "😂"?: return 0.6
                case "‼️"?: return 0.5
                case "👎"?: return -1.0
                case "❓"?: return -0.6
                default: return 0
                }
            }
            let delta = reward(new) - reward(m.userReaction)
            if reward(new) < 0, let sid = m.sentenceID, store.sentence(sid)?.byAI == true {
                store.remove(sid)
                appendNote("🗑 Die selbst formulierte Antwort „\(m.text.prefix(60))“ ist aus dem Gedächtnis gelöscht.")
            }
            if delta != 0 {
                SemanticMemory.shared.feedback(thoughtID: tid, reward: delta,
                                               note: "Reaktion \(new ?? "entfernt") \(delta > 0 ? "→ passt" : "→ passt eher nicht")")
            }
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
