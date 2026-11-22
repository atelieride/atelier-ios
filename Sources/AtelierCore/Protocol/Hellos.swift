import Foundation

/// The payload of handshake message 2 (protocol §5): who the host is.
public struct HostHello: Codable, Sendable, Equatable {
    public var v: Int?
    public var name: String
    public var app: String?
    /// `darwin` or `win32` today; kept as a string so a new platform doesn't break the channel.
    public var platform: String?

    public init(v: Int? = 1, name: String, app: String?, platform: String?) {
        self.v = v
        self.name = name
        self.app = app
        self.platform = platform
    }
}

/// The payload of handshake message 3 (protocol §5): who this device is.
public struct DeviceHello: Codable, Sendable, Equatable {
    public var v: Int = 1
    public var name: String
    /// The hardware model identifier, e.g. `iPhone17,1`.
    public var model: String
    public var app: String

    public init(name: String, model: String, app: String) {
        self.name = name
        self.model = model
        self.app = app
    }
}
