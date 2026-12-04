import AtelierCore
import Foundation
import UIKit

/// How this launch is set up. Debug builds read the fake-host switches from the launch arguments (they land in the
/// argument domain of UserDefaults):
///   -UseFakeHost YES      the in-app fake host, an in-memory vault, no app lock
///   -FakeHostPaired YES   start already paired with it
///   -FakeHostFast YES     shorter fake delays (UI tests)
///   -DisableAppLock YES   no app lock
///   -DisableNotifications YES   never ask for notification permission
///   -FakeHostAppLock YES  keep the app lock with the fake host (to see it ask for Face ID or Touch ID)
///   -FakeAuthentication YES     the lock asks a stand-in instead of Face ID (UI tests): it cancels the lock
///                               screen's and the answer sheet's own asks and approves a tap on Unlock, Allow or Deny
///   -FakeAuthenticationFails YES   the same stand-in, but a tap fails as a face that isn't recognised does
///   -AppLockRelockAfter <s>     lock again after that many seconds in the background instead of a minute
///   -FakeHostPushKey <b64url>   with -FakeHostPaired: the paired computer's push key, in the shared keychain, so a
///                               simulated push sealed with it opens (scripts/push-check.sh)
///   -FakeHostComputerID <uuid>  with -FakeHostPaired: that computer's id (a tapped push or a link names it)
///   -FakeHostUnreachable YES    the paired fake computer never comes online (asleep): links wait for it, then say so
///   -FakeHostFullScreenClaude YES   the fake Claude sessions draw as Claude Code's full-screen renderer, which tracks
///                               the mouse (scrolling it by the wheel)
///   -FakeHostDueSoon YES        a session's wake-up and the Personal account's limits fall due 12 s after launch
///   -FakeHostManyAccounts YES   six Claude accounts, one at its 5-hour limit
///   -FakeHostNoWindows YES      every window of the fake computer closed
///   -AccountsUnfolded YES|NO    the control center's accounts row starts unfolded or folded, whatever the phone
///                               remembered (spelled apart from the setting's key: an argument under that name would
///                               shadow every write the row makes)
///   -FakeHostWorkspacesEverywhere YES   the fake computer has Workspaces in every project on
///   -FakeHostActivitiesOff YES  the fake computer has Activities inside workspaces off
///   -FakeHostProjectColorsOff YES   the fake computer has project colors off: every project comes without one
///   -FakeHostOldAtelier YES     the fake computer's Atelier predates conversations: Claude sessions open as their
///                               terminal, with a line saying so
///   -FakeHostPredatesImages YES   the fake computer's Atelier predates images from the phone: it refuses `image` and
///                               `paste` as messages it doesn't understand
///   -FakeHostPredatesContext YES   the fake computer's Atelier predates analysing a session's context: it refuses
///                               `context` as a message it doesn't understand
///   -FakeHostContextLag <ms>    how long the fake computer's analysis of a session's context takes (1200 by default)
///   -FakeClipboardImages <n>    a paste finds that many fixture images and no text, in place of the system
///                               pasteboard (UI tests never touch the real one, which a simulator can share with the Mac)
///   -FakePhotoPicks <n>         the composer's "+" adds that many fixture images instead of opening the Photos picker
///                               (it runs out of the app's process)
///   -FakeHostProbe YES          what the fake host received, by message type, as the label of `fake-host-probe`
///                               (a nearly transparent point over the app)
///   -FakeHostClaudeLag <ms>     how long the fake Claude works on a prompt, in milliseconds, instead of 900
///   -FakeHostPromptSignal <name>   with the fake host: a prompt's steps wait for the Darwin notification <name>
///                               instead of their lags; each post lets the next go (the prompt's entry, then the
///                               reply), so a UI test holds each phase while it looks at it
///   -FakeHostDropOnOlderPage YES   the network drops while the first older page of a conversation is on its way;
///                               the app connects again by itself
///   -FakeHostStartOverSignal <name>   once s-refactor's conversation is followed, posting the Darwin notification
///                               <name> replaces it with another, as `/clear` on the computer does
///   -FakeHostOlderPageSignal <name>   an older page of a conversation comes once the Darwin notification <name> is
///                               posted, rather than 600 ms after it is asked for
///   -FakeHostQuestionGap <ms>   a question's next page shows that long after a page is answered, no dialog to read
///                               meanwhile
///   -ClaudeSessionStyle terminal   with the fake host: Claude sessions open in Terminal style, as Settings › Claude
///                               sessions sets it (spelled apart from the setting's key, `claudeSessionStyle`: an
///                               argument under that name would shadow every write Settings makes)
///   -LinkWaitSeconds <s>        how long a link from outside waits for its computer, instead of 15 seconds
///   -OpenLinkAtLaunch <url>     a link handed over as the app starts, as when a widget's tap launches it
///   -RunStartSessionIntent <project>   runs Start a session (Claude) in that project id as the app starts, as when
///                               Shortcuts, a control or the Action button launches it
///   -WidgetGallery YES          every widget at its real size for each fixture, instead of the app (no model, no
///                               connection)
///   -WidgetGallerySection <widget>   with -WidgetGallery: that widget alone (needs-you, overview…), or lock-screen
///                               for the Lock Screen's widgets
///   -LaunchAnimation YES|NO     play (or skip) the opening animation for this launch only; the Settings toggle is
///                               left as it is
///   -MotionScale <x>            multiplies every animation duration (default 1)
///   -ReduceMotion YES           animate as Reduce Motion asks, whatever the system says
///   -ExposeMotion YES           motion probes show up to accessibility (UI tests read an animation's state)
///   -ForceSplit YES             lay out as on a wide screen, whatever the window is
///   -FakeHostConnectDelay <ms>  with the fake host: its first answer comes that much later, so the app stays on
///                               "Connecting…" that long
///   -FakeHostUsageLag <ms>      with the fake host: the accounts' usage comes that long after the first state, as a
///                               computer that reads the limits later sends it
///   -FakeHostCreateSignal <name>   with the fake host: it answers each new session's `created` only once the Darwin
///                               notification <name> is posted, as a computer slow to start it does (a UI test posts
///                               it once it has gone where it wanted); it posts <name>.held as it holds one
///   -FakeHostCreatedStateLag <ms>   with the fake host: a new session shows in the state that long after `created`
///   -FakeHostRefusesCreate YES  with the fake host: it refuses every new session, saying the project's folder is
///                               missing
///   -FakeHostWorkFiveHour <pct>   with the fake host: the Work account has used that much of its 5-hour limit
///                               (82 by default; 90 or more is near it)
///   -FakeHostOneAccount YES     with the fake host: one Claude account only, the default one
///   -FakeHostScript states      with the fake host: a working session finishes 2 s after the first state, another
///                               starts waiting 2 s later (the state cues)
///   -FakeHostScript daylight    with the fake host: the computer turns to the Daylight theme 2 s after the first
///                               state, while the phone shows it
///   -FakeHostScriptDelay <ms>   with -FakeHostScript: its first change comes that long after the first state
///   -FakeHostScriptSignal <name>   with -FakeHostScript: the delay counts from when the Darwin notification <name>
///                               is posted instead (a UI test starts the script once it has the screen it watches)
///   -LaunchPlacementLag <ms>    every part of the screen hears of the launch's landing that much later (UI tests:
///                               a part told after its turn still comes into place)
///   -WhatsNewBuild <n>          the build this launch counts as for "What's new" (Debug builds are build 1)
///   -WhatsNewLastSeen <n>       with the fake host: the build whose notes were last shown, as an update from it
///   -FakeHostAtelierVersion <v>   with the fake host: the Atelier version the fake computer says it runs (2.4.0)
///   -AppIconFollows YES         with the fake host: the Home Screen icon follows the theme, as it always does without
///                               it (off by default there: iOS's notice for each change would cover other tests), and
///                               the probe `app-icon` reads the alternate icon shown ("primary" for Aurora's)
///   -FakeHostVoice YES          with the fake host: the fake computer offers voice mode
///   -FakeHostVoiceAsks YES      with -FakeHostVoice: the first reply asks a permission
///   -FakeHostVoicePlays YES     with -FakeHostVoice: replies come as audio the computer made, not in the phone's voice
///   -FakeHostVoiceTakeover <ms>   with -FakeHostVoice: the person at the computer takes the voice that long after
///                               the phone took it
///   -FakeHostVoiceAway <ms>     with -FakeHostVoice: how long a voice waits for the phone's dropped channel (30000)
///   -FakeHostDropSignal <name>  with the fake host: each post of the Darwin notification <name> drops every channel,
///                               as a lost network does; the app connects again by itself
///   -FakeSpeech <lines>         voice mode hears and speaks through a silent stand-in, never the microphone: the
///                               person says each of <lines> (separated by |) in turn, one after each reply
///   -FakeMicrophoneDenied YES   with -FakeSpeech: the microphone counts as refused in Settings
///   -VoiceLiveActivity YES      with the fake host: voice mode shows its Live Activity, as it always does without it
///                               (off by default there, so UI tests leave nothing on the Lock Screen)
/// Release builds ignore them: the fake host isn't compiled in.
struct LaunchOptions {
    var useFakeHost = false
    var fakeHostPaired = false
    var fakeHostFast = false
    var disableAppLock = false
    var disableNotifications = false
    var authenticator = AppLock.Authenticator.system
    var relockAfter = AppLock.relockAfter
    var fakePushKey: String?
    var fakeComputerID: UUID?
    var fakeHostUnreachable = false
    var fakeHostFullScreenClaude = false
    var fakeHostDueSoon = false
    var fakeHostManyAccounts = false
    var fakeHostNoWindows = false
    var accountsUnfolded: Bool?
    var fakeHostWorkspacesEverywhere = false
    var fakeHostActivitiesOff = false
    var fakeHostProjectColorsOff = false
    /// The fake "Mac"'s theme (`-FakeHostTheme <id>`, `none`: it sends no look), and its terminals always dark
    /// (`-FakeHostTerminalsDark YES`).
    var fakeHostTheme: String?
    var fakeHostTerminalsDark = false
    /// The terminal's caret never blinks (`-SteadyCaret YES`): XCTest waits for an idle app, which a blinking caret
    /// never is. The UI tests pass it whenever a computer's look may ask for blinking.
    var steadyCaret = false
    var fakeHostOldAtelier = false
    var fakeHostPredatesImages = false
    var fakeHostPredatesContext = false
    var fakeHostContextLag: Duration?
    /// The fixture images a paste finds instead of the system pasteboard's; nil reads the pasteboard.
    var fakeClipboardImages: Int?
    /// The fixture images "+" adds instead of opening the Photos picker; nil opens it.
    var fakePhotoPicks: Int?
    var fakeHostProbe = false
    var fakeHostClaudeLag: Duration?
    var fakeHostPromptSignal: String?
    var fakeHostDropOnOlderPage = false
    var fakeHostStartOverSignal: String?
    var fakeHostOlderPageSignal: String?
    var fakeHostQuestionGap: Duration?
    /// The Claude sessions' style the fake host's settings start with.
    var claudeSessionStyle: String?
    var linkWait = Router.linkWait
    var openLinkAtLaunch: URL?
    var runStartSessionIntent: String?
    var widgetGallery = false
    var widgetGallerySection: String?
    /// Plays the opening animation, for this launch; nil follows the setting.
    var launchAnimation: Bool?
    var motionScale = 1.0
    var reduceMotion = false
    var exposeMotion = false
    var forceSplit = false
    /// Extra milliseconds before the fake host's first answer.
    var connectDelay: Int?
    /// Milliseconds between the fake host's first state and its usage.
    var usageLag: Int?
    /// The Darwin notification the fake host's `created` waits for; nil answers at once.
    var createSignal: String?
    /// Milliseconds between the fake host's `created` and the state with the new session.
    var createdStateLag: Int?
    /// The fake host refuses every new session.
    var fakeHostRefusesCreate = false
    /// The fake host's Work account's 5-hour use, in percent; nil keeps the world's.
    var fakeHostWorkFiveHour: Double?
    /// The fake host has one Claude account only.
    var fakeHostOneAccount = false
    /// The fake host's script, by name; nil plays none.
    var fakeHostScript: String?
    /// Milliseconds between the fake host's first state and its script's first change.
    var fakeHostScriptDelay: Int?
    /// The Darwin notification the fake host's script waits for before counting its delay; nil counts from the first
    /// state.
    var fakeHostScriptSignal: String?
    /// Milliseconds by which every part hears of the launch's landing late.
    var launchPlacementLag = 0
    /// Hosting the unit tests: no UI, no connection.
    var isUnitTestHost = false
    /// The Home Screen icon follows the theme (`AppIconFeed`): always, except with the fake host unless asked.
    var appIconFollows = true
    var whatsNewBuild: Int?
    var whatsNewLastSeen: Int?
    var fakeHostAtelierVersion: String?
    var fakeHostVoice = false
    var fakeHostVoiceAsks = false
    var fakeHostVoicePlays = false
    var fakeHostVoiceTakeover: Int?
    var fakeHostVoiceAway: Int?
    var fakeHostDropSignal: String?
    /// What the silent stand-in for the microphone hears, in turn; nil uses the phone's own ears and mouth.
    var fakeSpeech: [String]?
    var fakeMicrophoneDenied = false
    /// Voice mode shows its Live Activity: always, except with the fake host unless asked.
    var voiceLiveActivity = true

    static func current() -> LaunchOptions {
        var options = LaunchOptions()
        let defaults = UserDefaults.standard
        #if DEBUG
        options.useFakeHost = defaults.bool(forKey: "UseFakeHost")
        options.fakeHostPaired = defaults.bool(forKey: "FakeHostPaired")
        options.fakeHostFast = defaults.bool(forKey: "FakeHostFast")
        options.disableAppLock = defaults.bool(forKey: "DisableAppLock")
            || (options.useFakeHost && !defaults.bool(forKey: "FakeHostAppLock"))
        options.disableNotifications = defaults.bool(forKey: "DisableNotifications")
        if defaults.bool(forKey: "FakeAuthentication") { options.authenticator = .standIn }
        if defaults.bool(forKey: "FakeAuthenticationFails") { options.authenticator = .failingStandIn }
        if let seconds = defaults.string(forKey: "AppLockRelockAfter").flatMap(TimeInterval.init) {
            options.relockAfter = seconds
        }
        options.fakePushKey = defaults.string(forKey: "FakeHostPushKey")
        options.fakeComputerID = defaults.string(forKey: "FakeHostComputerID").flatMap(UUID.init(uuidString:))
        options.fakeHostUnreachable = defaults.bool(forKey: "FakeHostUnreachable")
        options.fakeHostFullScreenClaude = defaults.bool(forKey: "FakeHostFullScreenClaude")
        options.fakeHostDueSoon = defaults.bool(forKey: "FakeHostDueSoon")
        options.fakeHostManyAccounts = defaults.bool(forKey: "FakeHostManyAccounts")
        options.fakeHostNoWindows = defaults.bool(forKey: "FakeHostNoWindows")
        if defaults.object(forKey: "AccountsUnfolded") != nil {
            options.accountsUnfolded = defaults.bool(forKey: "AccountsUnfolded")
        }
        options.fakeHostWorkspacesEverywhere = defaults.bool(forKey: "FakeHostWorkspacesEverywhere")
        options.fakeHostActivitiesOff = defaults.bool(forKey: "FakeHostActivitiesOff")
        options.fakeHostProjectColorsOff = defaults.bool(forKey: "FakeHostProjectColorsOff")
        options.fakeHostTheme = defaults.string(forKey: "FakeHostTheme")
        options.fakeHostTerminalsDark = defaults.bool(forKey: "FakeHostTerminalsDark")
        options.steadyCaret = defaults.bool(forKey: "SteadyCaret")
        options.fakeHostOldAtelier = defaults.bool(forKey: "FakeHostOldAtelier")
        options.fakeHostPredatesImages = defaults.bool(forKey: "FakeHostPredatesImages")
        options.fakeHostPredatesContext = defaults.bool(forKey: "FakeHostPredatesContext")
        if let milliseconds = defaults.string(forKey: "FakeHostContextLag").flatMap(Double.init) {
            options.fakeHostContextLag = .milliseconds(milliseconds)
        }
        options.fakeClipboardImages = defaults.string(forKey: "FakeClipboardImages").flatMap(Int.init)
        options.fakePhotoPicks = defaults.string(forKey: "FakePhotoPicks").flatMap(Int.init)
        options.fakeHostProbe = defaults.bool(forKey: "FakeHostProbe")
        if let milliseconds = defaults.string(forKey: "FakeHostClaudeLag").flatMap(Double.init) {
            options.fakeHostClaudeLag = .milliseconds(milliseconds)
        }
        if let milliseconds = defaults.string(forKey: "FakeHostQuestionGap").flatMap(Double.init) {
            options.fakeHostQuestionGap = .milliseconds(milliseconds)
        }
        options.fakeHostPromptSignal = defaults.string(forKey: "FakeHostPromptSignal")
        options.fakeHostDropOnOlderPage = defaults.bool(forKey: "FakeHostDropOnOlderPage")
        options.fakeHostStartOverSignal = defaults.string(forKey: "FakeHostStartOverSignal")
        options.fakeHostOlderPageSignal = defaults.string(forKey: "FakeHostOlderPageSignal")
        options.claudeSessionStyle = defaults.string(forKey: "ClaudeSessionStyle")
        if let seconds = defaults.string(forKey: "LinkWaitSeconds").flatMap(Double.init) {
            options.linkWait = .seconds(seconds)
        }
        options.openLinkAtLaunch = defaults.string(forKey: "OpenLinkAtLaunch").flatMap(URL.init(string:))
        options.runStartSessionIntent = defaults.string(forKey: "RunStartSessionIntent")
        options.widgetGallery = defaults.bool(forKey: "WidgetGallery")
        options.widgetGallerySection = defaults.string(forKey: "WidgetGallerySection")
        if defaults.object(forKey: "LaunchAnimation") != nil {
            options.launchAnimation = defaults.bool(forKey: "LaunchAnimation")
        }
        if let scale = defaults.string(forKey: "MotionScale").flatMap(Double.init), scale > 0 {
            options.motionScale = scale
        }
        options.reduceMotion = defaults.bool(forKey: "ReduceMotion")
        options.exposeMotion = defaults.bool(forKey: "ExposeMotion")
        options.forceSplit = defaults.bool(forKey: "ForceSplit")
        options.connectDelay = defaults.string(forKey: "FakeHostConnectDelay").flatMap(Int.init)
        options.usageLag = defaults.string(forKey: "FakeHostUsageLag").flatMap(Int.init)
        options.createSignal = defaults.string(forKey: "FakeHostCreateSignal")
        options.createdStateLag = defaults.string(forKey: "FakeHostCreatedStateLag").flatMap(Int.init)
        options.fakeHostRefusesCreate = defaults.bool(forKey: "FakeHostRefusesCreate")
        options.fakeHostWorkFiveHour = defaults.string(forKey: "FakeHostWorkFiveHour").flatMap(Double.init)
        options.fakeHostOneAccount = defaults.bool(forKey: "FakeHostOneAccount")
        options.fakeHostScript = defaults.string(forKey: "FakeHostScript")
        options.fakeHostScriptDelay = defaults.string(forKey: "FakeHostScriptDelay").flatMap(Int.init)
        options.fakeHostScriptSignal = defaults.string(forKey: "FakeHostScriptSignal")
        options.launchPlacementLag = defaults.string(forKey: "LaunchPlacementLag").flatMap(Int.init) ?? 0
        options.appIconFollows = !options.useFakeHost || defaults.bool(forKey: "AppIconFollows")
        options.whatsNewBuild = defaults.string(forKey: "WhatsNewBuild").flatMap(Int.init)
        options.whatsNewLastSeen = defaults.string(forKey: "WhatsNewLastSeen").flatMap(Int.init)
        options.fakeHostAtelierVersion = defaults.string(forKey: "FakeHostAtelierVersion")
        options.fakeHostVoice = defaults.bool(forKey: "FakeHostVoice")
        options.fakeHostVoiceAsks = defaults.bool(forKey: "FakeHostVoiceAsks")
        options.fakeHostVoicePlays = defaults.bool(forKey: "FakeHostVoicePlays")
        options.fakeHostVoiceTakeover = defaults.string(forKey: "FakeHostVoiceTakeover").flatMap(Int.init)
        options.fakeHostVoiceAway = defaults.string(forKey: "FakeHostVoiceAway").flatMap(Int.init)
        options.fakeHostDropSignal = defaults.string(forKey: "FakeHostDropSignal")
        options.fakeMicrophoneDenied = defaults.bool(forKey: "FakeMicrophoneDenied")
        options.voiceLiveActivity = !options.useFakeHost || defaults.bool(forKey: "VoiceLiveActivity")
        options.fakeSpeech = defaults.string(forKey: "FakeSpeech").map { lines in
            lines.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        #endif
        options.isUnitTestHost = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            && !options.useFakeHost
        return options
    }
}

enum DeviceInfo {
    /// What the host's confirmation shows: "Allow iPhone to use Atelier?" with the model.
    @MainActor static var hello: DeviceHello {
        DeviceHello(name: UIDevice.current.name, model: modelIdentifier, app: appVersion)
    }

    /// The hardware model, e.g. `iPhone17,1` (the simulated one in the Simulator).
    static var modelIdentifier: String {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return simulated }
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: info.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    }
}

/// Builds the app model for this launch.
@MainActor
enum AppServices {
    /// Whether the opening animation plays in this process: the setting (or this launch's switch) allows it, and never
    /// while hosting the unit tests or showing the widget gallery (no app beneath to land on).
    static func playsLaunch(_ options: LaunchOptions) -> Bool {
        !options.isUnitTestHost && !options.widgetGallery
            && (options.launchAnimation ?? LaunchAnimationSetting.isOn(in: defaults(options)))
    }

    /// Where this launch keeps its settings: the standard defaults, or with the fake host a suite of its own, emptied
    /// once per process before anything reads it, so a UI test's toggle never outlives its launch. The launch reads
    /// its setting here, and the model hands these same defaults to Settings, which writes it.
    static func defaults(_ options: LaunchOptions) -> UserDefaults {
        #if DEBUG
        if options.useFakeHost { return fakeDefaults }
        #endif
        return .standard
    }

    #if DEBUG
    private static let fakeDefaults: UserDefaults = {
        let suite = "dev.useatelier.ios.fake-host"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }()
    #endif

    static func makeModel(_ options: LaunchOptions) -> AppModel {
        #if DEBUG
        if options.useFakeHost { return fakeModel(options) }
        #endif
        return AppModel(environment: AppEnvironment(
            vault: KeychainVault(), linkFactory: RelayLinkFactory(), deviceHello: DeviceInfo.hello,
            defaults: defaults(options), pushKeys: KeychainPushKeyStore(accessGroup: SharedGroup.identifier)))
    }

    /// Where the widget snapshot goes: the App Group container, read by the widgets; nil without one. With the fake
    /// host, a folder in the app's own caches emptied at each launch, so a UI test never sees an earlier one's
    /// snapshot and the real one is never overwritten.
    static func widgetStore(_ options: LaunchOptions) -> WidgetStore? {
        #if DEBUG
        if options.useFakeHost {
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            let store = WidgetStore(directory: caches.appending(path: "WidgetsFake", directoryHint: .isDirectory))
            try? store.clear()
            return store
        }
        #endif
        return WidgetStore.shared
    }

    #if DEBUG
    /// The in-app fake host of this launch, kept for the probe (`-FakeHostProbe YES`).
    private(set) static var fakeHost: FakeHost?

    /// Everything in memory, so each UI test starts from scratch.
    private static func fakeModel(_ options: LaunchOptions) -> AppModel {
        var hostOptions = FakeHost.Options()
        if options.fakeHostFast {
            hostOptions.latency = .milliseconds(60)
            hostOptions.approvalDelay = .milliseconds(1500)
        }
        hostOptions.unreachable = options.fakeHostUnreachable
        hostOptions.fullScreenClaude = options.fakeHostFullScreenClaude
        hostOptions.dueSoon = options.fakeHostDueSoon
        hostOptions.manyAccounts = options.fakeHostManyAccounts
        hostOptions.noWindows = options.fakeHostNoWindows
        hostOptions.workspacesEverywhere = options.fakeHostWorkspacesEverywhere
        hostOptions.activities = !options.fakeHostActivitiesOff
        hostOptions.projectColors = !options.fakeHostProjectColorsOff
        if let theme = options.fakeHostTheme { hostOptions.theme = theme == "none" ? nil : theme }
        if options.fakeHostTerminalsDark { hostOptions.terminalColors = .dark }
        if let delay = options.connectDelay { hostOptions.connectDelay = .milliseconds(delay) }
        if let lag = options.usageLag { hostOptions.usageLag = .milliseconds(lag) }
        hostOptions.createSignal = options.createSignal
        if let lag = options.createdStateLag { hostOptions.createdStateLag = .milliseconds(lag) }
        hostOptions.refusesCreates = options.fakeHostRefusesCreate
        hostOptions.workFiveHour = options.fakeHostWorkFiveHour
        hostOptions.oneAccount = options.fakeHostOneAccount
        hostOptions.script = options.fakeHostScript.flatMap(FakeHost.Options.Script.init(rawValue:))
        if let delay = options.fakeHostScriptDelay { hostOptions.scriptDelay = .milliseconds(delay) }
        hostOptions.scriptSignal = options.fakeHostScriptSignal
        hostOptions.conversations = !options.fakeHostOldAtelier
        hostOptions.images = !options.fakeHostPredatesImages
        hostOptions.contextUsage = !options.fakeHostPredatesContext
        if let lag = options.fakeHostContextLag { hostOptions.contextLag = lag }
        if let lag = options.fakeHostClaudeLag { hostOptions.claudeLag = lag }
        hostOptions.promptSignal = options.fakeHostPromptSignal
        hostOptions.dropOnOlderPage = options.fakeHostDropOnOlderPage
        hostOptions.startOverSignal = options.fakeHostStartOverSignal
        hostOptions.olderPageSignal = options.fakeHostOlderPageSignal
        if let gap = options.fakeHostQuestionGap { hostOptions.questionGap = gap }
        if let version = options.fakeHostAtelierVersion { hostOptions.atelierVersion = version }
        hostOptions.voice = options.fakeHostVoice
        hostOptions.voiceAsks = options.fakeHostVoiceAsks
        hostOptions.voicePlays = options.fakeHostVoicePlays
        hostOptions.voiceTakeover = options.fakeHostVoiceTakeover.map { .milliseconds($0) }
        if let away = options.fakeHostVoiceAway { hostOptions.voiceAway = .milliseconds(away) }
        hostOptions.dropSignal = options.fakeHostDropSignal
        let host = FakeHost(options: hostOptions)
        fakeHost = host
        let defaults = Self.defaults(options)
        // Into the suite just emptied: Settings and the screens read and write it there.
        if let style = options.claudeSessionStyle { defaults.set(style, forKey: ConversationStyle.key) }
        if let build = options.whatsNewLastSeen { defaults.set(build, forKey: WhatsNewSeen.key) }
        var records: [VaultRecord] = []
        let computerID = options.fakeComputerID ?? UUID()
        if options.fakeHostPaired {
            let relay = try! RelayEndpoint(validating: RelayEndpoint.developmentDefault, policy: .debug)
            records.append(VaultRecord(
                computer: PairedComputer(id: computerID, name: host.name, platform: "darwin", roomId: FakeHost.roomId,
                                         relay: relay, hostKey: host.hostKey, pairedAt: Date()),
                deviceKey: Data(repeating: 7, count: 32)))
        }
        // Push keys stay in memory, unless a push check gives one: then it goes where the extension reads it.
        var pushKeys: any PushKeyStore = InMemoryPushKeyStore()
        if let encoded = options.fakePushKey, let key = PushKey(encoded: encoded) {
            let shared = KeychainPushKeyStore(accessGroup: SharedGroup.identifier)
            try? shared.adopt(key, for: computerID)
            pushKeys = shared
        }
        return AppModel(environment: AppEnvironment(
            vault: InMemoryVault(records), linkFactory: FakeHostLinkFactory(host: host), deviceHello: DeviceInfo.hello,
            defaults: defaults, relayPolicy: .debug, pushKeys: pushKeys))
    }
    #endif
}
