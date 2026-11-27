import AtelierCore
import Observation
import SwiftTerm
import SwiftUI
import UIKit

/// What the SwiftUI screen needs from the UIKit terminal: the keyboard, whether anything was shown yet, and the keys
/// an iPhone lacks for when they sit in the action rail or at the bottom rather than above the keyboard.
@MainActor
@Observable
final class TerminalController {
    /// The terminal has the keyboard (from the moment it starts coming up until it starts going).
    private(set) var keyboardShown = false
    /// The keyboard is all the way up: the keys at the bottom, under it, step out until it starts going.
    private(set) var keyboardSettled = false
    private(set) var hasContent = false
    /// Ctrl applies to the next key.
    private(set) var controlArmed = false
    @ObservationIgnored weak var terminalView: AtelierTerminalView? {
        didSet { attached = terminalView != nil }
    }
    /// The terminal view is there: the keys at the bottom can type into it.
    private(set) var attached = false
    /// Drags that scrolled nothing because the phone only looks at a program's own screen, counted as each starts,
    /// and whether one is under way: the screen says what would scroll it.
    private(set) var lookingDrags = 0
    private(set) var lookingDragUnderWay = false
    /// An image pasted is on its way, or (for a while) why it didn't go, or what was left out.
    private(set) var imagePaste: ImagePaste?
    @ObservationIgnored private var imagePasteClear: Task<Void, Never>?
    /// Images pasted and not gone yet, in the order they came: a paste during another waits its turn.
    @ObservationIgnored private var queuedImages: [NSItemProvider] = []
    /// A paste held more images than go at a time: the pill says so once the others went.
    @ObservationIgnored private var leftOut = false

    enum ImagePaste: Equatable {
        case sending
        case failed(String)
        case notice(String)
    }

    static let fiveAtATime = "Up to \(perPaste) images at a time: the first \(perPaste) went."
    private static let perPaste = ImagePreparation.perMessage
    @ObservationIgnored private var resetObserver: NSObjectProtocol?

    /// Follows SwiftTerm's own reset of Ctrl after the next key.
    func observeControlReset() {
        guard resetObserver == nil, let terminalView else { return }
        resetObserver = NotificationCenter.default.addObserver(
            forName: .terminalViewControlModifierReset, object: terminalView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.controlArmed = false }
        }
    }

    enum Key {
        case escape, tab, left, up, down, right
        /// ESC CR: a newline inside Claude Code's prompt, where Return would send it.
        case newline
    }

    func press(_ key: Key) {
        guard let terminalView else { return }
        switch key {
        case .escape: terminalView.send([0x1b])
        case .tab: terminalView.send([0x09])
        case .left: terminalView.sendKeyLeft()
        case .up: terminalView.sendKeyUp()
        case .down: terminalView.sendKeyDown()
        case .right: terminalView.sendKeyRight()
        case .newline: terminalView.send([0x1b, 0x0d])
        }
    }

    func toggleControl() {
        guard let terminalView else { return }
        terminalView.controlModifier.toggle()
        controlArmed = terminalView.controlModifier
    }

    func paste(_ text: String) {
        terminalView?.pasteText(text)
    }

    /// A paste's contents (the rail's Paste): as the terminal's own Paste key takes them.
    func paste(providers: [NSItemProvider]) {
        terminalView?.paste(itemProviders: providers)
    }

    /// Images pasted into the terminal go one after another: each made ready, sent, then pasted (its path typed). A
    /// paste during another waits for it; at most five go from one paste, the pill saying so. One that doesn't go
    /// stops those waiting, and the pill says why for a few seconds.
    func pasteImages(_ providers: [NSItemProvider], into stream: TerminalStream) {
        let taken = providers.prefix(ImagePreparation.perMessage)
        if providers.count > taken.count { leftOut = true }
        queuedImages += taken
        guard imagePaste != .sending, !queuedImages.isEmpty else { return }
        imagePasteClear?.cancel()
        imagePaste = .sending
        // What is typed meanwhile follows the last image's path, not the first's.
        stream.holdTyping()
        Task {
            defer { stream.releaseTyping() }
            do {
                while !queuedImages.isEmpty {
                    let provider = queuedImages.removeFirst()
                    guard let data = await ImageIntake.data(provider) else { throw ImagePreparation.Failure.unreadable }
                    let image = try await ImageIntake.prepare(data)
                    try await stream.pasteImage(image)
                }
                if leftOut { show(.notice(Self.fiveAtATime)) } else { imagePaste = nil }
            } catch {
                queuedImages = []
                show(.failed(ImageUpload.problem(error)))
            }
            leftOut = false
        }
    }

    /// Says something on the pill for a few seconds.
    private func show(_ paste: ImagePaste) {
        imagePaste = paste
        imagePasteClear = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, imagePaste == paste else { return }
            imagePaste = nil
        }
    }

    func toggleKeyboard() {
        guard let terminalView else { return }
        if terminalView.isFirstResponder {
            _ = terminalView.resignFirstResponder()
        } else {
            _ = terminalView.becomeFirstResponder()
        }
    }

    func hideKeyboard() {
        guard let terminalView, terminalView.isFirstResponder else { return }
        _ = terminalView.resignFirstResponder()
    }

    func setKeyboard(shown: Bool, settled: Bool) {
        if keyboardShown != shown { keyboardShown = shown }
        if keyboardSettled != settled { keyboardSettled = settled }
    }

    func markContent() {
        if !hasContent { hasContent = true }
    }

    /// Such a drag starts (true) or ends.
    func lookingDrag(started: Bool) {
        if started { lookingDrags += 1 }
        lookingDragUnderWay = started
    }
}

/// The terminal view inside a container that fills the screen when this device owns the size, and otherwise shows
/// the terminal at the size another view gave it, scaled down to fit (protocol §6.3).
struct TerminalHost: UIViewRepresentable {
    let stream: TerminalStream
    let controller: TerminalController
    /// The keys sit in the action rail: none above the keyboard.
    var keysInRail = false
    /// A phone's own terminal: the keyboard's key is the last of the keys (not beside the list, not in the rail).
    var keyboardKey = false
    /// Nothing covers the terminal (a sheet, an alert, the lock, the launch). Covered, the keyboard goes, so nothing
    /// reaches the terminal unseen.
    var keysAllowed = true
    /// The look to wear (the app's, read by the screen so a change updates this view).
    var look: EffectiveLook = .aurora
    /// Taps and drags may reach the program as mouse reports (`TerminalStream.reportsMouse`): off, they stay on the
    /// phone (a tap brings the keyboard, a drag scrolls what the phone holds).
    var reportsMouse = true

    func makeCoordinator() -> Coordinator { Coordinator(stream: stream, controller: controller) }

    func makeUIView(context: Context) -> TerminalContainerView {
        let container = TerminalContainerView()
        context.coordinator.attach(to: container)
        return container
    }

    func updateUIView(_ container: TerminalContainerView, context: Context) {
        context.coordinator.setAccessoryShown(!keysInRail)
        context.coordinator.setKeys(keyboardKey: keyboardKey && !keysInRail, allowed: keysAllowed)
        context.coordinator.wear(look)
        context.coordinator.reportMouse(reportsMouse)
    }

    static func dismantleUIView(_ container: TerminalContainerView, coordinator: Coordinator) {
        coordinator.detach()
    }

    @MainActor
    final class Coordinator: NSObject, TerminalViewDelegate {
        let stream: TerminalStream
        let controller: TerminalController
        private weak var container: TerminalContainerView?
        private var resizeTask: Task<Void, Never>?
        private var reportedOnce = false
        private var observers: [NSObjectProtocol] = []
        private var accessory: TerminalAccessoryBar?

        init(stream: TerminalStream, controller: TerminalController) {
            self.stream = stream
            self.controller = controller
        }

        /// Dresses the terminal and its keys in `look`.
        func wear(_ look: EffectiveLook) {
            container?.wear(look)
            accessory?.wear(look.palette)
        }

        func attach(to container: TerminalContainerView) {
            self.container = container
            container.terminalView.terminalDelegate = self
            controller.terminalView = container.terminalView
            container.onNaturalSize = { [weak self] size in self?.naturalSizeChanged(size) }
            container.terminalView.onLookingDrag = { [weak controller] started in
                controller?.lookingDrag(started: started)
            }
            container.terminalView.onPasteImages = { [weak self] providers in
                guard let self else { return }
                self.controller.pasteImages(providers, into: self.stream)
            }
            controller.observeControlReset()
            let accessory = TerminalAccessoryBar(terminal: container.terminalView, place: .aboveKeyboard)
            accessory.toggleKeyboard = { [weak self] in self?.controller.toggleKeyboard() }
            accessory.hideKeyboard = { [weak self] in self?.controller.hideKeyboard() }
            self.accessory = accessory
            container.terminalView.inputAccessoryView = accessory
            container.onWindow = { [weak self] in self?.coverKeys() }
            // Only the terminal's own keyboard counts (a sheet's text field posts these too).
            let center = NotificationCenter.default
            let follow: [(Notification.Name, Bool?)] = [
                (UIResponder.keyboardWillShowNotification, false), (UIResponder.keyboardDidShowNotification, true),
                (UIResponder.keyboardWillHideNotification, false), (UIResponder.keyboardWillChangeFrameNotification, nil),
            ]
            for (name, settles) in follow {
                observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.followKeyboard(settles: settles) }
                })
            }
            stream.show(in: self) { [weak self] event in self?.apply(event) }
        }

        private var keysAllowed = true

        /// `settles`: the keyboard is all the way up (true), on its way (false), or as it was (nil).
        private func followKeyboard(settles: Bool?) {
            let shown = container?.terminalView.isFirstResponder == true
            controller.setKeyboard(shown: shown, settled: shown && (settles ?? controller.keyboardSettled))
        }

        /// The keyboard's key among the keys (a phone), and whether anything covers the terminal.
        func setKeys(keyboardKey: Bool, allowed: Bool) {
            accessory?.withKeyboardKey = keyboardKey
            keysAllowed = allowed
            coverKeys()
        }

        /// Covered, the terminal lets the keyboard go.
        private func coverKeys() {
            guard !keysAllowed, let terminal = container?.terminalView, terminal.isFirstResponder else { return }
            _ = terminal.resignFirstResponder()
        }

        /// SwiftTerm's own switch for every mouse report it would send: taps, drags (and `ProgramScroll`'s, which
        /// asks it), a pointer's moves.
        func reportMouse(_ reports: Bool) {
            guard let terminalView = container?.terminalView, terminalView.allowMouseReporting != reports else { return }
            terminalView.allowMouseReporting = reports
        }

        /// The keys above the keyboard, or not (folding and unfolding change it live).
        func setAccessoryShown(_ shown: Bool) {
            guard let terminalView = container?.terminalView else { return }
            let wanted: UIView? = shown ? accessory : nil
            guard terminalView.inputAccessoryView !== wanted else { return }
            terminalView.inputAccessoryView = wanted
            if terminalView.isFirstResponder { terminalView.reloadInputViews() }
        }

        func detach() {
            stream.stopShowing(in: self)
            resizeTask?.cancel()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
        }

        /// The view's own size changed (rotation, keyboard). The first report attaches at once; later ones wait
        /// for the keyboard animation to settle.
        private func naturalSizeChanged(_ size: TerminalSize) {
            resizeTask?.cancel()
            if !reportedOnce {
                reportedOnce = true
                stream.setViewSize(size)
                return
            }
            resizeTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(140))
                guard !Task.isCancelled else { return }
                self?.stream.setViewSize(size)
            }
        }

        private func apply(_ event: TerminalEvent) {
            guard let container else { return }
            switch event {
            case .reset(let size, let data):
                container.show(size: size, owned: size == stream.viewSize)
                // RIS clears screen, scrollback and modes; the palette stays.
                container.terminalView.resetToInitialState()
                container.terminalView.feed(text: data)
                controller.markContent()
            case .output(let data):
                container.terminalView.feed(text: data)
            case .resize(let size, let owned):
                UIView.animate(withDuration: 0.24, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
                    container.show(size: size, owned: owned)
                }
            case .ended:
                break
            }
        }

        // MARK: TerminalViewDelegate

        func send(source: TerminalView, data: ArraySlice<UInt8>) {
            stream.send(String(decoding: data, as: UTF8.self))
        }

        func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
            container?.emulatorSize = TerminalSize(cols: newCols, rows: newRows)
        }

        func setTerminalTitle(source: TerminalView, title: String) {}
        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
        func scrolled(source: TerminalView, position: Double) {}
        func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}

        func requestOpenLink(source: TerminalView, request: TerminalLinkRequest) {
            // Only real web links, opened by the system browser.
            guard let url = URL(string: request.link), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
                return
            }
            UIApplication.shared.open(url)
        }

        func clipboardCopy(source: TerminalView, content: Data) {
            if let text = String(data: content, encoding: .utf8) { UIPasteboard.general.string = text }
        }
    }
}

/// Lays the terminal out: filling the space (this device's size), or at a size another view owns, scaled to fit.
final class TerminalContainerView: UIView {
    let terminalView = AtelierTerminalView()
    /// The emulator's current size, as SwiftTerm reports it.
    var emulatorSize = TerminalSize(cols: 80, rows: 25)
    var onNaturalSize: ((TerminalSize) -> Void)?
    /// nil: fill. Otherwise the size to show, scaled down to fit.
    private var fixedSize: TerminalSize?
    private var lastNatural: TerminalSize?
    private let insets = UIEdgeInsets(top: 4, left: 6, bottom: 4, right: 6)
    /// The container got a window (or lost it).
    var onWindow: (() -> Void)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        onWindow?()
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(LiveLook.shared.look.terminalPalette.background)
        clipsToBounds = true
        addSubview(terminalView)
    }

    /// Wears `look`: the margins in the terminal's background, and the terminal laid out again when its cells
    /// changed size (a new font, size or line height).
    func wear(_ look: EffectiveLook) {
        let before = terminalView.applied?.terminal
        backgroundColor = UIColor(look.terminalPalette.background)
        terminalView.apply(look)
        let after = look.terminal
        if before?.font != after.font || before?.size != after.size || before?.lineHeight != after.lineHeight {
            setNeedsLayout()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used from storyboards") }

    /// One cell, from the font: the optimal frame of the current size, divided by that size.
    private var cellSize: CGSize {
        let optimal = terminalView.getOptimalFrameSize()
        return CGSize(width: optimal.width / CGFloat(max(emulatorSize.cols, 1)),
                      height: optimal.height / CGFloat(max(emulatorSize.rows, 1)))
    }

    func show(size: TerminalSize, owned: Bool) {
        fixedSize = owned ? nil : size
        setNeedsLayout()
        layoutIfNeeded()
        // Resize the emulator now, before any output for the new size is fed.
        terminalView.layoutIfNeeded()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let area = bounds.inset(by: insets)
        let cell = cellSize
        guard area.width > cell.width * 2, area.height > cell.height * 2, cell.width > 0, cell.height > 0 else { return }
        let natural = TerminalSize(cols: Int(area.width / cell.width), rows: Int(area.height / cell.height))
        terminalView.transform = .identity
        if let fixed = fixedSize, fixed != natural {
            // A whole number of cells, plus half a point so rounding never loses a row.
            let width = CGFloat(fixed.cols) * cell.width + 0.5
            let height = CGFloat(fixed.rows) * cell.height + 0.5
            let scale = min(area.width / width, area.height / height, 1)
            terminalView.frame = CGRect(x: 0, y: 0, width: width, height: height)
            terminalView.transform = CGAffineTransform(scaleX: scale, y: scale)
            terminalView.center = CGPoint(x: area.midX, y: area.minY + height * scale / 2)
        } else {
            terminalView.frame = area
        }
        if natural != lastNatural {
            lastNatural = natural
            onNaturalSize?(natural)
        }
    }
}
