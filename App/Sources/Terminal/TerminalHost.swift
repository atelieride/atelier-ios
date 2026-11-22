import AtelierCore
import Observation
import SwiftTerm
import SwiftUI
import UIKit

/// What the SwiftUI screen needs from the UIKit terminal: the keyboard, and whether anything was shown yet.
@MainActor
@Observable
final class TerminalController {
    private(set) var keyboardShown = false
    private(set) var hasContent = false
    @ObservationIgnored weak var terminalView: AtelierTerminalView?

    func toggleKeyboard() {
        guard let terminalView else { return }
        if terminalView.isFirstResponder {
            _ = terminalView.resignFirstResponder()
        } else {
            _ = terminalView.becomeFirstResponder()
        }
    }

    func setKeyboardShown(_ shown: Bool) {
        if keyboardShown != shown { keyboardShown = shown }
    }

    func markContent() {
        if !hasContent { hasContent = true }
    }
}

/// The terminal view inside a container that fills the screen when this device owns the size, and otherwise shows
/// the terminal at the size another view gave it, scaled down to fit (protocol §6.3).
struct TerminalHost: UIViewRepresentable {
    let stream: TerminalStream
    let controller: TerminalController

    func makeCoordinator() -> Coordinator { Coordinator(stream: stream, controller: controller) }

    func makeUIView(context: Context) -> TerminalContainerView {
        let container = TerminalContainerView()
        context.coordinator.attach(to: container)
        return container
    }

    func updateUIView(_ container: TerminalContainerView, context: Context) {}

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

        init(stream: TerminalStream, controller: TerminalController) {
            self.stream = stream
            self.controller = controller
        }

        func attach(to container: TerminalContainerView) {
            self.container = container
            container.terminalView.terminalDelegate = self
            controller.terminalView = container.terminalView
            container.onNaturalSize = { [weak self] size in self?.naturalSizeChanged(size) }
            let accessory = TerminalAccessoryBar(terminal: container.terminalView)
            container.terminalView.inputAccessoryView = accessory
            let center = NotificationCenter.default
            observers.append(center.addObserver(forName: UIResponder.keyboardWillShowNotification, object: nil,
                                                queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.controller.setKeyboardShown(true) }
            })
            observers.append(center.addObserver(forName: UIResponder.keyboardWillHideNotification, object: nil,
                                                queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.controller.setKeyboardShown(false) }
            })
            stream.sink = { [weak self] event in self?.apply(event) }
        }

        func detach() {
            stream.sink = nil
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

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(hex: 0x08080F)
        clipsToBounds = true
        addSubview(terminalView)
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
