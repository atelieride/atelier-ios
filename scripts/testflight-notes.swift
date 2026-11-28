// Sets TestFlight's "What to Test" of an Atelier Dev build from CHANGELOG.md's section of that build, through the App
// Store Connect API (the team's key, as testflight.sh reads it). testflight.sh runs it after each upload.
//
// Usage: swift scripts/testflight-notes.swift <build> [--wait <minutes>] [--dry-run]
//   --wait <minutes>  wait that long for Apple to process the build (it isn't listed until then); default 0
//   --dry-run         read only: the build's state, its current text, and the text it would set
// ASC_KEY_ID and ASC_ISSUER_ID come from the environment, else from ~/.appstoreconnect/api-key.env; the key is
// ~/.appstoreconnect/private_keys/AuthKey_<ASC_KEY_ID>.p8.
import CryptoKit
import Foundation

let bundleID = "dev.useatelier.ios"
let api = "https://api.appstoreconnect.apple.com"

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data("✗ \(message)\n".utf8))
    exit(code)
}

func say(_ message: String) { print("▸ \(message)") }

// MARK: Arguments

var arguments = Array(CommandLine.arguments.dropFirst())
let dryRun = arguments.contains("--dry-run")
arguments.removeAll { $0 == "--dry-run" }
var waitMinutes = 0.0
if let i = arguments.firstIndex(of: "--wait"), i + 1 < arguments.count, let minutes = Double(arguments[i + 1]) {
    waitMinutes = minutes
    arguments.removeSubrange(i...(i + 1))
}
guard arguments.count == 1, let build = Int(arguments[0]) else {
    fail("usage: swift scripts/testflight-notes.swift <build> [--wait <minutes>] [--dry-run]", code: 64)
}

// MARK: The notes

/// The build's section as plain text, one paragraph per change: `**` and backticks dropped, an `[Atelier > v]` tag said
/// in words (TestFlight shows plain text).
func whatToTest(build: Int) -> String {
    guard let changelog = try? String(contentsOfFile: "CHANGELOG.md", encoding: .utf8) else {
        fail("No CHANGELOG.md here: run it from the repository's root.")
    }
    var inSection = false
    var items: [[String]] = []
    var open = false
    for line in changelog.components(separatedBy: .newlines) {
        if line.hasPrefix("#") {
            inSection = line.trimmingCharacters(in: .whitespaces) == "## \(build)"
            open = false
            continue
        }
        guard inSection else { continue }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
            items.append([String(trimmed.dropFirst(2))])
            open = true
        } else if open, !trimmed.isEmpty, line.first?.isWhitespace == true {
            items[items.count - 1].append(trimmed)
        } else {
            open = false
        }
    }
    guard !items.isEmpty else { fail("CHANGELOG.md has no changes under \"## \(build)\".") }
    let tag = #/^\[Atelier\s*>\s*([0-9A-Za-z.+-]+)\]\s*/#
    return items.map { parts in
        var item = parts.joined(separator: " ")
        var needs: String?
        if let match = item.firstMatch(of: tag) {
            needs = String(match.1)
            item = String(item[match.range.upperBound...])
        }
        item = item.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
        if let needs { item += " (Needs Atelier newer than \(needs) on the computer.)" }
        return "• " + item
    }.joined(separator: "\n\n")
}

// MARK: App Store Connect

func setting(_ name: String) -> String? {
    if let value = ProcessInfo.processInfo.environment[name], !value.isEmpty { return value }
    let file = NSString(string: "~/.appstoreconnect/api-key.env").expandingTildeInPath
    guard let text = try? String(contentsOfFile: file, encoding: .utf8) else { return nil }
    return text.components(separatedBy: .newlines).last { $0.hasPrefix("\(name)=") }
        .map { String($0.dropFirst(name.count + 1)).trimmingCharacters(in: CharacterSet(charactersIn: "\" ")) }
}

func base64url(_ data: Data) -> String {
    data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
}

/// A 15-minute ES256 token for the team's API key.
func token() -> String {
    guard let keyID = setting("ASC_KEY_ID"), let issuer = setting("ASC_ISSUER_ID") else {
        fail("No App Store Connect API key (ASC_KEY_ID, ASC_ISSUER_ID): README \"TestFlight\".")
    }
    let path = NSString(string: "~/.appstoreconnect/private_keys/AuthKey_\(keyID).p8").expandingTildeInPath
    guard let pem = try? String(contentsOfFile: path, encoding: .utf8),
          let key = try? P256.Signing.PrivateKey(pemRepresentation: pem) else { fail("No usable API key at \(path).") }
    let now = Int(Date().timeIntervalSince1970)
    let header = base64url(Data(#"{"alg":"ES256","kid":"\#(keyID)","typ":"JWT"}"#.utf8))
    let claims = base64url(Data(#"{"iss":"\#(issuer)","iat":\#(now),"exp":\#(now + 900),"aud":"appstoreconnect-v1"}"#.utf8))
    guard let signature = try? key.signature(for: Data("\(header).\(claims)".utf8)) else { fail("Couldn't sign the token.") }
    return "\(header).\(claims).\(base64url(signature.rawRepresentation))"
}

let bearer = token()

func call(_ method: String, _ path: String, _ body: [String: Any]? = nil) async -> [String: Any] {
    var request = URLRequest(url: URL(string: api + path)!, timeoutInterval: 30)
    request.httpMethod = method
    request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    if let body { request.httpBody = try? JSONSerialization.data(withJSONObject: body) }
    guard let (data, response) = try? await URLSession.shared.data(for: request),
          let status = (response as? HTTPURLResponse)?.statusCode else { fail("\(method) \(path): no answer.") }
    // Apple's own reason, in the error's JSON.
    guard (200..<300).contains(status) else { fail("\(method) \(path): \(status) \(String(decoding: data.prefix(800), as: UTF8.self))") }
    return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
}

func items(_ json: [String: Any]) -> [[String: Any]] { json["data"] as? [[String: Any]] ?? [] }
func attributes(_ item: [String: Any]) -> [String: Any] { item["attributes"] as? [String: Any] ?? [:] }
func query(_ pairs: [String: String]) -> String {
    var components = URLComponents()
    components.queryItems = pairs.map { URLQueryItem(name: $0.key, value: $0.value) }
    return components.percentEncodedQuery ?? ""
}

let text = whatToTest(build: build)
guard let app = items(await call("GET", "/v1/apps?" + query(["filter[bundleId]": bundleID]))).first,
      let appID = app["id"] as? String else { fail("No App Store Connect app for \(bundleID).") }
// A build's localization takes one of the app's own locales: its primary one (en-GB), not en-US.
let locale = attributes(app)["primaryLocale"] as? String ?? "en-US"

// The build is listed only once Apple has processed the upload: wait for it, then for VALID.
let deadline = Date().addingTimeInterval(waitMinutes * 60)
var buildID: String?
while true {
    let found = items(await call("GET", "/v1/builds?" + query(["filter[app]": appID, "filter[version]": "\(build)"])))
    let state = found.first.map { attributes($0)["processingState"] as? String ?? "?" }
    if let state, state != "PROCESSING" {
        guard state == "VALID" else { fail("Build \(build) is \(state) in App Store Connect.") }
        buildID = found.first?["id"] as? String
        break
    }
    guard Date() < deadline else {
        fail("Build \(build) isn't processed yet (\(state ?? "not listed")): run swift scripts/testflight-notes.swift \(build) later.", code: 2)
    }
    try? await Task.sleep(for: .seconds(30))
}
guard let buildID else { fail("Build \(build) has no id.") }

let localizations = items(await call("GET", "/v1/builds/\(buildID)/betaBuildLocalizations"))
let existing = localizations.first { attributes($0)["locale"] as? String == locale }
if dryRun {
    say("Build \(build) is processed; its What to Test (\(locale)): \(existing.map { "\(attributes($0)["whatsNew"] ?? "")" } ?? "none")")
    print(text)
    exit(0)
}
// TestFlight's "What to Test" is the attribute `whatsNew` (`whatToTest` is refused as unknown).
if let existing, let id = existing["id"] as? String {
    _ = await call("PATCH", "/v1/betaBuildLocalizations/\(id)",
                   ["data": ["type": "betaBuildLocalizations", "id": id, "attributes": ["whatsNew": text]]])
} else {
    _ = await call("POST", "/v1/betaBuildLocalizations", ["data": [
        "type": "betaBuildLocalizations",
        "attributes": ["locale": locale, "whatsNew": text],
        "relationships": ["build": ["data": ["type": "builds", "id": buildID]]],
    ]])
}
say("Build \(build)'s What to Test is set from CHANGELOG.md.")
