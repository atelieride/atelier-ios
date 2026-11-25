import AtelierCore
import SwiftTerm
import UIKit

/// The keys an iPhone keyboard lacks, above it: Esc · Tab · Ctrl (sticky: applies to the next key) · arrows (repeat
/// while held) · ⇧⏎ (ESC CR, Claude Code's newline) · Paste.
final class TerminalAccessoryBar: UIInputView {
    private weak var terminal: AtelierTerminalView?
    private let stack = UIStackView()
    private var ctrlButton: UIButton?
    private var repeatTimer: Timer?
    private let haptics = UIImpactFeedbackGenerator(style: .light)
    /// The colors the keys wear: the look the app wears.
    private var palette = LiveLook.shared.look.palette

    init(terminal: AtelierTerminalView) {
        self.terminal = terminal
        super.init(frame: CGRect(x: 0, y: 0, width: 390, height: 50), inputViewStyle: .default)
        allowsSelfSizing = true
        backgroundColor = UIColor(palette.bg1)
        build()
        NotificationCenter.default.addObserver(self, selector: #selector(controlReset),
                                               name: .terminalViewControlModifierReset, object: terminal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used from storyboards") }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: 50) }

    /// Wears another look: the keys are made again in its colors.
    func wear(_ palette: ThemePalette) {
        guard palette != self.palette else { return }
        self.palette = palette
        backgroundColor = UIColor(palette.bg1)
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        subviews.forEach { $0.removeFromSuperview() }
        build()
    }

    private func build() {
        let hairline = UIView()
        hairline.backgroundColor = UIColor(palette.line)
        hairline.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hairline)

        // Nine keys sharing the width, so all of them (Paste included) fit a phone; capped on iPad.
        stack.axis = .horizontal
        stack.spacing = 5
        stack.alignment = .center
        stack.distribution = .fillEqually
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        let fill = stack.widthAnchor.constraint(equalTo: widthAnchor, constant: -16)
        fill.priority = .defaultHigh
        NSLayoutConstraint.activate([
            hairline.topAnchor.constraint(equalTo: topAnchor),
            hairline.leadingAnchor.constraint(equalTo: leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: trailingAnchor),
            hairline.heightAnchor.constraint(equalToConstant: 1),
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 1),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            fill,
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 620),
        ])

        let esc = key(title: "esc", label: "Escape", id: "key-esc") { $0.send([0x1b]) }
        let tab = key(title: "tab", label: "Tab", id: "key-tab") { $0.send([0x09]) }
        let ctrl = key(title: "ctrl", label: "Control", id: "key-ctrl") { [weak self] terminal in
            terminal.controlModifier.toggle()
            self?.styleCtrl()
        }
        ctrlButton = ctrl
        let arrows = [
            arrow("arrow.left", label: "Left", id: "key-left") { $0.sendKeyLeft() },
            arrow("arrow.up", label: "Up", id: "key-up") { $0.sendKeyUp() },
            arrow("arrow.down", label: "Down", id: "key-down") { $0.sendKeyDown() },
            arrow("arrow.right", label: "Right", id: "key-right") { $0.sendKeyRight() },
        ]
        // ESC CR: a newline inside Claude Code's prompt, where Return would send it.
        let newline = key(title: "⇧⏎", label: "New line", id: "key-newline") { $0.send([0x1b, 0x0d]) }
        for view in [esc, tab, ctrl] + arrows + [newline, pasteControl()] { stack.addArrangedSubview(view) }
        // A wider gap between the groups.
        stack.setCustomSpacing(11, after: ctrl)
        stack.setCustomSpacing(11, after: arrows[3])
        styleCtrl()
    }

    private func baseConfiguration() -> UIButton.Configuration {
        var configuration = UIButton.Configuration.filled()
        configuration.baseBackgroundColor = UIColor(palette.bg3)
        configuration.baseForegroundColor = UIColor(palette.text2)
        configuration.background.strokeColor = UIColor(palette.lineStrong)
        configuration.background.strokeWidth = 1
        configuration.cornerStyle = .fixed
        configuration.background.cornerRadius = 8
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 2, bottom: 0, trailing: 2)
        return configuration
    }

    private func key(title: String, label: String, id: String,
                     action: @escaping (AtelierTerminalView) -> Void) -> UIButton {
        var configuration = baseConfiguration()
        var attributes = AttributeContainer()
        attributes.font = UIFont(name: "JetBrainsMonoNL-Medium", size: 13) ?? .monospacedSystemFont(ofSize: 13, weight: .medium)
        configuration.attributedTitle = AttributedString(title, attributes: attributes)
        // One line always: a narrow key clips its label's padding, never wraps "ctrl".
        configuration.titleLineBreakMode = .byClipping
        let button = UIButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in
            guard let self, let terminal = self.terminal else { return }
            self.haptics.impactOccurred(intensity: 0.6)
            action(terminal)
        })
        finish(button, label: label, id: id, minWidth: 30)
        return button
    }

    /// Arrows repeat while held, like a hardware keyboard.
    private func arrow(_ symbol: String, label: String, id: String,
                       action: @escaping @MainActor (AtelierTerminalView) -> Void) -> UIButton {
        var configuration = baseConfiguration()
        configuration.image = UIImage(systemName: symbol,
                                      withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))
        let button = UIButton(configuration: configuration)
        button.addAction(UIAction { [weak self] _ in
            guard let self, let terminal = self.terminal else { return }
            self.haptics.impactOccurred(intensity: 0.5)
            action(terminal)
            self.startRepeat { action(terminal) }
        }, for: .touchDown)
        for event: UIControl.Event in [.touchUpInside, .touchUpOutside, .touchCancel] {
            button.addAction(UIAction { [weak self] _ in self?.stopRepeat() }, for: event)
        }
        finish(button, label: label, id: id, minWidth: 30)
        return button
    }

    private func finish(_ button: UIButton, label: String, id: String, minWidth: CGFloat) {
        button.accessibilityLabel = label
        button.accessibilityIdentifier = id
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.heightAnchor.constraint(equalToConstant: 36),
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: minWidth),
        ])
        button.configurationUpdateHandler = { button in
            // Pressed, a key darkens a step; nothing shrinks or shifts.
            button.alpha = button.isHighlighted ? 0.72 : 1
        }
    }

    private func pasteControl() -> UIView {
        let configuration = UIPasteControl.Configuration()
        configuration.displayMode = .iconOnly
        configuration.cornerStyle = .fixed
        configuration.cornerRadius = 8
        configuration.baseBackgroundColor = UIColor(palette.bg3)
        configuration.baseForegroundColor = UIColor(palette.text2)
        let control = UIPasteControl(configuration: configuration)
        control.target = terminal
        control.accessibilityIdentifier = "key-paste"
        control.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            control.heightAnchor.constraint(equalToConstant: 36),
        ])
        return control
    }

    private func styleCtrl() {
        guard let button = ctrlButton, var configuration = button.configuration else { return }
        let armed = terminal?.controlModifier ?? false
        configuration.baseBackgroundColor = UIColor(armed ? palette.violet : palette.bg3)
        configuration.baseForegroundColor = UIColor(armed ? palette.onBrand : palette.text2)
        configuration.background.strokeColor = UIColor(armed ? palette.violetSoft : palette.lineStrong)
        button.configuration = configuration
        button.accessibilityValue = armed ? "on" : "off"
    }

    @objc private func controlReset() {
        styleCtrl()
    }

    private func startRepeat(_ action: @escaping @MainActor () -> Void) {
        stopRepeat()
        repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.42, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.065, repeats: true) { _ in
                    MainActor.assumeIsolated { action() }
                }
            }
        }
    }

    private func stopRepeat() {
        repeatTimer?.invalidate()
        repeatTimer = nil
    }
}
