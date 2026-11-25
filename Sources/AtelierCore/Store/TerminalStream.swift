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

    /// Where events go; set by the view. Events before it is set are kept for it.
    @ObservationIgnored public var sink: ((TerminalEvent) -> Void)? {
        didSet { flush() }
    }

    @ObservationIgnored private var buffered: [TerminalEvent] = []
    @ObservationIgnored private weak var connection: ComputerConnection?
    /// The size the host was last told (by attach or resize): the one it restores when the device types.
    @ObservationIgnored private var lastSentSize: TerminalSize?
    @ObservationIgnored private(set) var everAttached = false

    /// Whether the view asked to attach fitted: to see the terminal at the computer's size, without resizing it until
    /// the person types. The connection decides whether the computer is told so; the newest `openTerminal` sets it.
    public internal(set) var fit: Bool
    /// Whether the attach in force asked the computer to keep its size.
    @ObservationIgnored private(set) var attachedFit = false

    init(id: String, fit: Bool = false, connection: ComputerConnection) {
        self.id = id
        self.fit = fit
        self.connection = connection
    }

    public var pendingEventCount: Int { buffered.count }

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

    /// Typed or pasted text. Typing takes the size back (§6.3).
    public func send(_ text: String) {
        guard phase == .live || phase == .attaching, let connection, let viewSize else { return }
        if !ownsSize {
            if lastSentSize != viewSize { sendResize(viewSize) }
            takeOwnership(viewSize)
        }
        for message in DeviceMessage.input(id: id, text: text) { connection.send(message) }
    }

    /// "Fit to iPhone": take the size back from the window that owns it.
    public func takeSize() {
        guard phase == .live || phase == .attaching, let viewSize else { return }
        sendResize(viewSize)
        takeOwnership(viewSize)
    }

    private func sendResize(_ size: TerminalSize) {
        lastSentSize = size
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
        lastSentSize = size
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
        emit(.reset(size, data))
    }

    func receiveOutput(_ data: String) {
        emit(.output(data))
    }

    func receiveSize(_ size: TerminalSize) {
        hostSize = size
        ownsSize = size == viewSize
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
