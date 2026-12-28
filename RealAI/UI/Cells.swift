import UIKit

/// Fixed dark theme (iOS 12 has no system dark mode, so the colours are set by hand).
enum Theme {
    static let background = UIColor(white: 0.0, alpha: 1)

    /// Pixel font of the chat bubbles and the calendar (Pixelify Sans, SIL Open Font License),
    /// in the style of the Real AI face.
    static func pixel(_ size: CGFloat, italic: Bool = false) -> UIFont {
        guard let base = UIFont(name: "PixelifySans-Regular", size: size) else {
            return italic ? UIFont.italicSystemFont(ofSize: size) : UIFont.systemFont(ofSize: size)
        }
        guard italic else { return base }
        // the pixel font has no italic: slant it
        let matrix = CGAffineTransform(a: 1, b: 0, c: 0.2, d: 1, tx: 0, ty: 0)
        return UIFont(descriptor: base.fontDescriptor.withMatrix(matrix), size: base.pointSize)
    }
    static let surface = UIColor(red: 0.11, green: 0.11, blue: 0.12, alpha: 1)
    static let surfaceHighlight = UIColor(red: 0.20, green: 0.20, blue: 0.22, alpha: 1)
    static let separator = UIColor(white: 0.25, alpha: 1)
    static let text = UIColor.white
    static let secondary = UIColor(red: 0.60, green: 0.60, blue: 0.64, alpha: 1)
    static let accent = UIColor(red: 0.04, green: 0.52, blue: 1.0, alpha: 1)
    static let destructive = UIColor(red: 1.0, green: 0.27, blue: 0.23, alpha: 1)
    static let userBubble = UIColor(red: 0.04, green: 0.52, blue: 1.0, alpha: 1)
    static let aiBubble = UIColor(red: 0.17, green: 0.17, blue: 0.18, alpha: 1)
    static let pill = UIColor(red: 0.26, green: 0.26, blue: 0.28, alpha: 1)
    static let voteActive = UIColor(red: 0.04, green: 0.52, blue: 1.0, alpha: 0.35)

    static func style(_ tableView: UITableView) {
        tableView.backgroundColor = background
        tableView.backgroundView = nil
        tableView.separatorColor = separator
        tableView.indicatorStyle = .white
    }

    static func style(_ cell: UITableViewCell) {
        cell.backgroundColor = surface
        cell.contentView.backgroundColor = surface
        cell.textLabel?.textColor = text
        cell.detailTextLabel?.textColor = secondary
        let selected = UIView()
        selected.backgroundColor = surfaceHighlight
        cell.selectedBackgroundView = selected
    }

    static func styleHeaderFooter(_ view: UIView) {
        if let v = view as? UITableViewHeaderFooterView {
            v.textLabel?.textColor = secondary
        }
    }

    static func styleNavigationBar(_ bar: UINavigationBar) {
        bar.barStyle = .black
        bar.isTranslucent = true
        bar.tintColor = accent
        bar.titleTextAttributes = [.foregroundColor: text]
    }
}

// MARK: - Chat bubble

final class BubbleCell: UITableViewCell {
    static let reuseID = "BubbleCell"

    private let header = UILabel()
    private let bubble = UIView()
    private let stack = UIStackView()
    private let photo = UIImageView()
    private let label = UILabel()
    private let reactionButton = UIButton(type: .custom)
    private let footer = UIStackView()
    private let upButton = UIButton(type: .system)
    private let downButton = UIButton(type: .system)
    private let thoughtButton = UIButton(type: .system)
    private let caption = UILabel()

    private var maxWidth: NSLayoutConstraint!
    private var bubbleLeading: NSLayoutConstraint!
    private var bubbleTrailing: NSLayoutConstraint!
    private var footerLeading: NSLayoutConstraint!
    private var footerTrailing: NSLayoutConstraint!
    private var headerTop: NSLayoutConstraint!
    private var headerGap: NSLayoutConstraint!
    private var reactionLeading: NSLayoutConstraint!
    private var reactionTrailing: NSLayoutConstraint!
    private var photoWidth: NSLayoutConstraint!
    private var photoHeight: NSLayoutConstraint!
    private var insetTop: NSLayoutConstraint!
    private var insetBottom: NSLayoutConstraint!
    private var insetLeading: NSLayoutConstraint!
    private var insetTrailing: NSLayoutConstraint!

    var onUp: (() -> Void)?
    var onDown: (() -> Void)?
    var onTap: (() -> Void)?
    var onLongPress: ((UIView) -> Void)?
    var onReactionTap: ((UIView) -> Void)?
    var onThought: (() -> Void)?
    /// swipe right = +1 (fits), swipe left = -1 (does not fit); only for AI bubbles
    var onSwipe: ((Int) -> Void)?
    /// tap on the mood face next to one of your messages
    var onMoodTap: ((UIView) -> Void)?
    private let moodButton = UIButton(type: .custom)
    private var swipeColor: UIColor?
    private var passed = false
    private let haptic = UIImpactFeedbackGenerator(style: .medium)

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.delegate = self
        contentView.addGestureRecognizer(pan)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        selectionStyle = .none

        header.translatesAutoresizingMaskIntoConstraints = false
        header.font = Theme.pixel(12)
        header.textColor = Theme.secondary
        header.textAlignment = .center
        contentView.addSubview(header)

        bubble.translatesAutoresizingMaskIntoConstraints = false
        bubble.layer.cornerRadius = 18
        bubble.layer.masksToBounds = true
        bubble.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(bubbleTapped)))
        let press = UILongPressGestureRecognizer(target: self, action: #selector(bubblePressed(_:)))
        press.minimumPressDuration = 0.4
        bubble.addGestureRecognizer(press)
        contentView.addSubview(bubble)

        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        bubble.addSubview(stack)

        photo.contentMode = .scaleAspectFill
        photo.clipsToBounds = true
        photo.layer.cornerRadius = 15
        stack.addArrangedSubview(photo)

        label.numberOfLines = 0
        label.font = Theme.pixel(16)
        label.textColor = Theme.text
        label.setContentHuggingPriority(.required, for: .horizontal)
        stack.addArrangedSubview(label)

        reactionButton.translatesAutoresizingMaskIntoConstraints = false
        reactionButton.titleLabel?.font = UIFont.systemFont(ofSize: 15)
        reactionButton.backgroundColor = Theme.pill
        reactionButton.contentEdgeInsets = UIEdgeInsets(top: 3, left: 7, bottom: 3, right: 7)
        reactionButton.layer.cornerRadius = 14
        reactionButton.layer.borderWidth = 2
        reactionButton.layer.borderColor = Theme.background.cgColor
        reactionButton.addTarget(self, action: #selector(reactionTapped), for: .touchUpInside)
        contentView.addSubview(reactionButton)

        footer.translatesAutoresizingMaskIntoConstraints = false
        footer.axis = .horizontal
        footer.spacing = 4
        footer.alignment = .center
        contentView.addSubview(footer)

        for btn in [upButton, downButton] {
            btn.titleLabel?.font = UIFont.systemFont(ofSize: 13)
            btn.contentEdgeInsets = UIEdgeInsets(top: 3, left: 8, bottom: 3, right: 8)
            btn.layer.cornerRadius = 11
            btn.layer.masksToBounds = true
            footer.addArrangedSubview(btn)
        }
        upButton.setTitle("👍", for: .normal)
        downButton.setTitle("👎", for: .normal)
        upButton.addTarget(self, action: #selector(upTapped), for: .touchUpInside)
        downButton.addTarget(self, action: #selector(downTapped), for: .touchUpInside)

        thoughtButton.setTitle("💭", for: .normal)
        thoughtButton.titleLabel?.font = UIFont.systemFont(ofSize: 13)
        thoughtButton.contentEdgeInsets = UIEdgeInsets(top: 3, left: 6, bottom: 3, right: 6)
        thoughtButton.addTarget(self, action: #selector(thoughtTapped), for: .touchUpInside)
        footer.addArrangedSubview(thoughtButton)

        caption.font = Theme.pixel(11)
        caption.textColor = Theme.secondary
        footer.addArrangedSubview(caption)

        maxWidth = bubble.widthAnchor.constraint(lessThanOrEqualToConstant: 520)
        // mood face (left of your bubble)
        moodButton.translatesAutoresizingMaskIntoConstraints = false
        moodButton.imageView?.contentMode = .scaleAspectFit
        moodButton.addTarget(self, action: #selector(moodTapped), for: .touchUpInside)
        moodButton.isHidden = true
        contentView.addSubview(moodButton)
        NSLayoutConstraint.activate([
            moodButton.trailingAnchor.constraint(equalTo: bubble.leadingAnchor, constant: -4),
            moodButton.centerYAnchor.constraint(equalTo: bubble.centerYAnchor),
            moodButton.widthAnchor.constraint(equalToConstant: 30),
            moodButton.heightAnchor.constraint(equalToConstant: 26)
        ])
        bubbleLeading = bubble.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14)
        bubbleTrailing = bubble.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14)
        footerLeading = footer.leadingAnchor.constraint(equalTo: bubble.leadingAnchor, constant: 4)
        footerTrailing = footer.trailingAnchor.constraint(equalTo: bubble.trailingAnchor, constant: -4)
        headerTop = header.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4)
        headerGap = bubble.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 0)
        reactionLeading = reactionButton.centerXAnchor.constraint(equalTo: bubble.leadingAnchor, constant: 2)
        reactionTrailing = reactionButton.centerXAnchor.constraint(equalTo: bubble.trailingAnchor, constant: -2)
        photoWidth = photo.widthAnchor.constraint(equalToConstant: 220)
        photoHeight = photo.heightAnchor.constraint(equalToConstant: 220)
        photoWidth.priority = .required
        photoHeight.priority = .required
        insetTop = stack.topAnchor.constraint(equalTo: bubble.topAnchor, constant: 9)
        insetBottom = bubble.bottomAnchor.constraint(equalTo: stack.bottomAnchor, constant: 9)
        insetLeading = stack.leadingAnchor.constraint(equalTo: bubble.leadingAnchor, constant: 14)
        insetTrailing = bubble.trailingAnchor.constraint(equalTo: stack.trailingAnchor, constant: 14)

        NSLayoutConstraint.activate([
            headerTop, headerGap,
            header.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12),
            header.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12),
            bubble.leadingAnchor.constraint(greaterThanOrEqualTo: contentView.leadingAnchor, constant: 14),
            bubble.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -14),
            maxWidth,
            insetTop, insetBottom, insetLeading, insetTrailing,
            photoWidth, photoHeight,
            reactionButton.centerYAnchor.constraint(equalTo: bubble.topAnchor, constant: 0),
            footer.topAnchor.constraint(equalTo: bubble.bottomAnchor, constant: 2),
            footer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4),
            footer.leadingAnchor.constraint(greaterThanOrEqualTo: contentView.leadingAnchor, constant: 12),
            footer.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -12)
        ])
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        onUp = nil
        onDown = nil
        onMoodTap = nil
        moodButton.isHidden = true
        onTap = nil
        onLongPress = nil
        onReactionTap = nil
        onThought = nil
        onSwipe = nil
        bubble.transform = .identity
        photo.image = nil
    }

    /// vote: nil hides the 👍/👎 buttons (your own bubbles); otherwise your current vote (-1, 0, +1).
    func configure(text: String, image: UIImage?, isUser: Bool, vote: Int?, captionText: String?,
                   headerText: String?, reactions: String?, maxBubbleWidth: CGFloat, showThought: Bool = false,
                   italic: Bool = false, mood: Int? = nil, moodCorrected: Bool = false) {
        thoughtButton.isHidden = !showThought
        if let m = mood, isUser {
            moodButton.setImage(MoodFace.image(level: m, size: moodCorrected ? 24 : 21), for: .normal)
            moodButton.alpha = moodCorrected ? 1 : 0.85
            moodButton.isHidden = false
        } else {
            moodButton.isHidden = true
        }
        label.font = Theme.pixel(16, italic: italic)
        header.text = headerText
        header.isHidden = (headerText == nil)
        headerTop.constant = headerText == nil ? 2 : 12
        headerGap.constant = (headerText == nil ? 2 : 8) + (reactions == nil ? 0 : 12)

        bubble.backgroundColor = isUser ? Theme.userBubble : Theme.aiBubble
        maxWidth.constant = maxBubbleWidth

        if let img = image {
            photo.isHidden = false
            label.isHidden = true
            photo.image = img
            // keep the picture's own proportions: at most 230 wide and 300 high
            let maxW = min(230, maxBubbleWidth - 6), maxH: CGFloat = 300
            let iw = max(1, img.size.width), ih = max(1, img.size.height)
            let scale = min(maxW / iw, maxH / ih)
            photoWidth.constant = max(60, floor(iw * scale))
            photoHeight.constant = max(60, floor(ih * scale))
            photoWidth.isActive = true
            photoHeight.isActive = true
            setInsets(vertical: 3, horizontal: 3)
        } else {
            photo.isHidden = true
            // a hidden photo must not keep the bubble 220 pt wide: the bubble is only as wide as the text
            photoWidth.isActive = false
            photoHeight.isActive = false
            label.isHidden = false
            label.text = text
            setInsets(vertical: 9, horizontal: 14)
        }

        bubbleLeading.isActive = false
        bubbleTrailing.isActive = false
        footerLeading.isActive = false
        footerTrailing.isActive = false
        reactionLeading.isActive = false
        reactionTrailing.isActive = false
        if isUser {
            bubbleTrailing.isActive = true
            footerTrailing.isActive = true
            reactionLeading.isActive = true
        } else {
            bubbleLeading.isActive = true
            footerLeading.isActive = true
            reactionTrailing.isActive = true
        }

        reactionButton.isHidden = (reactions == nil)
        reactionButton.setTitle(reactions, for: .normal)

        // no thumbs any more: swipe right = fits (green), swipe left = does not fit (red)
        upButton.isHidden = true
        downButton.isHidden = true
        thoughtButton.isHidden = true      // the thought is in the long-press menu
        if let v = vote, v != 0 {
            bubble.backgroundColor = v == 1 ? UIColor(red: 0.13, green: 0.42, blue: 0.24, alpha: 1)
                                            : UIColor(red: 0.50, green: 0.15, blue: 0.16, alpha: 1)
        }
        caption.text = captionText
        caption.isHidden = (captionText == nil)
        footer.isHidden = (captionText == nil)
    }

    private func setInsets(vertical: CGFloat, horizontal: CGFloat) {
        insetTop.constant = vertical
        insetBottom.constant = vertical
        insetLeading.constant = horizontal
        insetTrailing.constant = horizontal
    }

    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard let pan = g as? UIPanGestureRecognizer else { return true }
        guard onSwipe != nil else { return false }
        let v = pan.velocity(in: contentView)
        return abs(v.x) > abs(v.y) * 1.5
    }

    @objc private func panned(_ g: UIPanGestureRecognizer) {
        let dx = max(-110, min(110, g.translation(in: contentView).x))
        let threshold: CGFloat = 70
        switch g.state {
        case .began:
            swipeColor = bubble.backgroundColor
            passed = false
            haptic.prepare()
        case .changed:
            bubble.transform = CGAffineTransform(translationX: dx, y: 0)
            let over = abs(dx) >= threshold
            if over != passed {
                passed = over
                if over { haptic.impactOccurred() }
            }
            if over {
                bubble.backgroundColor = dx > 0 ? UIColor(red: 0.13, green: 0.42, blue: 0.24, alpha: 1)
                                                : UIColor(red: 0.50, green: 0.15, blue: 0.16, alpha: 1)
            } else {
                bubble.backgroundColor = swipeColor
            }
        default:
            let value = passed && g.state == .ended ? (dx > 0 ? 1 : -1) : 0
            UIView.animate(withDuration: 0.2) { self.bubble.transform = .identity }
            if value != 0 { onSwipe?(value) } else { bubble.backgroundColor = swipeColor }
            passed = false
        }
    }

    @objc private func moodTapped() { onMoodTap?(moodButton) }

    @objc private func upTapped() { onUp?() }
    @objc private func thoughtTapped() { onThought?() }
    @objc private func downTapped() { onDown?() }
    @objc private func bubbleTapped() { onTap?() }
    @objc private func reactionTapped() { onReactionTap?(reactionButton) }
    @objc private func bubblePressed(_ g: UILongPressGestureRecognizer) {
        if g.state == .began { onLongPress?(bubble) }
    }
}

// MARK: - Typing indicator

final class TypingCell: UITableViewCell {
    static let reuseID = "TypingCell"

    private let status = UILabel()
    private let preview = UILabel()
    private let dotStack = UIStackView()

    func setStatus(_ text: String?) {
        status.text = text
    }

    /// Shows the first word of the coming answer ("Ich …") instead of the dots.
    func setPreview(_ text: String?) {
        preview.text = text
        let show = text != nil
        guard preview.isHidden == show else { return }
        UIView.transition(with: contentView, duration: 0.2, options: .transitionCrossDissolve, animations: {
            self.preview.isHidden = !show
            self.dotStack.isHidden = show
        }, completion: nil)
    }

    private let dots: [UIView] = (0..<3).map { _ in UIView() }

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        selectionStyle = .none

        let bubble = UIView()
        bubble.translatesAutoresizingMaskIntoConstraints = false
        bubble.backgroundColor = Theme.aiBubble
        bubble.layer.cornerRadius = 18
        contentView.addSubview(bubble)

        status.translatesAutoresizingMaskIntoConstraints = false
        status.font = UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        status.textColor = Theme.secondary
        contentView.addSubview(status)

        let content = UIStackView()
        content.translatesAutoresizingMaskIntoConstraints = false
        content.axis = .horizontal
        content.alignment = .center
        bubble.addSubview(content)

        let stack = dotStack
        stack.axis = .horizontal
        stack.spacing = 5
        stack.alignment = .center
        content.addArrangedSubview(stack)

        preview.font = Theme.pixel(16, italic: true)
        preview.textColor = Theme.secondary
        preview.isHidden = true
        content.addArrangedSubview(preview)

        for d in dots {
            d.translatesAutoresizingMaskIntoConstraints = false
            d.backgroundColor = UIColor(white: 0.62, alpha: 1)
            d.layer.cornerRadius = 4
            stack.addArrangedSubview(d)
            d.widthAnchor.constraint(equalToConstant: 8).isActive = true
            d.heightAnchor.constraint(equalToConstant: 8).isActive = true
        }

        NSLayoutConstraint.activate([
            bubble.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
            bubble.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4),
            bubble.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12),
            status.leadingAnchor.constraint(equalTo: bubble.trailingAnchor, constant: 10),
            status.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -12),
            status.centerYAnchor.constraint(equalTo: bubble.centerYAnchor),
            content.topAnchor.constraint(equalTo: bubble.topAnchor, constant: 9),
            content.bottomAnchor.constraint(equalTo: bubble.bottomAnchor, constant: -9),
            content.heightAnchor.constraint(greaterThanOrEqualToConstant: 20),
            content.leadingAnchor.constraint(equalTo: bubble.leadingAnchor, constant: 16),
            content.trailingAnchor.constraint(equalTo: bubble.trailingAnchor, constant: -16)
        ])
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    func startAnimating() {
        for (i, d) in dots.enumerated() {
            d.layer.removeAllAnimations()
            d.alpha = 0.25
            UIView.animate(withDuration: 0.5,
                           delay: 0.18 * Double(i),
                           options: [.repeat, .autoreverse, .allowUserInteraction],
                           animations: { d.alpha = 1.0 },
                           completion: nil)
        }
    }
}

// MARK: - Centered note

final class NoteCell: UITableViewCell {
    static let reuseID = "NoteCell"

    private let label = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        selectionStyle = .none

        label.translatesAutoresizingMaskIntoConstraints = false
        label.numberOfLines = 0
        label.textAlignment = .center
        label.font = Theme.pixel(12)
        label.textColor = Theme.secondary
        contentView.addSubview(label)

        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 8),
            label.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -8),
            label.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 28),
            label.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -28)
        ])
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    func configure(text: String) {
        label.text = text
    }
}

// MARK: - Date formatting (iMessage style)

enum ChatDates {
    private static let de = Locale(identifier: "de_DE")

    private static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = de
        f.dateFormat = format
        return f
    }

    private static let timeFormatter = formatter("HH:mm")
    private static let weekdayFormatter = formatter("EEEE")
    private static let dateFormatter = formatter("EEE, d. MMM")
    private static let fullFormatter = formatter("d. MMM yyyy")

    static func time(_ d: Date) -> String {
        return timeFormatter.string(from: d)
    }

    static func header(_ d: Date) -> String {
        let cal = Calendar.current
        let t = time(d)
        if cal.isDateInToday(d) { return "Heute \(t)" }
        if cal.isDateInYesterday(d) { return "Gestern \(t)" }
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: d), to: cal.startOfDay(for: Date())).day ?? 99
        if days < 7 { return "\(weekdayFormatter.string(from: d)) \(t)" }
        if cal.component(.year, from: d) == cal.component(.year, from: Date()) {
            return "\(dateFormatter.string(from: d)) um \(t)"
        }
        return "\(fullFormatter.string(from: d)) um \(t)"
    }
}
