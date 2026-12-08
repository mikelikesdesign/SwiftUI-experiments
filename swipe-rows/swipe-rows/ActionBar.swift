//
//  ActionBar.swift
//  swipe rows
//
//  A bar of things to do, floating on glass over the foot of the list.
//  The buttons are there to be looked at: they press, and do nothing.
//

import UIKit

final class ActionBar: UIView {
    static let height: CGFloat = 58
    static let width: CGFloat = 236

    private let glass: UIVisualEffectView
    private var buttons: [UIButton] = []

    override init(frame: CGRect) {
        let effect = UIGlassEffect(style: .regular)
        effect.isInteractive = true
        glass = UIVisualEffectView(effect: effect)
        super.init(frame: frame)

        glass.cornerConfiguration = .capsule()
        addSubview(glass)

        for name in ["plus", "magnifyingglass", "person"] {
            var look = UIButton.Configuration.plain()
            look.image = UIImage(
                systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .medium)
            )
            look.baseForegroundColor = .label
            let button = UIButton(configuration: look)
            glass.contentView.addSubview(button)
            buttons.append(button)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        glass.frame = bounds
        let inset: CGFloat = 10
        let each = (bounds.width - inset * 2) / CGFloat(buttons.count)
        for (index, button) in buttons.enumerated() {
            button.bounds = CGRect(x: 0, y: 0, width: min(each, bounds.height), height: min(each, bounds.height))
            button.center = CGPoint(x: inset + each * (CGFloat(index) + 0.5), y: bounds.midY)
        }
    }
}
