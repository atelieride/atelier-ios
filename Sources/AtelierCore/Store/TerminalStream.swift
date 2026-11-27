import Foundation
import Observation

/// What a terminal view does with a stream.
public enum TerminalEvent: Equatable, Sendable {
    /// Start over from this screen (a `snapshot`): clear, set the size, feed the data.
    case reset(TerminalSize, String)
    case output(String)
    /// The terminal's size changed. `owned`: it is this device's own size again (fill the view); otherwise another
    /// view owns it and the device shows it scaled to fit (protocol §6.3).
    case resize(TerminalSize, owned: Bool)
    /// The terminal ended.
    case ended
}

/// One session's terminal as this device watches it: attach, output in order, input, and who owns the size.
@MainActor
@Observable
public final class TerminalStream: Identifiable {
    public enum Phase: Equatable, Sendable {
        /// Not attached: the view's size isn't known yet, or the computer isn't online.
        case waiting
        case attaching
        case live
        case ended
        case failed(String)
    }

    public nonisolated let id: String
    public private(set) var phase: Phase = .waiting
    /// Whether the terminal has this device's size; false while an Atelier window owns it.
    public private(set) var ownsSize = true
    /// The terminal's size on the computer.
    public private(set) var hostSize: TerminalSize?
    /// What fits this device's view.
    public private(set) var viewSize: TerminalSize?

    /// Where events go: the newest view's (`show(in:)`). Events before there is one are kept for it.
    @ObservationIgnored public var sink: ((TerminalEvent) -> Void)? {
        didSet { flush() }
    }

    @ObservationIgnored private var buffered: [TerminalEvent] = []
    /// The views drawing the terminal, the newest last: it alone gets the events.
    @ObservationIgnored private var views: [(owner: ObjectIdentifier, draw: (TerminalEvent) -> Void)] = []
    @ObservationIgnored private weak var connection: ComputerConnection?
    /// The size the host took from this device and has, as far as the device knows: from a plain attach or a resize.
    /// None after a fitted attach (the host kept its own, even when its snapshot names the device's: an Atelier that
    /// doesn't know the terminal's size answers with that) or once the host says it has another. Input that takes the
    /// size tells the host with a resize first unless it has this one: Atelier takes the size on `input` only for
    /// typing (text, Enter, Backspace, Ctrl+C, a paste), not for an arrow, Esc, Tab or a mouse report.
    @ObservationIgnored private var givenSize: TerminalSize?
    /// The size the attach in force asked for, while a fitted snapshot naming it may still mean an Atelier that doesn't
    /// know the terminal's size: until this device sends a size, or the host names one other than this device's.
    @ObservationIgnored private var askedSize: TerminalSize?
    @ObservationIgnored private(set) var everAttached = false
    /// Pastes of images under way (`holdTyping`): what is typed meanwhile waits, so it lands after their paths.
    @ObservationIgnored private var typingHolds = 0
    @ObservationIgnored private var heldInput: [String] = []

    /// Whether the view asked to attach fitted: to see the terminal at the computer's size, without resizing it until
    /// the person types. The connection decides whether the computer is told so; the newest `openTerminal` sets it.
    public internal(set) var fit: Bool
    /// Whether the attach in force asked the computer to keep its size.
    private(set) var attachedFit = false

    init(id: String, fit: Bool = false, connection: ComputerConnection) {
        self.id = id
        self.fit = fit
        self.connection = connection
    }

    public var pendingEventCount: Int { buffered.count }

    /// Whether taps and drags may reach the program as mouse reports (a click, a wheel notch). Attached to keep the
    /// computer's size, the terminal is only looked at whenever it is at that size: before the person types there or
    /// takes the size, and again once an Atelier window takes it back. A report is input, and input takes the size
    /// (§6.3); typing still goes, and takes it.
    public var reportsMouse: Bool { !onlyLooks }

    /// Attached to keep the computer's size, and at that size now: an Atelier window shows the terminal and has it.
    private var onlyLooks: Bool { attachedFit && !ownsSize }

    /// A view starts drawing the terminal and gets its events. Taking over from a view that drew it already (two of
    /// the session's screens, one coming while the other is still going: their fades overlap), it has drawn nothing
    /// yet: the computer is asked for the screen again.
    public func show(in owner: AnyObject, _ draw: @escaping (TerminalEvent) -> Void) {
        let key = ObjectIdentifier(owner)
        views.removeAll { $0.owner == key }
        let takesOver = !views.isEmpty
        views.append((key, draw))
        sink = draw
        if takesOver { redraw() }
    }

    /// A view stops drawing it. The newest one going hands the events back to the one before it, with a fresh screen;
    /// an older one going changes nothing.
    public func stopShowing(in owner: AnyObject) {
        let key = ObjectIdentifier(owner)
        guard let index = views.lastIndex(where: { $0.owner == key }) else { return }
        let wasNewest = index == views.count - 1
        views.remove(at: index)
        guard wasNewest else { return }
        sink = views.last?.draw
        if sink != nil { redraw() }
    }

    /// A fresh snapshot for the view that draws it now; one already on its way (attaching) does.
    private func redraw() {
        guard phase == .live else { return }
        connection?.reattach(self)
    }

    // MARK: From the view

    public func setViewSize(_ size: TerminalSize) {
        let size = size.clamped
        guard size != viewSize else { return }
        viewSize = size
        switch phase {
        case .waiting:
            connection?.attachIfPossible(self)
        case .attaching, .live:
            // Resizing is taking the size (§6.3): only the owner says it.
            if ownsSize { sendResize(size) }
        case .ended, .failed:
            break
        }
    }

    /// What the terminal view sends: the person's input (text, a key, a paste, a click or a wheel notch), which takes
    /// the size back (§6.3), or the terminal's own answers to its program, which never do: a screen that turns focus
    /// reporting on (full-screen Claude Code's) is answered with a focus report as soon as it is drawn, with nobody
    /// typing. While the phone only looks those answers stay here; the Atelier window that has the terminal answers
    /// its program.
    public func send(_ text: String) {
        guard phase == .live || phase == .attaching, let connection, let viewSize else { return }
        // Typing waits for an image on its way; the terminal's own answers type nothing and go.
        if typingHolds > 0, !TerminalReply.only(text) {
            heldInput.append(text)
            return
        }
        if TerminalReply.only(text) {
            if onlyLooks { return }
        } else {
            if givenSize != viewSize { sendResize(viewSize) }
            if !ownsSize { takeOwnership(viewSize) }
        }
        for message in DeviceMessage.input(id: id, text: text) { connection.send(message) }
    }

    /// Pastes an image as Atelier's own Paste does (protocol §6.2 `image`, then `paste`): the computer keeps the
    /// image in a file and types its path. Sending the image types nothing; the paste is typing, so it takes the size
    /// as a text paste does (§6.3), the view's size told first unless the computer has it.
    public func pasteImage(_ image: OutgoingImage) async throws {
        guard phase == .live || phase == .attaching, let connection else { throw RequestError.notConnected }
        holdTyping()
        defer { releaseTyping() }
        let reference = try await connection.uploadImage(image, for: id)
        guard phase == .live || phase == .attaching, let viewSize else { throw RequestError.connectionLost }
        if givenSize != viewSize { sendResize(viewSize) }
        if !ownsSize { takeOwnership(viewSize) }
        do {
            try await connection.paste(reference, into: id)
        } catch RequestError.host(.invalid, let message) where message == ConversationStream.imageGone {
            // The computer let it go: sent again once, quietly.
            connection.releaseImages([image], in: id)
            try await connection.paste(try await connection.uploadImage(image, for: id), into: id)
        }
        // A paste typed uses its image up.
        connection.releaseImages([image], in: id)
    }

    /// Typing waits from here until `releaseTyping`: a paste of several images holds it from the first image being
    /// read until the last one's path is typed (or one didn't go). Holds nest.
    public func holdTyping() {
        typingHolds += 1
    }

    /// What was typed meanwhile goes once the last hold is let go.
    public func releaseTyping() {
        typingHolds = max(0, typingHolds - 1)
        guard typingHolds == 0 else { return }
        let held = heldInput
        heldInput = []
        held.forEach(send)
    }

    /// "Fit to iPhone": take the size back from the window that owns it.
    public func takeSize() {
        guard phase == .live || phase == .attaching, let viewSize else { return }
        sendResize(viewSize)
        takeOwnership(viewSize)
    }

    private func sendResize(_ size: TerminalSize) {
        givenSize = size
        askedSize = nil
        connection?.send(.resize(id: id, cols: size.cols, rows: size.rows))
    }

    private func takeOwnership(_ size: TerminalSize) {
        ownsSize = true
        hostSize = size
        emit(.resize(size, owned: true))
    }

    // MARK: From the connection

    /// `fit`: the host keeps its own size, so the size is not ours until the snapshot says so or the person types.
    func attaching(size: TerminalSize, fit: Bool = false) {
        phase = .attaching
        everAttached = true
        givenSize = fit ? nil : size
        askedSize = size
        attachedFit = fit
        hostSize = fit ? nil : size
        ownsSize = !fit
    }

    func attached() {
        if phase == .attaching { phase = .live }
    }

    func receiveSnapshot(_ size: TerminalSize, data: String) {
        hostSize = size
        ownsSize = size == viewSize
        if !ownsSize { givenSize = nil }
        emit(.reset(size, data))
        // Fitted, a snapshot that names the size the attach asked for may come from an Atelier that doesn't know the
        // terminal's size (it names the device's) while the terminal has another: the terminal gets the view's size
        // at once (the keyboard or a rotation may have changed it meanwhile), the device takes it, and the program
        // redraws at it. Where the computer has that size already, nothing changes. Any other size is a window's: the
        // device only looks.
        guard attachedFit, givenSize == nil, size == askedSize, let viewSize else { return }
        sendResize(viewSize)
        if !ownsSize { takeOwnership(viewSize) }
    }

    func receiveOutput(_ data: String) {
        emit(.output(data))
    }

    func receiveSize(_ size: TerminalSize) {
        hostSize = size
        ownsSize = size == viewSize
        if !ownsSize {
            givenSize = nil
            // The computer knows the terminal's size now: a snapshot naming the asked size is no sign it doesn't.
            askedSize = nil
        }
        emit(.resize(size, owned: ownsSize))
    }

    func receiveExit() {
        phase = .ended
        emit(.ended)
    }

    func failed(_ message: String) {
        phase = .failed(message)
    }

    /// Back to not attached, to attach again (fitted, after a plain attach).
    func detachedForReattach() {
        phase = .waiting
    }

    func connectionLost() {
        if phase == .attaching || phase == .live { phase = .waiting }
    }

    func closed() {
        views = []
        sink = nil
        buffered = []
    }

    private func emit(_ event: TerminalEvent) {
        if let sink {
            sink(event)
            return
        }
        // A new screen replaces whatever was waiting for the view.
        if case .reset = event { buffered = [] }
        buffered.append(event)
    }

    private func flush() {
        guard let sink, !buffered.isEmpty else { return }
        let events = buffered
        buffered = []
        events.forEach(sink)
    }
}
