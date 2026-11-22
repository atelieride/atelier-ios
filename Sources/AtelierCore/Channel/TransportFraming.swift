import Foundation

public enum FramingError: Error, Equatable, Sendable {
    case malformedFragment
    case messageTooLarge
}

/// Protocol §5 transport framing: each transport plaintext is one flag byte (`0x00` last fragment, `0x01` more
/// follow) and a fragment of the message's UTF-8 JSON.
public enum TransportFraming {
    /// 65535 − 16 (tag) − 1 (flag): one fragment fills one Noise message.
    public static let maxFragmentPayload = noiseMaxMessageLength - noiseTagLength - 1
    /// A reassembled message is at most 8 MiB.
    public static let maxMessageSize = 8 * 1024 * 1024

    static let lastFragment: UInt8 = 0x00
    static let moreFragments: UInt8 = 0x01

    public static func fragments(of message: Data) throws(FramingError) -> [Data] {
        guard message.count <= maxMessageSize else { throw .messageTooLarge }
        var fragments: [Data] = []
        var offset = message.startIndex
        repeat {
            let end = message.index(offset, offsetBy: maxFragmentPayload, limitedBy: message.endIndex) ?? message.endIndex
            let isLast = end == message.endIndex
            var fragment = Data(capacity: end - offset + 1)
            fragment.append(isLast ? lastFragment : moreFragments)
            fragment.append(message[offset..<end])
            fragments.append(fragment)
            offset = end
        } while offset < message.endIndex
        return fragments
    }
}

/// Puts fragments back together, refusing anything malformed or larger than 8 MiB.
public struct TransportReassembler: Sendable {
    private var buffer = Data()

    public init() {}

    /// One transport plaintext in; the whole message once its last fragment arrived.
    public mutating func append(_ plaintext: Data) throws(FramingError) -> Data? {
        guard let flag = plaintext.first,
              flag == TransportFraming.lastFragment || flag == TransportFraming.moreFragments
        else { throw .malformedFragment }
        let body = plaintext.dropFirst()
        guard buffer.count + body.count <= TransportFraming.maxMessageSize else {
            buffer = Data()
            throw .messageTooLarge
        }
        buffer.append(body)
        guard flag == TransportFraming.lastFragment else { return nil }
        defer { buffer = Data() }
        return buffer
    }
}
