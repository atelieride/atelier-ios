// Seals a notice as a computer does (protocol §7) and prints the APNs payload the relay would send, without a sound,
// for `xcrun simctl push`. Usage: swift scripts/seal-push.swift <pushKey, base64url> '<notice JSON>'
import CryptoKit
import Foundation

func base64url(_ data: Data) -> String {
    data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
}

func decode(_ text: String) -> Data? {
    var standard = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    standard += String(repeating: "=", count: (4 - standard.count % 4) % 4)
    return Data(base64Encoded: standard)
}

let arguments = CommandLine.arguments
guard arguments.count == 3, let key = decode(arguments[1]), key.count == 32 else {
    FileHandle.standardError.write(Data("usage: seal-push.swift <pushKey> '<notice JSON>'\n".utf8))
    exit(64)
}
let label = "atelier-push-v1"
let keyId = base64url(Data(SHA256.hash(data: Data(label.utf8) + key).prefix(8)))
let nonce = AES.GCM.Nonce()
let box = try AES.GCM.seal(Data(arguments[2].utf8), using: SymmetricKey(data: key), nonce: nonce,
                           authenticating: Data((label + keyId).utf8))
let p = base64url(Data(nonce) + box.ciphertext + box.tag)
let payload: [String: Any] = [
    // The relay's payload, but silent: a simulator plays notification sounds through the Mac's speakers, and a test
    // run is never heard.
    "aps": ["alert": ["title": "Atelier", "body": "A session needs you"], "mutable-content": 1],
    "k": keyId,
    "p": p,
]
let json = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
print(String(decoding: json, as: UTF8.self))
