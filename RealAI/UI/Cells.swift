import UIKit

/// Fixed dark theme (iOS 12 has no system dark mode, so the colours are set by hand).
enum Theme {
    static let background = UIColor(white: 0.0, alpha: 1)
    static let surface = UIColor(red: 0.11, green: 0.11, blue: 0.12, alpha: 1)
    static let surfaceHighlight = UIColor(red: 0.20, green: 0.20, blue: 0.22, alpha: 1)
    static let separator = UIColor(white: 0.25, alpha: 1)
    static let text = UIColor.white
    static let secondary = UIColor(red: 0.60, green: 0.60, blue: 0.64, alpha: 1)
    static let accent = UIColor(red: 0.04, green: 0.52, blue: 1.0, alpha: 1)
    static let destructive = UIColor(red: 1.0, green: 0.27, blue: 0.23, alpha: 1)
    static let userBubble = UIColor(red: 0.04, green: 0.52, blue: 1.0, alpha: 1)
    static let aiBubble = UIColor(red: 0.17, green: 0.17, blue: 0.18, alpha: 1)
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
    private let label = UILabel()
    private let footer = UIStackView()
    private let upButton = UIButton(type: .system)
    private let downButton = UIButton(type: .system)
    private let caption = UILabel()

    private var maxWidth: NSLayoutConstraint!
    private var headerTop: NSLayoutConstraint!
    private var headerGap: NSLayoutConstraint!
    private var bubbleLeading: NSLayoutConstraint!
    private var bubbleTrailing: NSLayoutConstraint!
    private var footerLeading: NSLayoutConstraint!
    private var footerTrailing: NSLayoutConstraint!

    var onUp: (() -> Void)?
    var onDown: (() -> Void)?
    var onTap: (() -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        selectionStyle = .none

        header.translatesAutoresizingMaskIntoConstraints = false
        header.font = UIFont.systemFont(ofSize: 11, weight: .medium)
        header.textColor = Theme.secondary
        header.textAlignment = .center
        contentView.addSubview(header)

        bubble.translatesAutoresizingMaskIntoConstraints = false
        bubble.layer.cornerRadius = 18
        bubble.layer.masksToBounds = true
        bubble.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(bubbleTapped)))
        contentView.addSubview(bubble)

        label.translatesAutoresizingMaskIntoConstraints = false
        label.numberOfLines = 0
        label.font = UIFont.systemFont(ofSize: 16)
        bubble.addSubview(label)

        footer.translatesAutoresizingMaskIntoConstraints = false
        footer.axis = .horizontal
        footer.spacing = 4
        footer.alignment = .center
        contentView.addSubview(footer)

        for b in [upButton, downButton] {
            b.titleLabel?.font = UIFont.systemFont(ofSize: 13)
            b.contentEdgeInsets = UIEdgeInsets(top: 3, left: 8, bottom: 3, right: 8)
            b.layer.cornerRadius = 11
            b.layer.masksToBounds = true
            footer.addArrangedSubview(b)
        }
        upButton.addTarget(self, action: #selector(upTapped), for: .touchUpInside)
        downButton.addTarget(self, action: #selector(downTapped), for: .touchUpInside)

        caption.font = UIFont.systemFont(ofSize: 11)
        caption.textColor = Theme.secondary
        caption.numberOfLines = 1
        footer.addArrangedSubview(caption)

        maxWidth = bubble.widthAnchor.constraint(lessThanOrEqualToConstant: 520)
        bubbleLeading = bubble.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12)
        bubbleTrailing = bubble.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12)
        footerLeading = footer.leadingAnchor.constraint(equalTo: bubble.leadingAnchor, constant: 4)
        footerTrailing = footer.trailingAnchor.constraint(equalTo: bubble.trailingAnchor, constant: -4)

        headerTop = header.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4)
        headerGap = bubble.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 0)

        NSLayoutConstraint.activate([
            headerTop,
            headerGap,
            header.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12),
            header.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12),
            bubble.leadingAnchor.constraint(greaterThanOrEqualTo: contentView.leadingAnchor, constant: 12),
            bubble.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -12),
            maxWidth,
            label.topAnchor.constraint(equalTo: bubble.topAnchor, constant: 9),
            label.bottomAnchor.constraint(equalTo: bubble.bottomAnchor, constant: -9),
            label.leadingAnchor.constraint(equalTo: bubble.leadingAnchor, constant: 14),
            label.trailingAnchor.constraint(equalTo: bubble.trailingAnchor, constant: -14),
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
        onTap = nil
    }

    /// `votes` = nil hides the vote buttons (fragments, deleted sentences).
    func configure(text: String, isUser: Bool, votes: (up: Int, down: Int, mine: Int)?,
                   captionText: String?, headerText: String?, maxBubbleWidth: CGFloat) {
        header.text = headerText
        header.isHidden = (headerText == nil)
        headerTop.constant = headerText == nil ? 4 : 12
        headerGap.constant = headerText == nil ? 0 : 8
        label.text = text
        label.textColor = Theme.text
        bubble.backgroundColor = isUser ? Theme.userBubble : Theme.aiBubble
        maxWidth.constant = maxBubbleWidth

        bubbleLeading.isActive = false
        bubbleTrailing.isActive = false
        footerLeading.isActive = false
        footerTrailing.isActive = false
        if isUser {
            bubbleTrailing.isActive = true
            footerTrailing.isActive = true
        } else {
            bubbleLeading.isActive = true
            footerLeading.isActive = true
        }

        if let v = votes {
            upButton.isHidden = false
            downButton.isHidden = false
            style(upButton, title: "👍 \(v.up)", active: v.mine == 1)
            style(downButton, title: "👎 \(v.down)", active: v.mine == -1)
        } else {
            upButton.isHidden = true
            downButton.isHidden = true
        }
        caption.text = captionText
        caption.isHidden = (captionText == nil)
        footer.isHidden = (votes == nil && captionText == nil)
    }

    private func style(_ button: UIButton, title: String, active: Bool) {
        button.setTitle(title, for: .normal)
        button.setTitleColor(Theme.secondary, for: .normal)
        button.backgroundColor = active ? Theme.voteActive : UIColor.clear
    }

    @objc private func upTapped() { onUp?() }
    @objc private func downTapped() { onDown?() }
    @objc private func bubbleTapped() { onTap?() }
}

// MARK: - Typing indicator

final class TypingCell: UITableViewCell {
    static let reuseID = "TypingCell"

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

        let stack = UIStackView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .horizontal
        stack.spacing = 5
        stack.alignment = .center
        bubble.addSubview(stack)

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
            stack.topAnchor.constraint(equalTo: bubble.topAnchor, constant: 15),
            stack.bottomAnchor.constraint(equalTo: bubble.bottomAnchor, constant: -15),
            stack.leadingAnchor.constraint(equalTo: bubble.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: bubble.trailingAnchor, constant: -16)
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
        label.font = UIFont.systemFont(ofSize: 12)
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
