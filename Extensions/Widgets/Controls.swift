import AppIntents
import AtelierCore
import SwiftUI
import WidgetKit

// Controls, for Control Center, the Lock Screen's two buttons and the Action button. Each opens the app, which acts as
// on a widget's tap: New session and New terminal start one in what they were set up with (without it, or once its
// project is gone, the app asks), Needs you shows the list and counts who waits.

enum ControlKind {
    static let newSession = "dev.useatelier.ios.control.new-session"
    static let newTerminal = "dev.useatelier.ios.control.new-terminal"
    static let needsYou = "dev.useatelier.ios.control.needs-you"
}

/// Starts the shortcut it was set up with: Claude or a terminal, in a project, on an account.
struct NewSessionControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: ControlKind.newSession, provider: Provider()) { value in
            ControlWidgetButton(action: value.intent) {
                Label {
                    Text("New session")
                    Text(value.subtitle)
                } icon: {
                    Image(systemName: "plus")
                }
            }
            .tint(Aurora.violet)
        }
        .displayName("New session")
        .description("Starts Claude or a terminal in a project on your Mac, then opens it.")
        .promptsForUserConfiguration()
    }

    struct Provider: AppIntentControlValueProvider {
        func previewValue(configuration: NewSessionControlConfig) -> LaunchControlValue {
            LaunchControlValue(shortcut: configuration.shortcut, in: WidgetStore.shared?.load())
        }

        func currentValue(configuration: NewSessionControlConfig) async throws -> LaunchControlValue {
            LaunchControlValue(shortcut: configuration.shortcut, in: WidgetStore.shared?.load())
        }
    }
}

/// Opens a terminal in the project it was set up with.
struct NewTerminalControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: ControlKind.newTerminal, provider: Provider()) { value in
            ControlWidgetButton(action: value.intent) {
                Label {
                    Text("New terminal")
                    Text(value.subtitle)
                } icon: {
                    Image(systemName: "apple.terminal")
                }
            }
            .tint(Aurora.violet)
        }
        .displayName("New terminal")
        .description("Opens a terminal in a project on your Mac.")
        .promptsForUserConfiguration()
    }

    struct Provider: AppIntentControlValueProvider {
        func previewValue(configuration: NewTerminalControlConfig) -> LaunchControlValue {
            LaunchControlValue(terminalIn: configuration.project, in: WidgetStore.shared?.load())
        }

        func currentValue(configuration: NewTerminalControlConfig) async throws -> LaunchControlValue {
            LaunchControlValue(terminalIn: configuration.project, in: WidgetStore.shared?.load())
        }
    }
}

/// How many sessions wait ("Needs you · 2", amber while any does); opens the list. The count stays while the phone
/// is locked: it says no title.
struct NeedsYouControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: ControlKind.needsYou, provider: Provider()) { value in
            ControlWidgetButton(action: OpenNeedsYouIntent()) {
                Label(value.label, systemImage: "hand.raised")
            }
            .tint((value.count ?? 0) > 0 ? Aurora.waiting : nil)
        }
        .displayName("Needs you")
        .description("How many sessions wait for you; opens them in Atelier.")
    }

    struct Provider: ControlValueProvider {
        var previewValue: NeedsYouControlValue { NeedsYouControlValue(count: 2) }

        func currentValue() async throws -> NeedsYouControlValue {
            NeedsYouControlValue(snapshot: WidgetStore.shared?.load())
        }
    }
}
