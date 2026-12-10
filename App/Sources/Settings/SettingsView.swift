import AtelierCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppLock.self) private var lock
    @Environment(Router.self) private var router
    @Environment(Notifications.self) private var notifications
    @Environment(VoiceController.self) private var voice
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.appIconFeed) private var iconFeed
    @State private var unpairing: PairedComputer?
    @State private var relay = ""

    var body: some View {
        @Bindable var lock = lock
        NavigationStack {
            List {
                Section {
                    ForEach(Array(model.computers.enumerated()), id: \.element.id) { index, computer in
                        ComputerRow(computer: computer, connection: model.connections[computer.id],
                                    selected: computer.id == model.selectedComputerID)
                            .contentShape(Rectangle())
                            .onTapGesture { model.select(computer.id) }
                            .swipeActions {
                                Button("Unpair", role: .destructive) { unpairing = computer }
                            }
                            .contextMenu {
                                Button("Unpair", systemImage: "link.badge.minus", role: .destructive) { unpairing = computer }
                            }
                            .sheetCascade(step: index)
                            .listRowBackground(Aurora.bg2)
                    }
                    Button {
                        dismiss()
                        Task {
                            try? await Task.sleep(for: .milliseconds(350))
                            router.pairingAnotherPath = []
                            router.pairingAnother = true
                        }
                    } label: {
                        Label("Pair another computer", systemImage: "plus.circle.fill")
                            .foregroundStyle(Aurora.violetLight)
                    }
                    .accessibilityIdentifier("pair-another")
                    .listRowBackground(Aurora.bg2)
                } header: {
                    Text("Computers").sectionLabelStyle()
                } footer: {
                    Text("Unpairing forgets the computer on this \(UIDevice.current.model). To remove this \(UIDevice.current.model) from the computer too, use Atelier › Settings › iPhone there.")
                }

                SessionStylePicker(defaults: model.environment.defaults)

                AppearanceSection()

                Section {
                    Toggle(isOn: $lock.isEnabled) {
                        Label("Require \(AppLock.methodName)", systemImage: AppLock.methodSymbol)
                    }
                    .tint(Aurora.violet)
                    .disabled(!lock.canAuthenticate)
                    .accessibilityIdentifier("app-lock-toggle")
                    .listRowBackground(Aurora.bg2)
                } header: {
                    Text("Privacy").sectionLabelStyle()
                } footer: {
                    Text(lock.canAuthenticate
                         ? "Asked when Atelier opens and after a minute in the background. The app switcher never shows your sessions."
                         : "Set a passcode in the Settings app to lock Atelier.")
                }

                Section {
                    LaunchAnimationToggle(defaults: model.environment.defaults)
                        .listRowBackground(Aurora.bg2)
                } header: {
                    Text("Motion").sectionLabelStyle()
                } footer: {
                    Text("Plays when Atelier opens. With Reduce Motion on, it fades instead.")
                }

                Section {
                    HStack {
                        Label("Notifications", systemImage: "bell.badge")
                        Spacer()
                        Text(notificationState)
                            .foregroundStyle(Aurora.text3)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("notifications-state")
                    .listRowBackground(Aurora.bg2)
                    if notifications.status == .notDetermined {
                        Button("Turn On Notifications") { Task { await notifications.request() } }
                            .foregroundStyle(Aurora.violetLight)
                            .listRowBackground(Aurora.bg2)
                    } else {
                        Button("Notification Settings") {
                            if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                        }
                        .foregroundStyle(Aurora.violetLight)
                        .listRowBackground(Aurora.bg2)
                    }
                } header: {
                    Text("Notifications").sectionLabelStyle()
                } footer: {
                    Text("Atelier on your computer chooses which events ring and rings only while you're away from it. What notifications say is encrypted for this \(UIDevice.current.model).")
                }

                if model.environment.relayPolicy.allowsLocalHTTP {
                    Section {
                        TextField(RelayEndpoint.developmentDefault, text: $relay)
                            .font(AuroraFont.mono(15, relativeTo: .body))
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onSubmit(saveRelay)
                            .accessibilityIdentifier("settings-relay")
                            .listRowBackground(Aurora.bg2)
                    } header: {
                        Text("Relay for typed codes · Debug").sectionLabelStyle()
                    } footer: {
                        Text(verbatim: "A development relay on your Mac: http://localhost:8787 in the Simulator, http://<Mac's address>:8787 from a phone on the same Wi-Fi. QR codes carry their own relay.")
                    }
                }

                #if DEBUG
                if voice.engines.available {
                    Section {
                        NavigationLink("Voice check") { VoiceCheckScreen(engines: voice.engines) }
                            .disabled(voice.busy)
                            .accessibilityIdentifier("settings-voice-check")
                            .listRowBackground(Aurora.bg2)
                    } header: {
                        Text("Voice · Debug").sectionLabelStyle()
                    } footer: {
                        Text(voice.busy
                            ? "End voice mode first: the check needs the microphone to itself."
                            : "The microphone, the recognizer and the voice on their own, with no computer: it says back what it heard, and times each turn.")
                    }
                }
                #endif

                Section {
                    LabeledContent("Version", value: "\(DeviceInfo.appVersion) (\(DeviceInfo.build))")
                        .listRowBackground(Aurora.bg2)
                    NavigationLink("What's New") { WhatsNewPage() }
                        .accessibilityIdentifier("settings-whats-new")
                        .listRowBackground(Aurora.bg2)
                    NavigationLink("Acknowledgements") { Acknowledgements() }
                        .listRowBackground(Aurora.bg2)
                } header: {
                    Text("About").sectionLabelStyle()
                }
            }
            .scrollContentBackground(.hidden)
            .background(Aurora.bg1.ignoresSafeArea())
            .font(AuroraFont.ui(16, relativeTo: .body))
            .listSectionSpacing(18)
            .accessibilityIdentifier("settings-list")
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        saveRelay()
                        dismiss()
                    }
                    .accessibilityIdentifier("settings-done")
                }
            }
            .toolbarBackground(Aurora.bg1, for: .navigationBar)
            .confirmationDialog(
                "Unpair \(unpairing?.name ?? "")?", isPresented: Binding(get: { unpairing != nil }, set: { if !$0 { unpairing = nil } }),
                titleVisibility: .visible, presenting: unpairing
            ) { computer in
                Button("Unpair", role: .destructive) {
                    let last = model.computers.count == 1
                    model.unpair(computer.id)
                    if last { dismiss() }
                }
            } message: { computer in
                Text("This \(UIDevice.current.model) forgets \(computer.name) and its key. You'll need a new code to pair again.")
            }
        }
        .sheetDepth(detents: [.large])
        .presentationBackground(Aurora.bg1)
        .onAppear {
            relay = model.relayForCodes
            // Themes tried here, or another computer picked, change the icon once, as Settings closes.
            iconFeed?.hold(true)
        }
        .onDisappear { iconFeed?.hold(false) }
    }

    private var notificationState: String {
        switch notifications.status {
        case .authorized, .provisional, .ephemeral: "On"
        case .denied: "Off"
        default: "Not asked"
        }
    }

    private func saveRelay() {
        guard model.environment.relayPolicy.allowsLocalHTTP else { return }
        if let endpoint = try? RelayEndpoint(validating: relay, policy: model.environment.relayPolicy) {
            model.relayForCodes = endpoint.string
        }
    }
}

/// The Launch animation switch: its own state, read from the stored setting before the first frame, and written
/// back on every change (defaults aren't observable, so the stored value alone wouldn't redraw it).
private struct LaunchAnimationToggle: View {
    let defaults: UserDefaults
    @State private var isOn: Bool

    init(defaults: UserDefaults) {
        self.defaults = defaults
        _isOn = State(initialValue: LaunchAnimationSetting.isOn(in: defaults))
    }

    var body: some View {
        Toggle("Launch animation", isOn: $isOn)
            .tint(Aurora.violet)
            .accessibilityIdentifier("launch-animation-toggle")
            .onChange(of: isOn) { _, on in LaunchAnimationSetting.set(on, in: defaults) }
    }
}

private struct ComputerRow: View {
    let computer: PairedComputer
    let connection: ComputerConnection?
    let selected: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: computer.platform == "win32" ? "pc" : "laptopcomputer")
                .font(.system(size: 20))
                .foregroundStyle(selected ? Aurora.violetLight : Aurora.text3)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 3) {
                Text(computer.name)
                    .font(AuroraFont.ui(16, .semibold, relativeTo: .body))
                    .foregroundStyle(Aurora.text)
                Text(detail)
                    .font(AuroraFont.ui(13, relativeTo: .footnote))
                    .foregroundStyle(Aurora.text4)
            }
            Spacer()
            if selected {
                Image(systemName: "checkmark").foregroundStyle(Aurora.violetLight)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("computer-\(computer.name)")
    }

    private var detail: String {
        if connection?.status == .online { return "Connected" }
        if let last = computer.lastConnectedAt {
            return "Last connected \(last.formatted(.relative(presentation: .named)))"
        }
        return "Paired \(computer.pairedAt.formatted(date: .abbreviated, time: .omitted))"
    }
}

private struct Acknowledgements: View {
    var body: some View {
        List {
            Section {
                Group {
                    Text("Terminal emulation by SwiftTerm, © Miguel de Icaza, MIT License.")
                    Text("Instrument Sans, © The Instrument Sans Project Authors, SIL Open Font License 1.1.")
                    Text("JetBrains Mono, © The JetBrains Mono Project Authors, SIL Open Font License 1.1.")
                }
                .listRowBackground(Aurora.bg2)
            } footer: {
                Text("The font licenses ship with the app.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Aurora.bg1.ignoresSafeArea())
        .font(AuroraFont.ui(15, relativeTo: .body))
        .navigationTitle("Acknowledgements")
    }
}
