//
//  RowView.swift
//  swipe rows
//
//  One message in the list. It can be slid aside to show what is under it.
//

import UIKit

final class RowView: UIView {
    static let height: CGFloat = 88

    /// How far it has been slid aside; to the left is less than nothing.
    var slide: CGFloat = 0 {
        didSet { transform = CGAffineTransform(translationX: slide, y: 0) }
    }

    private let dot = UIView()
    private let sender = UILabel()
    private let when = UILabel()
    private let opening = UILabel()
    private let rule = UIView()

    init(message: Message) {
        super.init(frame: .zero)
        backgroundColor = .systemBackground

        dot.backgroundColor = .tintColor
        dot.layer.cornerRadius = 5
        dot.isHidden = !message.isUnread
        addSubview(dot)

        sender.text = message.sender
        sender.font = .systemFont(ofSize: 17, weight: .semibold)
        addSubview(sender)

        when.text = message.when
        when.font = .systemFont(ofSize: 15)
        when.textColor = .secondaryLabel
        when.textAlignment = .right
        addSubview(when)

        opening.text = message.opening
        opening.font = .systemFont(ofSize: 15)
        opening.textColor = .secondaryLabel
        opening.numberOfLines = 2
        addSubview(opening)

        rule.backgroundColor = .separator
        addSubview(rule)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let left: CGFloat = 32
        let width = bounds.width - left - 18
        dot.frame = CGRect(x: 12, y: 19, width: 10, height: 10)
        when.frame = CGRect(x: bounds.width - 18 - 90, y: 12, width: 90, height: 22)
        sender.frame = CGRect(x: left, y: 12, width: width - 96, height: 22)
        // One line or two, starting at the same height either way.
        let fitted = opening.sizeThatFits(CGSize(width: width, height: 40))
        opening.frame = CGRect(x: left, y: 37, width: width, height: min(fitted.height, 40))
        let hairline = 1 / max(traitCollection.displayScale, 1)
        rule.frame = CGRect(x: left, y: bounds.height - hairline, width: bounds.width - left, height: hairline)
    }
}
