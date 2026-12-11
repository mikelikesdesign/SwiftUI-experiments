//
//  KeyboardPrototypeViewController.swift
//  keyboard delete
//
//  Created by Codex on 5/9/26.
//

import SwiftUI
import UIKit

/// The comet trail behind the scrub caret: `head` is the caret's center,
/// `tail` lags behind it and catches up when the caret stops.
@Observable
final class CaretTrailModel {
    var head: CGPoint = .zero
    var tail: CGPoint = .zero
    var height: CGFloat = 0
}

/// Draws the trail with the `caretTrail` shader in CaretTrail.metal. Sits behind
/// the text, so glyphs stay crisp on top of the streak.
struct CaretTrailView: View {
    let model: CaretTrailModel
    let tint: Color
    var strength: Float = 0.75

    var body: some View {
        // Read state here so the Sendable visualEffect closure captures values.
        let head = model.head
        let tail = model.tail
        let height = Float(model.height)
        let tint = tint
        let strength = strength
        Rectangle()
            .fill(.white)
            .visualEffect { content, _ in
                content.colorEffect(
                    ShaderLibrary.caretTrail(
                        .float2(head),
                        .float2(tail),
                        .float(height),
                        .color(tint),
                        .float(strength)
                    )
                )
            }
            .allowsHitTesting(false)
    }
}

/// State for the scrub hint. Owned by the UIKit controller, rendered by SwiftUI.
@Observable
final class ScrubHUDModel {
    var isHintVisible = true
}

/// A single centered hint shown when a scrub starts. It fades out once text is
/// marked for deletion; the faded preview speaks for itself.
struct ScrubHUDView: View {
    let model: ScrubHUDModel
    let color: Color

    var body: some View {
        Text("Drag around to delete")
            .font(.system(size: 22, weight: .semibold))
            .multilineTextAlignment(.center)
            .foregroundStyle(color)
            .opacity(model.isHintVisible ? 1 : 0)
            .animation(.smooth(duration: 0.2), value: model.isHintVisible)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(false)
    }
}

final class KeyboardPrototypeViewController: UIViewController {
    private final class PrototypeTextView: UITextView {
        var overrideCaretRect: CGRect? {
            didSet {
                guard overrideCaretRect != oldValue else { return }
                setNeedsDisplay()
            }
        }

        override func caretRect(for position: UITextPosition) -> CGRect {
            overrideCaretRect ?? super.caretRect(for: position)
        }

        /// Where UIKit itself would draw the caret, ignoring any override.
        func systemCaretRect(for position: UITextPosition) -> CGRect {
            super.caretRect(for: position)
        }
    }

    private enum ScrubAxis {
        case inline
        case line
    }

    private struct LineDeletePreview {
        let range: NSRange
        let caretLocation: Int
        let caretOverrideRect: CGRect?
        var lineCount: Int = 0
    }

    private struct LineStartAdjustment {
        let rangeStart: Int
        let caretLocation: Int
        let caretOverrideRect: CGRect?
    }

    private let textBackgroundColor = UIColor.white
    private let textForegroundColor = UIColor(red: 0.10, green: 0.10, blue: 0.12, alpha: 1)
    private let normalCaretColor = UIColor.black
    private let scrubCaretColor = UIColor(red: 1.00, green: 0.27, blue: 0.27, alpha: 1)
    private let textFont = UIFont.systemFont(ofSize: 19, weight: .regular)
    private let keyboardBackgroundColor = UIColor.white
    private let keyBackgroundColor = UIColor(red: 0.91, green: 0.92, blue: 0.94, alpha: 1)
    private let functionKeyBackgroundColor = UIColor(red: 0.91, green: 0.92, blue: 0.94, alpha: 1)
    private let keyTextColor = UIColor(red: 0.05, green: 0.06, blue: 0.08, alpha: 1)

    private let textView = PrototypeTextView()
    private let keyboardContainer = UIView()
    private let deletePill = UIControl()
    private let deleteButton = UIButton(type: .system)
    private let scrubCaretView = UIView()
    private let trailModel = CaretTrailModel()
    private lazy var caretTrailHost = UIHostingController(
        rootView: CaretTrailView(model: trailModel, tint: Color(uiColor: scrubCaretColor))
    )
    private var trailTail = CGPoint.zero
    /// How quickly the trail's tail catches the caret (seconds). Longer = longer trail.
    private let caretTrailLag: CFTimeInterval = 0.32
    /// How quickly the red caret glides to a new position (seconds to cover ~63%).
    private let scrubCaretGlideTime: CFTimeInterval = 0.05
    private var scrubCaretTargetFrame: CGRect?
    private let hudModel = ScrubHUDModel()
    private lazy var scrubHUDHost = UIHostingController(
        rootView: ScrubHUDView(model: hudModel, color: Color(uiColor: keyTextColor))
    )

    private var scrubInlineWordStarts: [Int] = []
    private var pendingLineCount = 0

    private var firstRowButtons: [UIButton] = []
    private var secondRowButtons: [UIButton] = []
    private var thirdRowLetterButtons: [UIButton] = []
    private var allKeyButtons: [UIButton] = []
    private var keyGlyphViews: [UIView] = []
    private var textValueByButton: [UIButton: String] = [:]

    private var shiftButton: UIButton?
    private var numbersButton: UIButton?
    private var emojiButton: UIButton?
    private var spaceButton: UIButton?
    private var returnButton: UIButton?

    private var normalizedScrub: CGFloat = 0
    private var deleteCenter = CGPoint.zero
    private var scrubDistance: CGFloat = 270
    private var scrubStartLocation = CGPoint.zero
    private var smoothedScrubLocation = CGPoint.zero
    private var axisReferenceLocation = CGPoint.zero
    private var scrubAxis: ScrubAxis = .inline
    private var isScrubbing = false
    private var isShifted = false
    private var collapsedDeleteFrame = CGRect.zero
    private var scrubStartSelectedRange: NSRange?
    private var scrubInlineDeleteRange: NSRange?
    private var scrubLineDeleteRange: NSRange?
    private var scrubLineStartLocations: [Int] = []
    private var pendingDeleteRange: NSRange?
    private var isScrubCaretPositionLocked = false

    // Scrub updates are driven by a display link so preview work happens at most
    // once per frame, decoupled from the uneven gesture event delivery rate.
    private var scrubDisplayLink: CADisplayLink?
    private var latestScrubTouchLocation = CGPoint.zero
    private var lastProcessedScrubLocation: CGPoint?
    private var appliedPreviewRange = NSRange(location: 0, length: 0)

    // Keyboard metrics. One horizontal gap, one row gap, and corner radii that nest:
    // the container radius is the key radius plus the inset around the keys, so the
    // corner keys sit concentrically inside the keyboard's corners.
    private let keyHeight: CGFloat = 45
    private let keyGap: CGFloat = 6
    private let rowGap: CGFloat = 12
    private let keySideInset: CGFloat = 8
    private let keyboardTopInset: CGFloat = 8
    private let keyboardBottomInset: CGFloat = 12
    private let keyCornerRadius: CGFloat = 10
    private let modifierKeyWidthRatio: CGFloat = 1.5
    private var keyboardHeightConstraint: NSLayoutConstraint?

    private var keyboardCornerRadius: CGFloat {
        keyCornerRadius + keySideInset
    }

    private var keyboardContentHeight: CGFloat {
        keyboardTopInset + (keyHeight * 4) + (rowGap * 3) + keyboardBottomInset
    }

    private var hairline: CGFloat {
        1 / max(1, traitCollection.displayScale)
    }
    private let previewTextAlpha: CGFloat = 0.30
    private let fullDeleteThreshold: CGFloat = 1
    private let legacyFullDeleteTargetOffset: CGFloat = 29
    private let axisSwitchThreshold: CGFloat = 16
    private let lineScrubActivationDistance: CGFloat = 14
    // In line mode, the finger can drift this far left of the delete key and still
    // keep the line above the deleted block whole.
    private let lineKeepSnapRadius: CGFloat = 24
    // Sliding left, the last stretch before the end of travel takes the whole line,
    // so you can head up to the line above without hunting for the exact start.
    private let inlineWholeLineSnapRadius: CGFloat = 40
    // Starting just below a line: how far the "right after the line above" spot
    // reaches, and how close to the delete key you return to the next line.
    private let lineBreakCatchRadius: CGFloat = 32
    private let lineBreakReleaseDistance: CGFloat = 8
    // Line mode: each line costs a fixed distance inside the keyboard, then the
    // rate accelerates once the finger leaves the keyboard's top edge.
    private let pointsPerLineStep: CGFloat = 30
    private let lineAccelerationDistance: CGFloat = 120
    // Word starts within this many points of the finger's mapped position pull the
    // deletion edge onto them, so whole words are easy to land on.
    private let wordSnapRadius: CGFloat = 9
    private let scrubKeyAlpha: CGFloat = 0.6
    private let scrubLocationSmoothing: CGFloat = 0.34
    private let scrubCaretTransitionDuration: TimeInterval = 0.16
    private let scrubCaretShadowOpacity: Float = 0.18
    private let scrubCaretShadowRadius: CGFloat = 2.5
    private let scrubCaretShadowOffset = CGSize(width: 0, height: 1.4)
    private let textInset = UIEdgeInsets(top: 92, left: 24, bottom: 150, right: 24)

    private var defaultTypingAttributes: [NSAttributedString.Key: Any] {
        [
            .font: textFont,
            .foregroundColor: textForegroundColor
        ]
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = textBackgroundColor

        configureKeyboardContainer()
        configureTextView()
        configureScrubCaretView()
        configureKeyboardKeys()
        configureCaretTrail()
        configureScrubHUD()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        textView.becomeFirstResponder()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        endScrubDeleting(animated: false)
    }

    deinit {
        scrubDisplayLink?.invalidate()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutKeyboard()
        updateScrubGeometry()
        updateScrubCaretView()
    }

    private func configureKeyboardContainer() {
        keyboardContainer.backgroundColor = keyboardBackgroundColor
        keyboardContainer.layer.cornerRadius = keyboardCornerRadius
        keyboardContainer.layer.cornerCurve = .continuous
        keyboardContainer.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        keyboardContainer.layer.borderWidth = hairline
        keyboardContainer.layer.borderColor = UIColor(red: 0.80, green: 0.81, blue: 0.84, alpha: 1).cgColor
        keyboardContainer.clipsToBounds = true
        keyboardContainer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(keyboardContainer)

        let heightConstraint = keyboardContainer.heightAnchor.constraint(equalToConstant: keyboardContentHeight)
        keyboardHeightConstraint = heightConstraint
        NSLayoutConstraint.activate([
            keyboardContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            keyboardContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            keyboardContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            heightConstraint
        ])
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        // Keys keep a fixed rhythm; the home-indicator area is added below them.
        keyboardHeightConstraint?.constant = keyboardContentHeight + view.safeAreaInsets.bottom
    }

    private func configureTextView() {
        textView.text = """
        This prototype explores a more controlled way to delete text. Press the delete button once to remove a single character, or long press it to scrub through text. Drag left and right to preview deletion within the current line, or swipe up and down to preview line deletion.

        In line mode, vertical movement changes the line count and horizontal movement trims the active line. Text that would be deleted has opacity applied, giving you a live preview without removing anything yet. Nothing is deleted until you stop dragging.
        """
        textView.font = textFont
        textView.textColor = textForegroundColor
        textView.backgroundColor = textBackgroundColor
        textView.textContainerInset = textInset
        textView.textContainer.lineFragmentPadding = 0
        textView.contentInsetAdjustmentBehavior = .never
        textView.contentInset = .zero
        textView.scrollIndicatorInsets = .zero
        textView.isEditable = true
        textView.isSelectable = true
        textView.inputView = UIView(frame: .zero)
        textView.tintColor = normalCaretColor
        textView.typingAttributes = defaultTypingAttributes
        textView.selectedRange = NSRange(location: textView.text.count, length: 0)
        textView.autocorrectionType = .no
        textView.autocapitalizationType = .none
        textView.keyboardDismissMode = .none
        textView.showsVerticalScrollIndicator = false
        textView.alwaysBounceVertical = true
        textView.accessibilityIdentifier = "prototypeTextView"
        textView.translatesAutoresizingMaskIntoConstraints = false
        view.insertSubview(textView, belowSubview: keyboardContainer)

        NSLayoutConstraint.activate([
            textView.topAnchor.constraint(equalTo: view.topAnchor),
            textView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            textView.bottomAnchor.constraint(equalTo: keyboardContainer.topAnchor)
        ])
    }

    private func configureScrubCaretView() {
        scrubCaretView.backgroundColor = normalCaretColor
        scrubCaretView.alpha = 0
        scrubCaretView.clipsToBounds = false
        scrubCaretView.isHidden = true
        scrubCaretView.isUserInteractionEnabled = false
        scrubCaretView.layer.shadowColor = UIColor.black.cgColor
        scrubCaretView.layer.shadowOpacity = 0
        scrubCaretView.layer.shadowRadius = 0
        scrubCaretView.layer.shadowOffset = .zero
        view.insertSubview(scrubCaretView, belowSubview: keyboardContainer)
    }

    /// The trail lives behind the text view (whose background is clear), covering
    /// exactly the text area, so it can never draw over the keyboard.
    private func configureCaretTrail() {
        textView.backgroundColor = .clear
        addChild(caretTrailHost)
        caretTrailHost.safeAreaRegions = []
        caretTrailHost.view.backgroundColor = .clear
        caretTrailHost.view.alpha = 0
        caretTrailHost.view.isUserInteractionEnabled = false
        caretTrailHost.view.translatesAutoresizingMaskIntoConstraints = false
        view.insertSubview(caretTrailHost.view, belowSubview: textView)
        caretTrailHost.didMove(toParent: self)

        NSLayoutConstraint.activate([
            caretTrailHost.view.topAnchor.constraint(equalTo: textView.topAnchor),
            caretTrailHost.view.leadingAnchor.constraint(equalTo: textView.leadingAnchor),
            caretTrailHost.view.trailingAnchor.constraint(equalTo: textView.trailingAnchor),
            caretTrailHost.view.bottomAnchor.constraint(equalTo: textView.bottomAnchor)
        ])
    }

    /// Moves the trail's head to the caret and eases the tail after it in both
    /// directions, so jumps between lines leave a streak too.
    private func updateCaretTrail(deltaTime: CFTimeInterval, reset: Bool = false) {
        guard !scrubCaretView.isHidden else { return }
        let caret = scrubCaretView.frame
        let head = view.convert(CGPoint(x: caret.midX, y: caret.midY), to: caretTrailHost.view)

        if reset {
            trailTail = head
        } else {
            let follow = 1 - exp(-max(0, deltaTime) / caretTrailLag)
            trailTail.x += (head.x - trailTail.x) * follow
            trailTail.y += (head.y - trailTail.y) * follow
            if hypot(head.x - trailTail.x, head.y - trailTail.y) < 0.25 {
                trailTail = head
            }
        }

        // Only write on change: @Observable notifies on every set.
        guard head != trailModel.head || trailTail != trailModel.tail || caret.height != trailModel.height else { return }
        trailModel.head = head
        trailModel.tail = trailTail
        trailModel.height = caret.height
    }

    private func configureScrubHUD() {
        addChild(scrubHUDHost)
        scrubHUDHost.safeAreaRegions = []
        scrubHUDHost.view.backgroundColor = .clear
        scrubHUDHost.view.alpha = 0
        scrubHUDHost.view.isUserInteractionEnabled = false
        scrubHUDHost.view.accessibilityIdentifier = "scrubHUD"
        keyboardContainer.addSubview(scrubHUDHost.view)
        scrubHUDHost.didMove(toParent: self)
    }

    private func prepareScrubCaretTransitionFromTypingCaret() {
        scrubCaretView.layer.removeAllAnimations()
        applyScrubCaretStyle(active: false)
        if let frame = currentCaretFrame() {
            applyScrubCaretFrame(frame)
            scrubCaretView.alpha = 1
            scrubCaretView.isHidden = false
        }

        textView.tintColor = .clear
    }

    private func animateScrubCaretIn(animated: Bool) {
        let finalFrame = currentCaretFrame()

        if let finalFrame {
            scrubCaretView.alpha = 1
            scrubCaretView.isHidden = false
            if scrubCaretView.bounds.isEmpty {
                applyScrubCaretFrame(finalFrame)
            }
        }

        guard animated else {
            if let finalFrame {
                applyScrubCaretFrame(finalFrame)
            }
            applyScrubCaretStyle(active: true)
            return
        }

        UIView.animate(
            withDuration: scrubCaretTransitionDuration,
            delay: 0,
            options: [.beginFromCurrentState, .curveEaseOut],
            animations: {
                if let finalFrame {
                    self.applyScrubCaretFrame(finalFrame, disableActions: false)
                }
                self.applyScrubCaretStyle(active: true)
            }
        )
    }

    private func animateScrubCaretOut(animated: Bool, completion: @escaping () -> Void) {
        scrubCaretView.layer.removeAllAnimations()
        let finalFrame = currentCaretFrame()
        scrubCaretView.alpha = 1
        scrubCaretView.isHidden = false

        let finish = { [weak self] in
            guard let self else { return }
            self.textView.tintColor = self.normalCaretColor
            self.scrubCaretView.alpha = 0
            self.scrubCaretView.isHidden = true
            completion()
        }

        guard animated else {
            if let finalFrame {
                applyScrubCaretFrame(finalFrame)
            }
            applyScrubCaretStyle(active: false)
            finish()
            return
        }

        UIView.animate(
            withDuration: scrubCaretTransitionDuration,
            delay: 0,
            options: [.beginFromCurrentState, .curveEaseOut],
            animations: {
                if let finalFrame {
                    self.applyScrubCaretFrame(finalFrame, disableActions: false)
                }
                self.applyScrubCaretStyle(active: false)
            },
            completion: { _ in
                finish()
            }
        )
    }

    private func updateScrubCaretView() {
        guard isScrubbing, !isScrubCaretPositionLocked, let frame = currentCaretFrame() else { return }
        // While scrubbing, the caret glides to its new spot (see `glideScrubCaret`)
        // instead of hopping a whole character at a time.
        scrubCaretTargetFrame = frame
        if scrubCaretView.isHidden {
            applyScrubCaretFrame(frame)
        }
    }

    /// Eases the caret toward its target each frame. Fast enough to stay attached
    /// to the finger, slow enough that character steps read as one smooth motion.
    private func glideScrubCaret(deltaTime: CFTimeInterval) {
        guard let target = scrubCaretTargetFrame, !isScrubCaretPositionLocked else { return }
        let current = scrubCaretView.frame
        guard current != target else { return }

        let follow = CGFloat(1 - exp(-max(0, deltaTime) / scrubCaretGlideTime))
        var next = CGRect(
            x: current.minX + ((target.minX - current.minX) * follow),
            y: current.minY + ((target.minY - current.minY) * follow),
            width: current.width + ((target.width - current.width) * follow),
            height: current.height + ((target.height - current.height) * follow)
        )
        if abs(next.minX - target.minX) < 0.1, abs(next.minY - target.minY) < 0.1 {
            next = target
        }
        applyScrubCaretFrame(next)
    }

    private func currentCaretFrame() -> CGRect? {
        guard let selectedTextRange = textView.selectedTextRange else { return nil }
        textView.layoutIfNeeded()

        let caretRect = textView.caretRect(for: selectedTextRange.start)
        guard caretRect.isNull == false, caretRect.isEmpty == false else {
            scrubCaretView.isHidden = true
            return nil
        }

        // Same size as the system caret, so switching to red never makes it grow.
        // Pixel-aligned rather than `.integral`, which rounded out to whole points
        // and made the red caret up to twice as wide as the black one.
        let convertedRect = textView.convert(caretRect, to: view)
        return pixelAligned(convertedRect)
    }

    private func applyScrubCaretFrame(_ frame: CGRect, disableActions: Bool = true) {
        let cornerRadius = min(frame.width, frame.height) / 2
        let updates = {
            self.scrubCaretView.isHidden = false
            self.scrubCaretView.frame = frame
            self.scrubCaretView.layer.cornerRadius = cornerRadius
            self.scrubCaretView.layer.shadowPath = UIBezierPath(
                roundedRect: self.scrubCaretView.bounds,
                cornerRadius: cornerRadius
            ).cgPath
        }

        guard disableActions else {
            updates()
            return
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        updates()
        CATransaction.commit()
    }

    private func applyScrubCaretStyle(active: Bool) {
        scrubCaretView.backgroundColor = active ? scrubCaretColor : normalCaretColor
        scrubCaretView.layer.shadowOpacity = active ? scrubCaretShadowOpacity : 0
        scrubCaretView.layer.shadowRadius = active ? scrubCaretShadowRadius : 0
        scrubCaretView.layer.shadowOffset = active ? scrubCaretShadowOffset : .zero
    }

    private func configureKeyboardKeys() {
        firstRowButtons = "qwertyuiop".map { makeTextKey(String($0)) }
        secondRowButtons = "asdfghjkl".map { makeTextKey(String($0)) }
        thirdRowLetterButtons = "zxcvbnm".map { makeTextKey(String($0)) }

        let shift = makeFunctionKey(title: nil, imageName: "shift", accessibilityIdentifier: "shiftKey")
        shift.addTarget(self, action: #selector(shiftTapped(_:)), for: .touchUpInside)
        shiftButton = shift

        let numbers = makeFunctionKey(title: "123", imageName: nil, accessibilityIdentifier: "numbersKey")
        numbers.addTarget(self, action: #selector(functionKeyTapped(_:)), for: .touchUpInside)
        numbersButton = numbers

        let emoji = makeFunctionKey(title: "🙂", imageName: nil, accessibilityIdentifier: "emojiKey")
        emoji.titleLabel?.font = .systemFont(ofSize: 25, weight: .regular)
        emoji.backgroundColor = keyBackgroundColor
        emoji.addTarget(self, action: #selector(functionKeyTapped(_:)), for: .touchUpInside)
        emojiButton = emoji

        let space = makeFunctionKey(title: "Space", imageName: nil, accessibilityIdentifier: "spaceKey")
        space.addTarget(self, action: #selector(spaceTapped(_:)), for: .touchUpInside)
        spaceButton = space

        let returnKey = makeFunctionKey(title: nil, imageName: "return.left", accessibilityIdentifier: "returnKey")
        returnKey.addTarget(self, action: #selector(returnTapped(_:)), for: .touchUpInside)
        returnButton = returnKey

        configureDeleteKey()
        updateShiftAppearance()
    }

    private func configureDeleteKey() {
        deletePill.backgroundColor = functionKeyBackgroundColor
        deletePill.layer.cornerRadius = keyCornerRadius
        deletePill.layer.cornerCurve = .continuous
        deletePill.clipsToBounds = false
        applyKeyShadow(to: deletePill)
        deletePill.addTarget(self, action: #selector(deleteTapped), for: .touchUpInside)
        keyboardContainer.addSubview(deletePill)

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(deleteLongPressed(_:)))
        longPress.minimumPressDuration = 0.24
        longPress.allowableMovement = 420
        longPress.cancelsTouchesInView = true
        deletePill.addGestureRecognizer(longPress)

        deleteButton.setImage(UIImage(systemName: "delete.left"), for: .normal)
        deleteButton.setPreferredSymbolConfiguration(.init(pointSize: 22, weight: .regular), forImageIn: .normal)
        deleteButton.tintColor = keyTextColor
        deleteButton.backgroundColor = .clear
        deleteButton.isUserInteractionEnabled = false
        deleteButton.accessibilityLabel = "Delete"
        deleteButton.accessibilityIdentifier = "deleteKey"
        // The delete glyph is deliberately not in keyGlyphViews: it stays visible
        // (tinted red) while scrubbing, anchoring where the gesture started.
        deletePill.addSubview(deleteButton)
    }

    private func makeTextKey(_ value: String) -> UIButton {
        let button = makeBaseKey(backgroundColor: keyBackgroundColor)
        button.setTitle(value, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 25, weight: .regular)
        button.accessibilityIdentifier = "key_\(value)"
        button.addTarget(self, action: #selector(textKeyTapped(_:)), for: .touchUpInside)
        textValueByButton[button] = value
        registerKeyButton(button)
        return button
    }

    private func makeFunctionKey(title: String?, imageName: String?, accessibilityIdentifier: String) -> UIButton {
        let button = makeBaseKey(backgroundColor: functionKeyBackgroundColor)
        button.accessibilityIdentifier = accessibilityIdentifier
        button.titleLabel?.font = .systemFont(ofSize: 20, weight: .regular)
        if let title {
            button.setTitle(title, for: .normal)
        }
        if let imageName {
            button.setImage(UIImage(systemName: imageName), for: .normal)
            button.setPreferredSymbolConfiguration(.init(pointSize: 23, weight: .regular), forImageIn: .normal)
        }
        registerKeyButton(button)
        return button
    }

    private func makeBaseKey(backgroundColor: UIColor) -> UIButton {
        let button = UIButton(type: .system)
        button.backgroundColor = backgroundColor
        button.tintColor = keyTextColor
        button.setTitleColor(keyTextColor, for: .normal)
        button.layer.cornerRadius = keyCornerRadius
        button.layer.cornerCurve = .continuous
        button.clipsToBounds = false
        applyKeyShadow(to: button)
        keyboardContainer.addSubview(button)
        return button
    }

    private func registerKeyButton(_ button: UIButton) {
        allKeyButtons.append(button)
        if let titleLabel = button.titleLabel {
            keyGlyphViews.append(titleLabel)
        }
        if let imageView = button.imageView {
            keyGlyphViews.append(imageView)
        }
    }

    private func applyKeyShadow(to view: UIView) {
        view.layer.shadowColor = UIColor(red: 0.51, green: 0.55, blue: 0.61, alpha: 1).cgColor
        view.layer.shadowOpacity = 0.24
        view.layer.shadowRadius = 0
        view.layer.shadowOffset = CGSize(width: 0, height: 1)
    }

    private func layoutKeyboard() {
        let width = keyboardContainer.bounds.width
        guard width > 0 else { return }

        // Every letter key shares one width (the top row's), so rows 1–3 line up.
        // Modifier keys are 1.5 letters wide, and the leftover space in row 3 becomes
        // a matching gap on either side of the letters, like the system keyboard.
        let letterWidth = rowOneKeyWidth
        let modifierWidth = letterWidth * modifierKeyWidthRatio
        let rowY = { (row: Int) in self.keyboardTopInset + (CGFloat(row) * (self.keyHeight + self.rowGap)) }

        layoutEvenRow(firstRowButtons, y: rowY(0), keyWidth: letterWidth, startX: keySideInset)
        layoutEvenRow(secondRowButtons, y: rowY(1), keyWidth: letterWidth, startX: centeredStartX(forKeyCount: secondRowButtons.count))

        let thirdRowLettersWidth = rowWidth(keyCount: thirdRowLetterButtons.count, keyWidth: letterWidth)
        let modifierGap = max(keyGap, (width - (keySideInset * 2) - thirdRowLettersWidth - (modifierWidth * 2)) / 2)
        let lettersStartX = keySideInset + modifierWidth + modifierGap
        shiftButton?.frame = pixelAligned(CGRect(x: keySideInset, y: rowY(2), width: modifierWidth, height: keyHeight))
        layoutEvenRow(thirdRowLetterButtons, y: rowY(2), keyWidth: letterWidth, startX: lettersStartX)

        let deleteFrame = pixelAligned(CGRect(x: width - keySideInset - modifierWidth, y: rowY(2), width: modifierWidth, height: keyHeight))
        collapsedDeleteFrame = deleteFrame
        if !isScrubbing {
            deletePill.frame = deleteFrame
            deletePill.layer.cornerRadius = keyCornerRadius
            deletePill.backgroundColor = functionKeyBackgroundColor
        }

        // Bottom row: 123 and emoji match shift's width; return starts where "m" does,
        // so its left edge lines up with the key above it.
        let mKeyX = lettersStartX + (CGFloat(thirdRowLetterButtons.count - 1) * (letterWidth + keyGap))
        let returnX = mKeyX
        let emojiX = keySideInset + modifierWidth + keyGap
        let spaceX = emojiX + modifierWidth + keyGap
        numbersButton?.frame = pixelAligned(CGRect(x: keySideInset, y: rowY(3), width: modifierWidth, height: keyHeight))
        emojiButton?.frame = pixelAligned(CGRect(x: emojiX, y: rowY(3), width: modifierWidth, height: keyHeight))
        spaceButton?.frame = pixelAligned(CGRect(x: spaceX, y: rowY(3), width: returnX - keyGap - spaceX, height: keyHeight))
        returnButton?.frame = pixelAligned(CGRect(x: returnX, y: rowY(3), width: width - keySideInset - returnX, height: keyHeight))

        updateKeyShadowPaths()
        deleteButton.frame = deletePill.bounds

        // The readout is centered over the whole key area, whose glyphs hide while scrubbing.
        scrubHUDHost.view.frame = CGRect(
            x: keySideInset,
            y: rowY(0),
            width: width - (keySideInset * 2),
            height: (keyHeight * 4) + (rowGap * 3)
        )
    }

    private var rowOneKeyWidth: CGFloat {
        let count = CGFloat(max(1, firstRowButtons.count))
        return (keyboardContainer.bounds.width - (keySideInset * 2) - (keyGap * (count - 1))) / count
    }

    private func rowWidth(keyCount: Int, keyWidth: CGFloat) -> CGFloat {
        (keyWidth * CGFloat(keyCount)) + (keyGap * CGFloat(max(0, keyCount - 1)))
    }

    private func layoutEvenRow(_ buttons: [UIButton], y: CGFloat, keyWidth: CGFloat, startX: CGFloat) {
        var x = startX
        for button in buttons {
            button.frame = pixelAligned(CGRect(x: x, y: y, width: keyWidth, height: keyHeight))
            x += keyWidth + keyGap
        }
    }

    private func centeredStartX(forKeyCount keyCount: Int) -> CGFloat {
        let width = rowWidth(keyCount: keyCount, keyWidth: rowOneKeyWidth)
        return max(keySideInset, (keyboardContainer.bounds.width - width) / 2)
    }

    /// Snaps both edges to the device pixel grid so key edges and shadows stay crisp.
    /// Rounding edges (not origin + size) keeps the gaps between keys even.
    private func pixelAligned(_ rect: CGRect) -> CGRect {
        let scale = max(1, traitCollection.displayScale)
        let minX = (rect.minX * scale).rounded() / scale
        let maxX = (rect.maxX * scale).rounded() / scale
        let minY = (rect.minY * scale).rounded() / scale
        let maxY = (rect.maxY * scale).rounded() / scale
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private func updateKeyShadowPaths() {
        for button in allKeyButtons {
            button.layer.shadowPath = UIBezierPath(roundedRect: button.bounds, cornerRadius: button.layer.cornerRadius).cgPath
        }
        deletePill.layer.shadowPath = UIBezierPath(roundedRect: deletePill.bounds, cornerRadius: deletePill.layer.cornerRadius).cgPath
    }

    @objc private func textKeyTapped(_ sender: UIButton) {
        guard let value = textValueByButton[sender] else { return }
        insertText(isShifted ? value.uppercased() : value)
        pulse(sender)
        if isShifted {
            isShifted = false
            updateShiftAppearance()
        }
    }

    @objc private func shiftTapped(_ sender: UIButton) {
        isShifted.toggle()
        updateShiftAppearance()
        pulse(sender)
    }

    @objc private func functionKeyTapped(_ sender: UIButton) {
        pulse(sender)
    }

    @objc private func spaceTapped(_ sender: UIButton) {
        insertText(" ")
        pulse(sender)
    }

    @objc private func returnTapped(_ sender: UIButton) {
        insertText("\n")
        pulse(sender)
    }

    /// Shift's on state was invisible (both colors were the same gray). Use the system
    /// cues instead: a filled arrow, and letter caps that show the case they'll type.
    private func updateShiftAppearance() {
        shiftButton?.setImage(UIImage(systemName: isShifted ? "shift.fill" : "shift"), for: .normal)
        shiftButton?.tintColor = keyTextColor
        for (button, value) in textValueByButton {
            button.setTitle(isShifted ? value.uppercased() : value, for: .normal)
        }
    }

    private func insertText(_ string: String) {
        if let selectedRange = textView.selectedTextRange {
            textView.replace(selectedRange, withText: string)
            return
        }

        textView.text.append(string)
        textView.selectedRange = NSRange(location: textView.text.count, length: 0)
    }

    @objc private func deleteTapped() {
        guard !isScrubbing else { return }
        deleteCharacters(count: 1)
        pulse(deletePill)
    }

    @objc private func deleteLongPressed(_ recognizer: UILongPressGestureRecognizer) {
        let location = recognizer.location(in: view)

        switch recognizer.state {
        case .began:
            beginScrubDeleting(at: location)
        case .changed:
            // Just record the touch; the display link applies it once per frame.
            latestScrubTouchLocation = location
        case .ended:
            updateScrubDeleting(at: location, immediate: true)
            endScrubDeleting(commit: true)
        case .cancelled, .failed:
            endScrubDeleting(commit: false)
        default:
            break
        }
    }

    private func startScrubDisplayLink() {
        scrubDisplayLink?.invalidate()
        let link = CADisplayLink(target: self, selector: #selector(scrubDisplayLinkFired))
        if #available(iOS 15.0, *) {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        }
        link.add(to: .main, forMode: .common)
        scrubDisplayLink = link
    }

    private func stopScrubDisplayLink() {
        scrubDisplayLink?.invalidate()
        scrubDisplayLink = nil
    }

    @objc private func scrubDisplayLinkFired(_ link: CADisplayLink) {
        guard isScrubbing else { return }
        let deltaTime = link.targetTimestamp - link.timestamp
        updateScrubDeleting(at: latestScrubTouchLocation)
        // Both run every frame, even when the finger is still, so the caret and the
        // trail's tail can finish catching up.
        glideScrubCaret(deltaTime: deltaTime)
        updateCaretTrail(deltaTime: deltaTime)
    }

    private func beginScrubDeleting(at location: CGPoint) {
        view.layer.removeAllAnimations()
        keyboardContainer.layer.removeAllAnimations()
        deletePill.layer.removeAllAnimations()
        deleteButton.layer.removeAllAnimations()
        scrubCaretView.layer.removeAllAnimations()

        layoutKeyboard()
        collapsedDeleteFrame = deletePill.frame
        isScrubbing = true
        normalizedScrub = 0
        scrubAxis = .inline
        scrubStartLocation = location
        smoothedScrubLocation = location
        axisReferenceLocation = location
        latestScrubTouchLocation = location
        lastProcessedScrubLocation = nil
        scrubCaretTargetFrame = nil
        prepareScrubCaretTransitionFromTypingCaret()
        isScrubCaretPositionLocked = true
        captureScrubPreviewState()
        isScrubCaretPositionLocked = false
        resetScrubHUD()
        animateScrubCaretIn(animated: true)
        updateCaretTrail(deltaTime: 0, reset: true)
        deletePill.backgroundColor = keyBackgroundColor
        deletePill.clipsToBounds = true
        deleteButton.transform = .identity
        setKeyboardGlyphsHidden(true, animated: true)
        updateScrubGeometry()
        updateKeyShadowPaths()
        startScrubDisplayLink()
    }

    private func updateScrubDeleting(at location: CGPoint, immediate: Bool = false) {
        guard isScrubbing else { return }

        let scrubLocation = scrubPreviewLocation(for: location, immediate: immediate)
        if !immediate, let lastProcessed = lastProcessedScrubLocation,
           abs(scrubLocation.x - lastProcessed.x) < 0.1,
           abs(scrubLocation.y - lastProcessed.y) < 0.1 {
            return
        }
        lastProcessedScrubLocation = scrubLocation

        let leftDistance = max(0, deleteCenter.x - scrubLocation.x)
        normalizedScrub = min(1, leftDistance / scrubDistance)
        scrubAxis = axisForScrubLocation(scrubLocation)

        updatePendingDeletePreview(at: scrubLocation)
        updateScrubGeometry()
        updateScrubHUD()
    }

    private func updateScrubHUD() {
        let hasPendingDeletion = (pendingDeleteRange?.length ?? 0) > 0
        // Only write on change: @Observable notifies on every set.
        guard hudModel.isHintVisible == hasPendingDeletion else { return }
        hudModel.isHintVisible = !hasPendingDeletion
    }

    /// Shows the hint at scrub start without animating out of the previous session's state.
    private func resetScrubHUD() {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            hudModel.isHintVisible = true
        }
    }

    private func scrubPreviewLocation(for location: CGPoint, immediate: Bool) -> CGPoint {
        guard immediate == false else {
            smoothedScrubLocation = location
            return location
        }

        let previous = smoothedScrubLocation
        let smoothed = CGPoint(
            x: previous.x + ((location.x - previous.x) * scrubLocationSmoothing),
            y: previous.y + ((location.y - previous.y) * scrubLocationSmoothing)
        )
        smoothedScrubLocation = smoothed
        return smoothed
    }

    private func updateScrubGeometry() {
        deleteButton.frame = deletePill.bounds
        deleteCenter = deletePill.convert(CGPoint(x: deletePill.bounds.midX, y: deletePill.bounds.midY), to: view)
        let legacyFullDeleteTargetX = keyboardContainer.convert(
            CGPoint(x: keySideInset + legacyFullDeleteTargetOffset, y: 0),
            to: view
        ).x
        scrubDistance = max(80, deleteCenter.x - legacyFullDeleteTargetX)
    }

    private func captureScrubPreviewState() {
        let selectedRange = clampedTextRange(textView.selectedRange)
        scrubStartSelectedRange = selectedRange
        scrubInlineDeleteRange = inlineDeleteRange(from: selectedRange)
        scrubLineDeleteRange = availableDeleteRange(from: selectedRange)
        scrubLineStartLocations = visualLineStartLocations(in: scrubLineDeleteRange ?? selectedRange)
        scrubInlineWordStarts = wordStartLocations(in: scrubInlineDeleteRange ?? selectedRange)
        pendingDeleteRange = NSRange(location: NSMaxRange(scrubLineDeleteRange ?? selectedRange), length: 0)
        pendingLineCount = 0

        if selectedRange.length > 0 {
            textView.selectedRange = NSRange(location: NSMaxRange(selectedRange), length: 0)
        }

        clearDeletePreview()
    }

    private func availableDeleteRange(from selectedRange: NSRange) -> NSRange {
        if selectedRange.length > 0 {
            return selectedRange
        }

        return NSRange(location: 0, length: selectedRange.location)
    }

    private func inlineDeleteRange(from selectedRange: NSRange) -> NSRange {
        if selectedRange.length > 0 {
            return selectedRange
        }

        let caretLocation = selectedRange.location
        var lineStart = visualLineStartLocation(containing: caretLocation)
        if lineStart == caretLocation, caretLocation > 0 {
            // Caret sits at the start of a line, so there's nothing to its left. Let the
            // inline scrub reach back through the line break into the previous line.
            lineStart = visualLineStartLocation(containing: caretLocation - 1)
        }
        return NSRange(location: lineStart, length: max(0, caretLocation - lineStart))
    }

    /// Line mode is upward-only: the text being consumed is above the caret, so the
    /// finger moves the same way. Moving down returns to inline mode.
    private func axisForScrubLocation(_ location: CGPoint) -> ScrubAxis {
        if scrubAxis == .line {
            let upwardDistance = scrubStartLocation.y - location.y
            return upwardDistance < (axisSwitchThreshold / 2) ? .inline : .line
        }

        // Judge an upward move against where the finger is now, not where the scrub
        // began, so "drag left, then drag up" works however far left it went.
        let rise = axisReferenceLocation.y - location.y
        let sideways = abs(location.x - axisReferenceLocation.x)
        if rise > axisSwitchThreshold && rise > sideways {
            return .line
        }

        // While the finger travels mostly sideways, the reference follows it.
        if sideways > abs(location.y - axisReferenceLocation.y) {
            axisReferenceLocation = location
        }
        return .inline
    }

    private func updatePendingDeletePreview(at location: CGPoint) {
        switch scrubAxis {
        case .inline:
            updateInlineDeletePreview()
        case .line:
            updateLineDeletePreview(at: location)
        }
    }

    private func updateInlineDeletePreview() {
        guard let availableRange = scrubInlineDeleteRange else { return }

        pendingLineCount = 0
        let pendingCount = pendingInlineDeleteCount(in: availableRange)
        let rangeEnd = NSMaxRange(availableRange)
        let pendingLocation = rangeEnd - pendingCount
        let pendingRange = NSRange(location: pendingLocation, length: pendingCount)
        let caretLocation = pendingCount > 0 ? pendingLocation : rangeEnd
        pendingDeleteRange = pendingRange

        // Floating caret, like the iOS space-bar cursor: the deletion snaps to whole
        // characters, but the red caret slides continuously with the finger between
        // them. When a word or line snap has taken over, it sits on the snapped spot.
        var floatingRect: CGRect?
        if availableRange.length > 0, normalizedScrub > 0 {
            let rawStart = CGFloat(rangeEnd) - (CGFloat(availableRange.length) * min(1, normalizedScrub))
            let roundedStart = min(rangeEnd, max(availableRange.location, Int(rawStart.rounded(.toNearestOrAwayFromZero))))
            if roundedStart == pendingLocation {
                floatingRect = floatingCaretRect(at: rawStart)
            }
        }
        applyDeletePreview(range: pendingRange, caretLocation: caretLocation, caretOverrideRect: floatingRect)
    }

    /// A caret rect partway between two character positions on the same line.
    private func floatingCaretRect(at rawLocation: CGFloat) -> CGRect? {
        let lower = Int(rawLocation.rounded(.down))
        let upper = lower + 1
        guard lower >= 0, upper <= textView.textStorage.length,
              let lowerPosition = textView.position(from: textView.beginningOfDocument, offset: lower),
              let upperPosition = textView.position(from: textView.beginningOfDocument, offset: upper) else {
            return nil
        }

        let lowerRect = textView.systemCaretRect(for: lowerPosition)
        let upperRect = textView.systemCaretRect(for: upperPosition)
        guard !lowerRect.isNull, !upperRect.isNull, abs(lowerRect.midY - upperRect.midY) < lowerRect.height / 2 else {
            return nil
        }

        let fraction = rawLocation - CGFloat(lower)
        return CGRect(
            x: lowerRect.minX + ((upperRect.minX - lowerRect.minX) * fraction),
            y: lowerRect.minY,
            width: lowerRect.width,
            height: lowerRect.height
        )
    }

    private func pendingInlineDeleteCount(in availableRange: NSRange) -> Int {
        guard availableRange.length > 0 else { return 0 }

        guard normalizedScrub > 0 else { return 0 }
        if normalizedScrub >= fullDeleteThreshold {
            return availableRange.length
        }

        let rangeEnd = NSMaxRange(availableRange)
        let rawStart = CGFloat(rangeEnd) - (CGFloat(availableRange.length) * normalizedScrub)
        let pointsPerCharacter = scrubDistance / CGFloat(availableRange.length)

        // When the caret starts just below a line (the range reaches back through a
        // line break), the spot right after that line's text gets a wide catch zone.
        // Otherwise, near the delete key the caret flips between the end of the line
        // above and the start of the next one. Only the last few points of travel,
        // back at the delete key, return it to the next line (nothing deleted).
        let text = textView.textStorage.string as NSString
        var visibleEnd = rangeEnd
        while visibleEnd > availableRange.location, isLineBreak(text.character(at: visibleEnd - 1)) {
            visibleEnd -= 1
        }
        if visibleEnd < rangeEnd {
            let travel = (CGFloat(rangeEnd) - rawStart) * pointsPerCharacter
            let reachesLineEnd = rawStart >= CGFloat(visibleEnd) - (lineBreakCatchRadius / pointsPerCharacter)
            if travel > lineBreakReleaseDistance, reachesLineEnd {
                return rangeEnd - visibleEnd
            }
        }

        let start = snappedDeleteStart(
            rawStart: rawStart,
            wordStarts: scrubInlineWordStarts,
            lowerBound: availableRange.location,
            upperBound: rangeEnd,
            pointsPerCharacter: pointsPerCharacter,
            lowerBoundSnapRadius: inlineWholeLineSnapRadius
        )
        return rangeEnd - start
    }

    private func isLineBreak(_ character: unichar) -> Bool {
        character == 10 || character == 13
    }

    /// True for lines with nothing visible on them, like the gap between paragraphs.
    private func isBlankLine(from start: Int, to end: Int) -> Bool {
        let text = textView.textStorage.string as NSString
        guard start < end, end <= text.length else { return false }
        return (start..<end).allSatisfy { isWordSeparator(text.character(at: $0)) }
    }

    /// Maps a fractional deletion start to a character index, pulling it onto a nearby
    /// word start (or either end of the range) when one is within `wordSnapRadius`
    /// points of finger travel. Between words it stays at character precision.
    private func snappedDeleteStart(
        rawStart: CGFloat,
        wordStarts: [Int],
        lowerBound: Int,
        upperBound: Int,
        pointsPerCharacter: CGFloat,
        upperBoundSnapRadius: CGFloat? = nil,
        lowerBoundSnapRadius: CGFloat? = nil
    ) -> Int {
        // An optional wider catch zone at the lower bound (take everything).
        if let lowerBoundSnapRadius,
           (rawStart - CGFloat(lowerBound)) * pointsPerCharacter <= lowerBoundSnapRadius {
            return lowerBound
        }

        // An optional wider catch zone at the upper bound (keep everything), so a
        // slightly drifting vertical swipe doesn't nibble the end of the line above.
        if let upperBoundSnapRadius,
           (CGFloat(upperBound) - rawStart) * pointsPerCharacter <= upperBoundSnapRadius {
            return upperBound
        }

        let candidates = wordStarts + [lowerBound, upperBound]
        if let nearest = candidates.min(by: { abs(CGFloat($0) - rawStart) < abs(CGFloat($1) - rawStart) }),
           abs(CGFloat(nearest) - rawStart) * pointsPerCharacter <= wordSnapRadius {
            return nearest
        }

        let rounded = Int(rawStart.rounded(.toNearestOrAwayFromZero))
        return min(upperBound, max(lowerBound, rounded))
    }

    private func wordStartLocations(in range: NSRange) -> [Int] {
        let clampedRange = clampedTextRange(range)
        guard clampedRange.length > 0 else { return [] }

        return (clampedRange.location..<NSMaxRange(clampedRange)).filter { isWordStart($0) }
    }

    private func isWordStart(_ location: Int) -> Bool {
        let text = textView.textStorage.string as NSString
        guard location >= 0, location < text.length, !isWordSeparator(text.character(at: location)) else {
            return false
        }
        return location == 0 || isWordSeparator(text.character(at: location - 1))
    }

    private func isWordSeparator(_ character: unichar) -> Bool {
        guard let scalar = UnicodeScalar(character) else { return false }
        return CharacterSet.whitespacesAndNewlines.contains(scalar)
    }

    private func updateLineDeletePreview(at location: CGPoint) {
        guard let availableRange = scrubLineDeleteRange else { return }

        let preview = pendingLineDeletePreview(at: location, in: availableRange)
        pendingDeleteRange = preview.range
        pendingLineCount = preview.lineCount
        applyDeletePreview(
            range: preview.range,
            caretLocation: preview.caretLocation,
            caretOverrideRect: preview.caretOverrideRect
        )
    }

    private func pendingLineDeletePreview(at location: CGPoint, in availableRange: NSRange) -> LineDeletePreview {
        guard availableRange.length > 0 else {
            let caretLocation = NSMaxRange(availableRange)
            return LineDeletePreview(
                range: NSRange(location: caretLocation, length: 0),
                caretLocation: caretLocation,
                caretOverrideRect: nil
            )
        }

        let upwardDistance = scrubStartLocation.y - location.y
        guard upwardDistance > lineScrubActivationDistance else {
            let caretLocation = NSMaxRange(availableRange)
            return LineDeletePreview(
                range: NSRange(location: caretLocation, length: 0),
                caretLocation: caretLocation,
                caretOverrideRect: nil
            )
        }

        // `lineCount` whole lines (counting back from the caret) are deleted. The line
        // just above them is the one the finger's horizontal position trims: at the
        // delete key it's kept whole, and sliding left eats into it from the end.
        // One continuous mapping, so the caret only ever moves backward through the text.
        let lineStarts = scrubLineStartLocations.isEmpty ? [availableRange.location] : scrubLineStartLocations
        let lineCount = pendingLineDeleteLineCount(at: location, availableLineCount: lineStarts.count)
        var aboveIndex = lineStarts.count - lineCount - 1
        // Blank lines (the gap between paragraphs) have nothing for the caret to sit
        // after, so step over them: the caret goes straight to the end of the text above.
        while aboveIndex >= 0, isBlankLine(from: lineStarts[aboveIndex], to: lineStarts[aboveIndex + 1]) {
            aboveIndex -= 1
        }
        guard aboveIndex >= 0 else {
            // Every line back to the start of the available range.
            return LineDeletePreview(
                range: availableRange,
                caretLocation: availableRange.location,
                caretOverrideRect: nil,
                lineCount: lineCount
            )
        }

        let aboveLineStart = min(max(availableRange.location, lineStarts[aboveIndex]), NSMaxRange(availableRange))
        let aboveLineEnd = min(max(aboveLineStart, lineStarts[aboveIndex + 1]), NSMaxRange(availableRange))
        let adjustment = adjustedLineStart(
            from: aboveLineStart,
            to: aboveLineEnd,
            at: location
        )
        let rangeStart = min(adjustment.rangeStart, NSMaxRange(availableRange))

        return LineDeletePreview(
            range: NSRange(location: rangeStart, length: NSMaxRange(availableRange) - rangeStart),
            caretLocation: min(adjustment.caretLocation, NSMaxRange(availableRange)),
            caretOverrideRect: adjustment.caretOverrideRect,
            lineCount: lineCount
        )
    }

    /// Fixed distance per line while the finger is on the keyboard, so 1–4 lines are
    /// precise regardless of document length. Past the keyboard's top edge the rate
    /// ramps up so a long document is still reachable in one stroke.
    private func pendingLineDeleteLineCount(at location: CGPoint, availableLineCount: Int) -> Int {
        guard availableLineCount > 0 else { return 0 }

        let upwardDistance = scrubStartLocation.y - location.y
        guard upwardDistance > lineScrubActivationDistance else { return 0 }

        let activeDistance = upwardDistance - lineScrubActivationDistance
        let keyboardTravel = max(0, scrubStartLocation.y - keyboardContainer.frame.minY - lineScrubActivationDistance)
        let effectiveDistance: CGFloat
        if activeDistance <= keyboardTravel {
            effectiveDistance = activeDistance
        } else {
            let beyond = activeDistance - keyboardTravel
            effectiveDistance = keyboardTravel + (beyond * (1 + (beyond / lineAccelerationDistance)))
        }

        let lineCount = 1 + Int(effectiveDistance / pointsPerLineStep)
        return min(availableLineCount, lineCount)
    }

    private func adjustedLineStart(from lineStart: Int, to lineEnd: Int, at location: CGPoint) -> LineStartAdjustment {
        let lineLength = max(0, lineEnd - lineStart)
        guard lineLength > 0 else {
            return LineStartAdjustment(rangeStart: lineStart, caretLocation: lineEnd, caretOverrideRect: nil)
        }

        let leftTargetX = deleteCenter.x - scrubDistance
        let horizontalProgress = min(1, max(0, (location.x - leftTargetX) / scrubDistance))
        let adjustedLocation = snappedDeleteStart(
            rawStart: CGFloat(lineStart) + (CGFloat(lineLength) * horizontalProgress),
            wordStarts: wordStartLocations(in: NSRange(location: lineStart, length: lineLength)),
            lowerBound: lineStart,
            upperBound: lineEnd,
            pointsPerCharacter: scrubDistance / CGFloat(lineLength),
            upperBoundSnapRadius: lineKeepSnapRadius
        )

        guard adjustedLocation < lineEnd else {
            // Kept whole: the caret sits at the end of its visible text, and the
            // deletion starts right there (taking the trailing space or line break),
            // so releasing leaves the caret exactly where it was shown.
            let visibleEnd = caretLocationForLineEnd(lineEnd, lineStart: lineStart)
            return LineStartAdjustment(
                rangeStart: visibleEnd,
                caretLocation: visibleEnd,
                caretOverrideRect: caretOverrideRectAtVisualLineEnd(from: lineStart, to: lineEnd)
            )
        }

        return LineStartAdjustment(
            rangeStart: adjustedLocation,
            caretLocation: adjustedLocation,
            caretOverrideRect: nil
        )
    }

    private func caretLocationForLineEnd(_ lineEnd: Int, lineStart: Int) -> Int {
        visualLineEndLocation(from: lineStart, to: lineEnd)
    }

    private func visualLineEndLocation(from lineStart: Int, to lineEnd: Int) -> Int {
        let textLength = textView.textStorage.length
        guard textLength > 0 else { return 0 }

        let clampedStart = min(max(0, lineStart), textLength)
        let clampedEnd = min(max(clampedStart, lineEnd), textLength)
        guard clampedEnd > clampedStart else { return clampedEnd }

        let text = textView.textStorage.string as NSString
        var characterIndex = clampedEnd - 1
        while characterIndex >= clampedStart {
            if !isTrailingLineWhitespace(text.character(at: characterIndex)) {
                return characterIndex + 1
            }

            if characterIndex == clampedStart {
                break
            }
            characterIndex -= 1
        }

        return clampedStart
    }

    private func isTrailingLineWhitespace(_ character: unichar) -> Bool {
        switch character {
        case 9, 10, 13, 32, 160:
            return true
        default:
            return false
        }
    }

    private func caretOverrideRectAtVisualLineEnd(from lineStart: Int, to lineEnd: Int) -> CGRect? {
        let textLength = textView.textStorage.length
        guard textLength > 0 else { return nil }

        let clampedStart = min(max(0, lineStart), textLength)
        let visibleEnd = visualLineEndLocation(from: lineStart, to: lineEnd)
        guard visibleEnd > clampedStart else { return nil }

        let characterIndex = visibleEnd - 1
        textView.layoutIfNeeded()
        textView.layoutManager.ensureLayout(for: textView.textContainer)

        let characterRange = NSRange(location: characterIndex, length: 1)
        let glyphRange = textView.layoutManager.glyphRange(
            forCharacterRange: characterRange,
            actualCharacterRange: nil
        )
        guard glyphRange.length > 0 else { return nil }

        let glyphRect = textView.layoutManager.boundingRect(
            forGlyphRange: glyphRange,
            in: textView.textContainer
        )
        let lineRect = textView.layoutManager.lineFragmentUsedRect(
            forGlyphAt: NSMaxRange(glyphRange) - 1,
            effectiveRange: nil
        )
        guard glyphRect.isNull == false,
              glyphRect.isEmpty == false,
              lineRect.isNull == false,
              lineRect.isEmpty == false else {
            return nil
        }

        // Prefer UIKit's own caret position for this index so the red caret lands
        // exactly where the black one would, with no sideways nudge. Only fall back
        // to glyph geometry if UIKit would put it on a different line.
        if let position = textView.position(from: textView.beginningOfDocument, offset: visibleEnd) {
            let systemRect = textView.systemCaretRect(for: position)
            let lineMidY = textView.textContainerInset.top + lineRect.midY
            if !systemRect.isNull, !systemRect.isEmpty, abs(systemRect.midY - lineMidY) < lineRect.height / 2 {
                return systemRect
            }
        }

        let caretWidth: CGFloat = 2
        let rawX = textView.textContainerInset.left + glyphRect.maxX
        let minX = textView.textContainerInset.left
        let maxX = max(minX, textView.bounds.width - textView.textContainerInset.right - caretWidth)

        return CGRect(
            x: min(max(rawX, minX), maxX),
            y: textView.textContainerInset.top + lineRect.minY,
            width: caretWidth,
            height: max(textFont.lineHeight, lineRect.height)
        )
    }

    private func visualLineStartLocation(containing caretLocation: Int) -> Int {
        let textLength = textView.textStorage.length
        guard caretLocation > 0, textLength > 0 else { return 0 }

        let clampedCaret = min(caretLocation, textLength)
        let nsText = textView.textStorage.string as NSString
        if clampedCaret > 0, nsText.character(at: clampedCaret - 1) == 10 {
            return clampedCaret
        }

        textView.layoutIfNeeded()
        textView.layoutManager.ensureLayout(for: textView.textContainer)

        let characterIndex = max(0, min(clampedCaret - 1, textLength - 1))
        let glyphIndex = textView.layoutManager.glyphIndexForCharacter(at: characterIndex)
        var lineGlyphRange = NSRange(location: 0, length: 0)
        _ = textView.layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: &lineGlyphRange)
        let lineCharacterRange = textView.layoutManager.characterRange(
            forGlyphRange: lineGlyphRange,
            actualGlyphRange: nil
        )

        return min(clampedCaret, max(0, lineCharacterRange.location))
    }

    private func visualLineStartLocations(in range: NSRange) -> [Int] {
        let availableRange = clampedTextRange(range)
        guard availableRange.length > 0 else { return [] }

        textView.layoutIfNeeded()
        textView.layoutManager.ensureLayout(for: textView.textContainer)

        let glyphRange = textView.layoutManager.glyphRange(
            forCharacterRange: availableRange,
            actualCharacterRange: nil
        )
        guard glyphRange.length > 0 else { return [availableRange.location] }

        var starts = Set<Int>()
        starts.insert(availableRange.location)

        textView.layoutManager.enumerateLineFragments(forGlyphRange: glyphRange) { [weak self] _, _, _, lineGlyphRange, _ in
            guard let self else { return }
            let characterRange = self.textView.layoutManager.characterRange(
                forGlyphRange: lineGlyphRange,
                actualGlyphRange: nil
            )
            guard let visibleRange = self.intersection(characterRange, availableRange),
                  visibleRange.length > 0 else {
                return
            }

            starts.insert(visibleRange.location)
        }

        return starts
            .filter { $0 >= availableRange.location && $0 < NSMaxRange(availableRange) }
            .sorted()
    }

    private func intersection(_ firstRange: NSRange, _ secondRange: NSRange) -> NSRange? {
        let lowerBound = max(firstRange.location, secondRange.location)
        let upperBound = min(NSMaxRange(firstRange), NSMaxRange(secondRange))
        guard upperBound > lowerBound else { return nil }

        return NSRange(location: lowerBound, length: upperBound - lowerBound)
    }

    private func applyDeletePreview(
        range: NSRange,
        caretLocation: Int? = nil,
        caretOverrideRect: CGRect? = nil
    ) {
        let selectedRange = textView.selectedRange
        let textLength = textView.textStorage.length
        let previewRange = clampedTextRange(range, textLength: textLength)
        let previousRange = clampedTextRange(appliedPreviewRange, textLength: textLength)

        // Only touch the ranges whose color actually changes. Restyling the full
        // text every frame invalidates the whole layout and causes scrub jank.
        if previewRange != previousRange {
            textView.textStorage.beginEditing()
            if previousRange.length > 0 {
                textView.textStorage.addAttribute(
                    .foregroundColor,
                    value: textForegroundColor,
                    range: previousRange
                )
            }
            if previewRange.length > 0 {
                textView.textStorage.addAttribute(
                    .foregroundColor,
                    value: textForegroundColor.withAlphaComponent(previewTextAlpha),
                    range: previewRange
                )
            }
            textView.textStorage.endEditing()
            appliedPreviewRange = previewRange
            textView.typingAttributes = defaultTypingAttributes
        }

        if let caretLocation {
            let caretRange = clampedTextRange(NSRange(location: caretLocation, length: 0), textLength: textLength)
            textView.overrideCaretRect = caretOverrideRect
            if textView.selectedRange != caretRange {
                textView.selectedRange = caretRange
                textView.scrollRangeToVisible(caretRange)
            }
        } else {
            textView.overrideCaretRect = nil
            let restoredRange = clampedTextRange(selectedRange, textLength: textLength)
            if textView.selectedRange != restoredRange {
                textView.selectedRange = restoredRange
            }
        }
        updateScrubCaretView()
    }

    private func clearDeletePreview() {
        applyDeletePreview(range: NSRange(location: 0, length: 0))
    }

    private func commitPendingDeleteRange() {
        guard let pendingDeleteRange else {
            clearDeletePreview()
            return
        }

        let deleteRange = clampedTextRange(pendingDeleteRange)
        clearDeletePreview()
        guard deleteRange.length > 0 else {
            restoreStartingSelectionIfPossible()
            return
        }

        guard let deleteTextRange = textViewRange(for: deleteRange) else {
            restoreStartingSelectionIfPossible()
            return
        }

        textView.replace(deleteTextRange, withText: "")
        textView.typingAttributes = defaultTypingAttributes
        textView.selectedRange = NSRange(location: min(deleteRange.location, textView.textStorage.length), length: 0)
        resetCaretForEmptyText()
    }

    private func restoreStartingSelectionIfPossible() {
        guard let scrubStartSelectedRange else { return }
        textView.selectedRange = clampedTextRange(scrubStartSelectedRange)
    }

    private func clearScrubPreviewState() {
        scrubStartSelectedRange = nil
        scrubInlineDeleteRange = nil
        scrubLineDeleteRange = nil
        scrubLineStartLocations = []
        scrubInlineWordStarts = []
        pendingLineCount = 0
        scrubAxis = .inline
        scrubStartLocation = .zero
        smoothedScrubLocation = .zero
        pendingDeleteRange = nil
        isScrubCaretPositionLocked = false
        lastProcessedScrubLocation = nil
        scrubCaretTargetFrame = nil
    }

    private func clampedTextRange(_ range: NSRange, textLength: Int? = nil) -> NSRange {
        guard range.location != NSNotFound else { return NSRange(location: 0, length: 0) }

        let length = textLength ?? textView.textStorage.length
        let location = min(max(0, range.location), length)
        let upperBound = min(max(location, NSMaxRange(range)), length)
        return NSRange(location: location, length: upperBound - location)
    }

    private func textViewRange(for range: NSRange) -> UITextRange? {
        let clampedRange = clampedTextRange(range)
        guard let start = textView.position(from: textView.beginningOfDocument, offset: clampedRange.location),
              let end = textView.position(from: start, offset: clampedRange.length) else {
            return nil
        }

        return textView.textRange(from: start, to: end)
    }

    private func endScrubDeleting(commit: Bool = false, animated: Bool = true) {
        stopScrubDisplayLink()
        let hadActiveScrub = isScrubbing
        let shouldCommit = commit && hadActiveScrub && (pendingDeleteRange?.length ?? 0) > 0

        if shouldCommit {
            commitPendingDeleteRange()
        } else if hadActiveScrub {
            clearDeletePreview()
            restoreStartingSelectionIfPossible()
        }

        isScrubbing = false
        normalizedScrub = 0
        textView.overrideCaretRect = nil
        clearScrubPreviewState()
        animateScrubCaretOut(animated: animated && view.window != nil) {}

        let resetViews = {
            self.deletePill.frame = self.collapsedDeleteFrame
            self.deletePill.layer.cornerRadius = self.keyCornerRadius
            self.deletePill.backgroundColor = self.functionKeyBackgroundColor
            self.deleteButton.frame = self.deletePill.bounds
            self.updateScrubGeometry()
            self.deleteButton.transform = .identity
            self.deletePill.transform = .identity
            self.updateKeyShadowPaths()
            self.setKeyboardGlyphsHidden(false, animated: false)
        }

        guard animated, view.window != nil else {
            resetViews()
            deletePill.clipsToBounds = false
            return
        }

        UIView.animate(
            withDuration: 0.18,
            delay: 0,
            options: [.beginFromCurrentState, .curveEaseOut],
            animations: resetViews,
            completion: { [weak self] _ in
                self?.deletePill.clipsToBounds = false
            }
        )
    }

    private func setKeyboardGlyphsHidden(_ hidden: Bool, animated: Bool) {
        let changes = {
            for glyphView in self.keyGlyphViews {
                glyphView.alpha = hidden ? 0 : 1
            }
            self.scrubHUDHost.view.alpha = hidden ? 1 : 0
            self.caretTrailHost.view.alpha = hidden ? 1 : 0
            // Fade the key caps back while scrubbing so the keyboard reads as a surface.
            for key in self.allKeyButtons {
                key.alpha = hidden ? self.scrubKeyAlpha : 1
            }
            self.deleteButton.tintColor = hidden ? self.scrubCaretColor : self.keyTextColor
        }

        guard animated else {
            changes()
            return
        }

        UIView.animate(withDuration: 0.14, delay: 0, options: [.beginFromCurrentState, .curveEaseOut], animations: changes)
    }

    private func deleteCharacters(count: Int) {
        guard count > 0, let selectedRange = textView.selectedTextRange else {
            return
        }

        if !selectedRange.isEmpty {
            textView.replace(selectedRange, withText: "")
            resetCaretForEmptyText()
            return
        }

        var remainingCount = count
        while remainingCount > 0 {
            guard let selectedRange = textView.selectedTextRange,
                  let start = textView.position(from: selectedRange.start, offset: -1),
                  let deleteRange = textView.textRange(from: start, to: selectedRange.start) else {
                resetCaretForEmptyText()
                return
            }

            textView.replace(deleteRange, withText: "")
            remainingCount -= 1
        }

        resetCaretForEmptyText()
    }

    private func resetCaretForEmptyText() {
        guard textView.text.isEmpty else { return }

        forceEmptyTextViewToTop()
        DispatchQueue.main.async { [weak self] in
            self?.forceEmptyTextViewToTop()
        }
    }

    private func forceEmptyTextViewToTop() {
        guard textView.text.isEmpty else { return }

        textView.selectedRange = NSRange(location: 0, length: 0)
        if let start = textView.position(from: textView.beginningOfDocument, offset: 0),
           let startRange = textView.textRange(from: start, to: start) {
            textView.selectedTextRange = startRange
        }

        textView.layoutIfNeeded()
        textView.setContentOffset(.zero, animated: false)
    }

    private func pulse(_ view: UIView) {
        UIView.animate(withDuration: 0.06, animations: {
            view.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
        }, completion: { [weak view] _ in
            UIView.animate(withDuration: 0.10) {
                view?.transform = .identity
            }
        })
    }
}
