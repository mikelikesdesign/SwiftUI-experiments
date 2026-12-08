//
//  InboxViewController.swift
//  swipe rows
//
//  A list of messages. Swiping one to the left slides it off, as it does
//  everywhere, and letting go deletes it. Here the thumb can stay down once
//  the message is well across, and carry on up or down the list: each
//  message it passes slides off beside the first, and they all go together
//  when it lifts. Going back over them sets them down again, and bringing
//  the thumb back to the right lets go of them all.
//

import UIKit

final class InboxViewController: UIViewController, UIGestureRecognizerDelegate {
    private enum Metrics {
        static let header: CGFloat = 62
        /// How far across, as a part of the width, a message has to be slid
        /// before it is held, and how far back before it is let go.
        static let holds: CGFloat = 0.34
        static let slack: CGFloat = 26
        /// How quickly the others close on the first, and how quickly they leave.
        static let follow: Double = 18
        static let leave: Double = 13
        /// A flick this fast to the left deletes without being held; moving
        /// this fast to the right when lifting keeps everything.
        static let flick: CGFloat = -900
        static let refusal: CGFloat = 300
        /// How few are left before more arrive.
        static let few = 7
    }

    private enum Phase {
        case still, sliding, returning, leaving
    }

    private let scroll = UIScrollView()
    private let cap = UIView()
    private let bar = ActionBar()
    private let heading = UILabel()
    /// What shows where messages have been slid aside.
    private let wipe = UIView()
    private let bin = UIImageView()
    private let count = UILabel()

    private var rows: [RowView] = []
    private let swipe = UIPanGestureRecognizer()
    private var phase = Phase.still
    /// The message that was swiped, the one the thumb has got to, how far
    /// the thumb has gone across, and whether that is far enough to hold.
    private var first = 0
    private var reached = 0
    private var pull: CGFloat = 0
    private var isHeld = false
    private var wipeTop: CGFloat = 0
    private var wipeBottom: CGFloat = 0
    private var link: CADisplayLink?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        scroll.alwaysBounceVertical = true
        view.addSubview(scroll)

        heading.text = "Tasks"
        heading.font = .systemFont(ofSize: 34, weight: .bold)
        scroll.addSubview(heading)

        wipe.backgroundColor = .systemRed
        wipe.clipsToBounds = true
        wipe.isHidden = true
        scroll.addSubview(wipe)

        bin.image = UIImage(
            systemName: "trash.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .medium)
        )
        bin.tintColor = .white
        bin.contentMode = .center
        bin.bounds = CGRect(x: 0, y: 0, width: 40, height: 30)
        wipe.addSubview(bin)

        count.font = .monospacedDigitSystemFont(ofSize: 15, weight: .semibold)
        count.textColor = .white
        count.textAlignment = .center
        count.bounds = CGRect(x: 0, y: 0, width: 44, height: 20)
        wipe.addSubview(count)

        cap.backgroundColor = .systemBackground
        view.addSubview(cap)
        view.addSubview(bar)

        fill()

        swipe.addTarget(self, action: #selector(slide(_:)))
        swipe.maximumNumberOfTouches = 1
        swipe.delegate = self
        scroll.addGestureRecognizer(swipe)
        scroll.panGestureRecognizer.require(toFail: swipe)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        scroll.frame = view.bounds
        cap.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: view.safeAreaInsets.top)
        // The bar floats a little above the foot of the screen, and the
        // list can be scrolled clear of it.
        let foot = max(view.safeAreaInsets.bottom - 8, 14)
        bar.frame = CGRect(
            x: (view.bounds.width - ActionBar.width) / 2, y: view.bounds.maxY - foot - ActionBar.height,
            width: ActionBar.width, height: ActionBar.height
        )
        scroll.contentInset.bottom = ActionBar.height + 18
        scroll.verticalScrollIndicatorInsets.bottom = ActionBar.height + 18
        heading.frame = CGRect(x: 20, y: 6, width: view.bounds.width - 40, height: 44)
        if phase == .still { arrange() }
    }

    // MARK: The list

    private func fill() {
        rows.forEach { $0.removeFromSuperview() }
        rows = Mail.inbox.map { RowView(message: $0) }
        rows.forEach(scroll.addSubview)
        arrange()
    }

    private func top(of index: Int) -> CGFloat {
        Metrics.header + CGFloat(index) * RowView.height
    }

    /// Puts every message in its place down the list.
    private func arrange() {
        let width = view.bounds.width
        for (index, row) in rows.enumerated() {
            row.bounds = CGRect(x: 0, y: 0, width: width, height: RowView.height)
            row.center = CGPoint(x: width / 2, y: top(of: index) + RowView.height / 2)
        }
        scroll.contentSize = CGSize(width: width, height: top(of: rows.count))
    }

    private func index(at height: CGFloat) -> Int {
        let index = Int(((height - Metrics.header) / RowView.height).rounded(.down))
        return min(max(index, 0), rows.count - 1)
    }

    /// The messages that are slid aside.
    private var taken: ClosedRange<Int> {
        isHeld ? min(first, reached)...max(first, reached) : first...first
    }

    // MARK: Sliding

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        phase == .still && !rows.isEmpty && touch.location(in: scroll).y >= Metrics.header
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        let velocity = swipe.velocity(in: view)
        return velocity.x < 0 && abs(velocity.x) > abs(velocity.y) * 1.2
    }

    @objc private func slide(_ swipe: UIPanGestureRecognizer) {
        let width = view.bounds.width
        switch swipe.state {
        case .began:
            let place = swipe.location(in: scroll)
            first = index(at: place.y - swipe.translation(in: scroll).y)
            reached = first
            pull = 0
            isHeld = false
            phase = .sliding
            wipeTop = top(of: first)
            wipeBottom = wipeTop + RowView.height
            wipe.alpha = 1
            wipe.isHidden = false
            run()
        case .changed:
            guard phase == .sliding else { return }
            pull = max(-swipe.translation(in: scroll).x, 0)
            if !isHeld, pull > width * Metrics.holds {
                isHeld = true
            } else if isHeld, pull < width * Metrics.holds - Metrics.slack {
                isHeld = false
            }
            reached = isHeld ? index(at: swipe.location(in: scroll).y) : first
        case .ended, .cancelled, .failed:
            guard phase == .sliding else { return }
            let speed = swipe.velocity(in: scroll).x
            let goes = swipe.state == .ended && speed < Metrics.refusal && (isHeld || speed < Metrics.flick)
            phase = goes ? .leaving : .returning
            run()
        default:
            break
        }
    }

    // MARK: Moving

    private func run() {
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func step(_ link: CADisplayLink) {
        let elapsed = min(link.targetTimestamp - link.timestamp, 1.0 / 30)
        let width = view.bounds.width
        let taken = taken
        let closing = CGFloat(1 - exp(-elapsed * (phase == .leaving ? Metrics.leave : Metrics.follow)))

        var isMoving = false
        for (index, row) in rows.enumerated() {
            let aim: CGFloat
            switch phase {
            case .sliding: aim = taken.contains(index) ? -pull : 0
            case .leaving: aim = taken.contains(index) ? -(width + 40) : 0
            case .returning, .still: aim = 0
            }
            if phase == .sliding, index == first {
                // The one under the thumb stays under the thumb.
                row.slide = aim
            } else if abs(aim - row.slide) < 0.5 {
                row.slide = aim
            } else {
                row.slide += (aim - row.slide) * closing
                isMoving = true
            }
        }

        // The red runs from the top of the first taken to the bottom of the last.
        if phase == .sliding {
            wipeTop += (top(of: taken.lowerBound) - wipeTop) * closing
            wipeBottom += (top(of: taken.upperBound) + RowView.height - wipeBottom) * closing
        }
        wipe.frame = CGRect(x: 0, y: wipeTop, width: width, height: max(wipeBottom - wipeTop, 0))

        let shown = max(-rows[first].slide, 56)
        let many = taken.count > 1
        let middle = CGPoint(x: width - min(shown, width) / 2, y: wipe.bounds.midY)
        bin.center = CGPoint(x: middle.x, y: middle.y - (many ? 10 : 0))
        bin.alpha = isHeld || phase == .leaving ? 1 : 0.6
        count.center = CGPoint(x: middle.x, y: middle.y + 15)
        count.text = "\(taken.count)"
        count.alpha = many ? 1 : 0

        switch phase {
        case .leaving where taken.allSatisfy({ rows[$0].slide <= -width }):
            stop()
            remove(taken)
        case .returning where !isMoving:
            stop()
            wipe.isHidden = true
            phase = .still
        default:
            break
        }
    }

    private func stop() {
        link?.invalidate()
        link = nil
    }

    /// Takes the messages out and closes the list up over where they were.
    private func remove(_ taken: ClosedRange<Int>) {
        rows[taken].forEach { $0.removeFromSuperview() }
        rows.removeSubrange(taken)
        isHeld = false
        UIView.animate(springDuration: 0.4, bounce: 0) {
            self.arrange()
            self.wipe.frame.size.height = 0
        } completion: { _ in
            self.wipe.isHidden = true
            self.phase = .still
            if self.rows.count < Metrics.few { self.arrive() }
        }
    }

    /// More post, when nearly everything has been cleared.
    private func arrive() {
        fill()
        scroll.setContentOffset(CGPoint(x: 0, y: -scroll.adjustedContentInset.top), animated: false)
        rows.forEach { $0.alpha = 0 }
        UIView.animate(withDuration: 0.35) {
            self.rows.forEach { $0.alpha = 1 }
        }
    }
}
