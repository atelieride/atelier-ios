import AtelierCore
import SwiftTerm
import UIKit

/// Scrolls a program that tracks the mouse the way a list scrolls. Full-screen Claude Code keeps its transcript
/// itself, so the phone can only ask it to move: a one-finger drag sends one wheel notch per line the finger travels,
/// a flick keeps sending them while the glide eases out as a list's does, and a touch stops the glide without
/// counting as a tap.
///
/// SwiftTerm's own one-finger wheel stops dead with the finger. It waits for this one and still handles what this
/// leaves: an alternate screen that doesn't track the mouse (cursor keys). Two fingers still scroll the local
/// scrollback.
///
/// While the terminal reports no mouse (the phone only looks), a drag over a program's own screen scrolls nothing:
/// the phone holds none of its lines, and nothing may reach the program. That drag is still noticed, beside every
/// other gesture and taking none, so the screen can say what would scroll it (`onLookingDrag`).
@MainActor
final class ProgramScroll: NSObject, UIGestureRecognizerDelegate {
    private let pan = UIPanGestureRecognizer()
    /// Takes the tap that stopped a glide, so the terminal doesn't get it too (a click, the keyboard).
    private let stopTap = UITapGestureRecognizer()
    /// A vertical drag over a program's own screen while the terminal reports no mouse.
    private let lookingDrag = UIPanGestureRecognizer()
    /// Such a drag starts (true) or ends (false).
    var onLookingDrag: ((Bool) -> Void)?
    private weak var view: AtelierTerminalView?
    private var lines = WheelLines()
    /// Where the finger went down, in the view's visible area: the cell the notches name.
    private var anchor = CGPoint.zero
    private var glide: Glide?
    private var glideStart: CFTimeInterval = 0
    private var glideEnd: Double = 0
    private var glided: Double = 0
    private var displayLink: CADisplayLink?
    /// When a touch last stopped a glide.
    private var stoppedGlideAt: CFTimeInterval?
    /// A bound on the notches sent at once, for the program's sake.
    private static let maxLinesPerStep = 12

    var isGliding: Bool { glide != nil }

    func attach(to view: AtelierTerminalView) {
        self.view = view
        pan.maximumNumberOfTouches = 1
        pan.addTarget(self, action: #selector(panned(_:)))
        pan.delegate = self
        stopTap.addTarget(self, action: #selector(stopTapped))
        stopTap.delegate = self
        lookingDrag.addTarget(self, action: #selector(lookedDragging(_:)))
        lookingDrag.delegate = self
        // It only notices: the touches still reach the terminal as if it weren't there.
        lookingDrag.cancelsTouchesInView = false
        view.addGestureRecognizer(pan)
        view.addGestureRecognizer(stopTap)
        view.addGestureRecognizer(lookingDrag)
        view.gestureRecognizers?.forEach(adopt)
    }

    /// SwiftTerm's recognizers wait for these: its one-finger wheel (the only pan it limits to one touch) for the
    /// drag, its taps for the tap that stops a glide.
    func adopt(_ recognizer: UIGestureRecognizer) {
        guard let view, recognizer !== pan, recognizer !== stopTap, recognizer !== lookingDrag else { return }
        if let other = recognizer as? UIPanGestureRecognizer {
            if other !== view.panGestureRecognizer, other.maximumNumberOfTouches == 1 { other.require(toFail: pan) }
        } else if recognizer is UITapGestureRecognizer {
            recognizer.require(toFail: stopTap)
        }
    }

    /// A touch landed on the terminal: a list stops gliding under the finger, and so does this.
    func touchedDown() {
        guard isGliding else { return }
        stopGlide()
        stoppedGlideAt = CACurrentMediaTime()
    }

    func stopGlide() {
        displayLink?.invalidate()
        displayLink = nil
        glide = nil
        lines.reset()
    }

    // MARK: Drag

    /// The program tracks the mouse and the view reports it.
    private var programTracksMouse: Bool {
        guard let view, view.allowMouseReporting, let state = view.terminalInputStateSnapshot() else { return false }
        return state.mouseMode != .off
    }

    @objc private func panned(_ pan: UIPanGestureRecognizer) {
        guard let view else { return }
        switch pan.state {
        case .began:
            stopGlide()
            stoppedGlideAt = nil
            anchor = pan.location(in: view)
            anchor.y -= view.contentOffset.y
            // The travel before the drag was recognised is dropped, as a list does: the screen starts moving from
            // where the finger is.
            pan.setTranslation(.zero, in: view)
        case .changed:
            let travel = pan.translation(in: view).y
            pan.setTranslation(.zero, in: view)
            send(Double(travel))
        case .ended:
            startGlide(velocity: Double(pan.velocity(in: view).y))
        default:
            lines.reset()
        }
    }

    /// Sends the notches this travel is worth; false once the program no longer tracks the mouse.
    @discardableResult
    private func send(_ travel: Double) -> Bool {
        guard let view, programTracksMouse, let state = view.terminalInputStateSnapshot() else { return false }
        let cols = max(state.dimensions.cols, 1)
        let rows = max(state.dimensions.rows, 1)
        // One cell, from the font (the view's own coordinates, as the travel; a scaled view scales both).
        let optimal = view.getOptimalFrameSize()
        let cell = CGSize(width: optimal.width / CGFloat(cols), height: optimal.height / CGFloat(rows))
        guard cell.width > 0, cell.height > 0 else { return true }
        let count = lines.take(travel, lineHeight: Double(cell.height))
        guard count != 0 else { return true }
        let col = min(max(Int(anchor.x / cell.width), 0), cols - 1)
        let row = min(max(Int(anchor.y / cell.height), 0), rows - 1)
        // 4 is the wheel up (back toward earlier lines), 5 down. Ctrl armed for the next key stays for that key.
        for _ in 0..<min(abs(count), Self.maxLinesPerStep) {
            view.sendMouseEvent(button: count > 0 ? 4 : 5, release: false, col: col, row: row,
                                pixelX: Int(max(anchor.x, 0)), pixelY: Int(max(anchor.y, 0)))
        }
        return true
    }

    // MARK: Glide

    private func startGlide(velocity: Double) {
        guard let view else { return }
        let glide = Glide(velocity: velocity)
        // Less than half a line left can't move the screen any more.
        let rows = max(view.terminalInputStateSnapshot()?.dimensions.rows ?? 1, 1)
        let end = glide.duration(rest: Double(view.getOptimalFrameSize().height) / Double(rows) / 2)
        guard end > 0 else {
            lines.reset()
            return
        }
        self.glide = glide
        glideStart = CACurrentMediaTime()
        glideEnd = end
        glided = 0
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    @objc private func step(_ link: CADisplayLink) {
        guard let glide, view != nil else {
            stopGlide()
            return
        }
        let elapsed = min(link.targetTimestamp - glideStart, glideEnd)
        let travel = glide.travel(at: elapsed)
        let delta = travel - glided
        glided = travel
        if !send(delta) || elapsed >= glideEnd { stopGlide() }
    }

    // MARK: Looking

    /// The terminal reports no mouse and shows a program's own screen (the alternate one, which keeps no lines above
    /// it): a drag has nothing to scroll here.
    var onlyLooksAtProgramScreen: Bool {
        guard let view, !view.allowMouseReporting, let state = view.terminalInputStateSnapshot() else { return false }
        return state.isAlternateBuffer
    }

    @objc private func lookedDragging(_ drag: UIPanGestureRecognizer) {
        switch drag.state {
        case .began: onLookingDrag?(true)
        case .ended, .cancelled, .failed: onLookingDrag?(false)
        default: break
        }
    }

    // MARK: UIGestureRecognizerDelegate

    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        if recognizer === pan { return programTracksMouse }
        if recognizer === lookingDrag {
            guard let view, onlyLooksAtProgramScreen else { return false }
            let velocity = lookingDrag.velocity(in: view)
            return abs(velocity.y) > abs(velocity.x)
        }
        if recognizer === stopTap {
            // Only the tap whose touch stopped a glide, and only once.
            guard let at = stoppedGlideAt, CACurrentMediaTime() - at < 0.6 else { return false }
            stoppedGlideAt = nil
            return true
        }
        return true
    }

    /// The looking drag goes along with every other gesture, SwiftTerm's included: it takes nothing from them.
    func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        recognizer === lookingDrag || other === lookingDrag
    }

    @objc private func stopTapped() {}
}
