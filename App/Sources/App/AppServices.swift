import AtelierCore
import Foundation
import UIKit

/// How this launch is set up. Debug builds read the fake-host switches from the launch arguments (they land in the
/// argument domain of UserDefaults):
///   -UseFakeHost YES      the in-app fake host, an in-memory vault, no app lock
///   -FakeHostPaired YES   start already paired with it
///   -FakeHostFast YES     shorter fake delays (UI tests)
///   -DisableAppLock YES   no app lock
/// Release builds ignore them: the fake host isn't compiled in.
struct LaunchOptions {
    var useFakeHost = false
    var fakeHostPaired = false
    var fakeHostFast = false
    var disableAppLock = false
    /// Hosting the unit tests: no UI, no connection.
    var isUnitTestHost = false

    static func current() -> LaunchOptions {
        var options = LaunchOptions()
        let defaults = UserDefaults.standard
        #if DEBUG
        options.useFakeHost = defaults.bool(forKey: "UseFakeHost")
        options.fakeHostPaired = defaults.bool(forKey: "FakeHostPaired")
        options.fakeHostFast = defaults.bool(forKey: "FakeHostFast")
        options.disableAppLock = defaults.bool(forKey: "DisableAppLock") || options.useFakeHost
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
    static func makeModel(_ options: LaunchOptions) -> AppModel {
        #if DEBUG
        if options.useFakeHost { return fakeModel(options) }
        #endif
        return AppModel(environment: AppEnvironment(
            vault: KeychainVault(), linkFactory: RelayLinkFactory(), deviceHello: DeviceInfo.hello,
            defaults: .standard))
    }

    #if DEBUG
    /// Everything in memory, so each UI test starts from scratch.
    private static func fakeModel(_ options: LaunchOptions) -> AppModel {
        var hostOptions = FakeHost.Options()
        if options.fakeHostFast {
            hostOptions.latency = .milliseconds(60)
            hostOptions.approvalDelay = .milliseconds(1500)
        }
        let host = FakeHost(options: hostOptions)
        let suite = "app.atelier.ios.fake-host"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        var records: [VaultRecord] = []
        if options.fakeHostPaired {
            let relay = try! RelayEndpoint(validating: RelayEndpoint.developmentDefault, policy: .debug)
            records.append(VaultRecord(
                computer: PairedComputer(id: UUID(), name: host.name, platform: "darwin", roomId: FakeHost.roomId,
                                         relay: relay, hostKey: host.hostKey, pairedAt: Date()),
                deviceKey: Data(repeating: 7, count: 32)))
        }
        return AppModel(environment: AppEnvironment(
            vault: InMemoryVault(records), linkFactory: FakeHostLinkFactory(host: host), deviceHello: DeviceInfo.hello,
            defaults: defaults, relayPolicy: .debug))
    }
    #endif
}
