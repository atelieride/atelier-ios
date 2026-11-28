import AtelierCore
import Observation
import os
import SwiftUI
import UIKit

/// The look the app wears now, read by every Aurora token: a view that reads one re-renders when the look changes,
/// with no theme passed around. Set on the main actor (the app follows the model; widgets set it from their
/// snapshot); read from anywhere, animators included, so it is held behind a lock rather than isolated.
final class LiveLook: Observable, @unchecked Sendable {
    static let shared = LiveLook()

    /// One look and its colors made once, so a token read is a field read.
    struct Worn: Sendable {
        let look: EffectiveLook
        let colors: Colors
    }

    /// The palette as SwiftUI colors.
    struct Colors: Sendable {
        let light: Bool
        let bg0, bg1, bg2, bg3, bgFloat, bgSel, line, lineSoft, lineStrong: Color
        let text, text2, text3, text4, textError, link: Color
        let violet, violetSoft, violetLight, pink, brand, onBrand: Color
        let waiting, working, done, error, workingSoft, doneSoft: Color
        let worktree, worktreeText, abyss: Color
        let workspace, person: [Color]
        /// A window's name on its band: 35 % of the way from the text to each project color.
        let windowName: [Color]
        /// A project's name off the list, with no band behind it: 60 % of the way from the text to each project color.
        let projectName: [Color]

        init(_ p: ThemePalette) {
            light = p.appearance == .light
            bg0 = Color(p.bg0); bg1 = Color(p.bg1); bg2 = Color(p.bg2); bg3 = Color(p.bg3); bgFloat = Color(p.bgFloat)
            bgSel = Color(p.bgSel)
            line = Color(p.line); lineSoft = Color(p.lineSoft); lineStrong = Color(p.lineStrong)
            text = Color(p.text); text2 = Color(p.text2); text3 = Color(p.text3); text4 = Color(p.text4)
            textError = Color(p.textError); link = Color(p.link)
            violet = Color(p.violet); violetSoft = Color(p.violetSoft); violetLight = Color(p.violetLight)
            pink = Color(p.pink); brand = Color(p.brand); onBrand = Color(p.onBrand)
            waiting = Color(p.waiting); working = Color(p.working); done = Color(p.done); error = Color(p.error)
            workingSoft = Color(p.workingSoft); doneSoft = Color(p.doneSoft)
            worktree = Color(p.worktree); worktreeText = Color(p.worktreeText); abyss = Color(p.abyss)
            workspace = p.workspace.map(Color.init)
            person = p.person.map(Color.init)
            windowName = p.workspace.map { Color($0.mixed(with: p.text, 0.35)) }
            projectName = p.workspace.map { Color($0.mixed(with: p.text, 0.6)) }
        }
    }

    private let registrar = ObservationRegistrar()
    private let state = OSAllocatedUnfairLock(initialState: Worn(look: .aurora, colors: Colors(EffectiveLook.aurora.palette)))

    private init() {}

    var look: EffectiveLook {
        registrar.access(self, keyPath: \.look)
        return state.withLock { $0.look }
    }

    var colors: Colors {
        registrar.access(self, keyPath: \.look)
        return state.withLock { $0.colors }
    }

    /// Whether the interface is light: the system's own parts (status bar, keyboards, alerts) follow it.
    var colorScheme: ColorScheme { colors.light ? .light : .dark }

    /// Wears `look`; nothing happens when it is the one worn.
    func wear(_ look: EffectiveLook) {
        guard state.withLock({ $0.look }) != look else { return }
        let worn = Worn(look: look, colors: Colors(look.palette))
        registrar.withMutation(of: self, keyPath: \.look) {
            state.withLock { $0 = worn }
        }
    }

    /// Wears a palette alone (widgets: their terminals don't exist).
    func wear(palette: ThemePalette?) {
        var look = EffectiveLook.aurora
        if let palette { look.palette = palette }
        wear(look)
    }
}

extension Color {
    init(_ rgba: RGBA) {
        self.init(.sRGB, red: Double(rgba.red) / 255, green: Double(rgba.green) / 255, blue: Double(rgba.blue) / 255,
                  opacity: Double(rgba.alpha) / 255)
    }
}

extension UIColor {
    convenience init(_ rgba: RGBA) {
        self.init(red: CGFloat(rgba.red) / 255, green: CGFloat(rgba.green) / 255, blue: CGFloat(rgba.blue) / 255,
                  alpha: CGFloat(rgba.alpha) / 255)
    }
}
