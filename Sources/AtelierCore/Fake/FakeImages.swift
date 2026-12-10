import Foundation

/// An image the phone handed the fake computer on one channel: the terminal it is for, its kind, its number (the
/// file it would be kept in) and when it came.
struct FakeImage {
    let terminal: String
    let kind: ImageKind
    let number: Int
    let bytes: Int
    let at: Date
}

/// `image` and `paste` (protocol §6.2), with the limits of §6.4: the fake keeps no bytes, only what the rules need. A
/// reference is used up once its `say` or `paste` went; a refused one stays for the retry.
extension FakeHost {
    static let imageUnusable = "This image can't be used."
    static let imageGone = "The image isn't on the computer any more. Send it again."
    static let tooManyImages = "Too many images at once; try again in a minute."
    static let openFirst = "Open this terminal before typing into it."
    /// How long a reference names its image.
    static let imageLife: TimeInterval = 10 * 60
    static let imagesHeld = 10
    static let imagesPerMinute = 20
    static let imageBytesPerMinute = 12 * 1024 * 1024

    /// Why Atelier's strict schemas (zod `.strict()`, `src/main/remote/messages.ts`) would refuse a `say`, `image`,
    /// `paste`, `context`, `changes`, `diff` or a voice message; nil when they take it. Atelier answers a refused message
    /// "This message is not one Atelier understands.", which the phone reads as an older Atelier: the fake refuses the
    /// same, so a phone that drifts from the schema fails its own tests.
    static func schemaProblem(_ message: [String: Any]) -> String? {
        func isRid(_ value: Any?) -> Bool { (value as? Int).map { (1...Int(Int32.max)).contains($0) } ?? false }
        func isTerminal(_ value: Any?) -> Bool { (value as? String).map { (1...64).contains($0.utf16.count) } ?? false }
        func isReference(_ value: Any?) -> Bool {
            guard let text = value as? String, (1...64).contains(text.utf16.count) else { return false }
            return text.unicodeScalars.allSatisfy { scalar in
                scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || scalar == "_" || scalar == "-")
            }
        }
        func onlyKeys(_ allowed: Set<String>) -> Bool { Set(message.keys).isSubset(of: allowed) }
        // JSON's true and false, not numbers.
        func isBool(_ number: NSNumber) -> Bool { CFGetTypeID(number) == CFBooleanGetTypeID() }
        func isTrue(_ number: NSNumber) -> Bool { isBool(number) && number.boolValue }
        switch message["t"] as? String {
        case "say":
            guard onlyKeys(["t", "rid", "id", "text", "images"]) else { return "an unknown field" }
            guard isRid(message["rid"]), isTerminal(message["id"]), let text = message["text"] as? String else {
                return "its shape"
            }
            // Lines and tabs, no other control character, no line or paragraph separator.
            let refused = text.unicodeScalars.contains { scalar in
                scalar != "\n" && scalar != "\t"
                    && (scalar.properties.generalCategory == .control || scalar == "\u{2028}" || scalar == "\u{2029}")
            }
            guard text.utf8.count <= DeviceMessage.sayLimitBytes, !refused else { return "its text" }
            if let images = message["images"] {
                guard let references = images as? [Any], (1...ImagePreparation.perMessage).contains(references.count),
                      references.allSatisfy(isReference) else { return "its images" }
            }
            // Never blank, but empty when it carries images; JavaScript's trim takes a byte order mark too.
            let blank = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
                .isEmpty
            if blank, !(text.isEmpty && message["images"] != nil) { return "its text" }
        case "image":
            guard onlyKeys(["t", "rid", "id", "type", "data"]) else { return "an unknown field" }
            guard isRid(message["rid"]), isTerminal(message["id"]),
                  let type = message["type"] as? String, type.utf16.count <= 16, message["data"] is String else {
                return "its shape"
            }
        case "context":
            guard onlyKeys(["t", "rid", "id"]) else { return "an unknown field" }
            guard isRid(message["rid"]), isTerminal(message["id"]) else { return "its shape" }
        case "changes":
            guard onlyKeys(["t", "rid", "project"]) else { return "an unknown field" }
            guard isRid(message["rid"]), isTerminal(message["project"]) else { return "its shape" }
        case "diff":
            guard onlyKeys(["t", "rid", "project", "key"]) else { return "an unknown field" }
            guard isRid(message["rid"]), isTerminal(message["project"]), let key = message["key"] as? String,
                  key.utf16.count == 22, key.unicodeScalars.allSatisfy({ scalar in
                      scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || scalar == "_" || scalar == "-")
                  }) else { return "its shape" }
        case "paste":
            guard onlyKeys(["t", "rid", "id", "image"]) else { return "an unknown field" }
            guard isRid(message["rid"]), isTerminal(message["id"]), isReference(message["image"]) else {
                return "its shape"
            }
        case "voiceStart":
            guard onlyKeys(["t", "rid", "id", "resume"]) else { return "an unknown field" }
            // `resume` is there only when true.
            guard isRid(message["rid"]), isTerminal(message["id"]),
                  message["resume"] == nil || (message["resume"] as? NSNumber).map(isTrue) == true else {
                return "its shape"
            }
        case "voiceStop", "voiceHush":
            guard onlyKeys(["t"]) else { return "an unknown field" }
        case "voiceMute", "voiceHold":
            let key = message["t"] as? String == "voiceMute" ? "muted" : "on"
            guard onlyKeys(["t", key]) else { return "an unknown field" }
            guard (message[key] as? NSNumber).map(isBool) == true else { return "its shape" }
        case "voiceChoose":
            guard onlyKeys(["t", "n", "key"]) else { return "an unknown field" }
            guard let n = message["n"] as? Int, (1...9).contains(n), let key = message["key"] as? [String: Any],
                  Set(key.keys) == ["ask", "page"], key["ask"] is String || key["ask"] is NSNull, key["page"] is String
            else { return "its shape" }
        case "speech":
            guard onlyKeys(["t", "e"]) else { return "an unknown field" }
            guard message["e"] is [String: Any] else { return "its shape" }
        default:
            break
        }
        return nil
    }

    func receiveImage(_ message: [String: Any], id: String, rid: Int, link: FakeHostLink) {
        guard options.images else { return refuse(rid, "invalid", Self.notUnderstood, link) }
        guard let session = sessions.first(where: { $0.id == id }) else {
            return refuse(rid, "not-found", "This session has ended.", link)
        }
        // A Claude session's prompt takes images; a plain terminal's only once the phone attached it.
        guard session.claude || link.attached.contains(id) else { return refuse(rid, "invalid", Self.openFirst, link) }
        // Base64url without padding and nothing else: the bytes' exact spelling, as Atelier checks it.
        guard let kind = (message["type"] as? String).flatMap(ImageKind.init(rawValue:)),
              let data = message["data"] as? String, let bytes = Base64URL.decode(data), Base64URL.encode(bytes) == data,
              (1...ImagePreparation.hostLimit).contains(bytes.count), bytes.starts(with: kind.signature) else {
            return refuse(rid, "invalid", Self.imageUnusable, link)
        }
        let now = Date()
        link.forgetImages(before: now)
        let lastMinute = link.imageTimes.reduce(0) { $0 + $1.bytes }
        guard link.imageTimes.count < Self.imagesPerMinute, lastMinute + bytes.count <= Self.imageBytesPerMinute else {
            return refuse(rid, "busy", Self.tooManyImages, link)
        }
        // Ten held at most: the oldest goes first.
        while link.images.count >= Self.imagesHeld,
              let oldest = link.images.min(by: { $0.value.number < $1.value.number })?.key {
            link.images[oldest] = nil
        }
        nextImage += 1
        let reference = "img-\(nextImage)"
        link.images[reference] = FakeImage(terminal: id, kind: kind, number: nextImage, bytes: bytes.count, at: now)
        link.imageTimes.append((at: now, bytes: bytes.count))
        link.deliver(Self.json(["t": "ok", "rid": rid, "image": reference]))
    }

    /// The images `references` name, when this channel still holds every one of them for that terminal.
    func heldImages(_ references: [String], for id: String, link: FakeHostLink) -> [FakeImage]? {
        link.forgetImages(before: Date())
        let images = references.compactMap { link.images[$0] }
        guard images.count == references.count, images.allSatisfy({ $0.terminal == id }) else { return nil }
        return images
    }

    /// Atelier's own Paste of an image: its file's path, typed into the terminal, which takes the size as typing does.
    func paste(_ reference: String?, into id: String, rid: Int, link: FakeHostLink) {
        guard options.images else { return refuse(rid, "invalid", Self.notUnderstood, link) }
        guard link.attached.contains(id), let terminal = terminals[id] else {
            return refuse(rid, "invalid", Self.openFirst, link)
        }
        guard let reference, let image = heldImages([reference], for: id, link: link)?.first else {
            return refuse(rid, "invalid", Self.imageGone, link)
        }
        link.images[reference] = nil
        if let size = link.fitted.removeValue(forKey: id) {
            terminal.size = size
            link.deliver(Self.json(["t": "size", "id": id, "cols": size.cols, "rows": size.rows]))
            link.deliver(Self.json(["t": "out", "id": id, "data": terminal.screen()]))
        }
        let output = terminal.type(Self.pastedPath(image) + " ")
        if !output.isEmpty { link.deliver(Self.json(["t": "out", "id": id, "data": output])) }
        link.deliver(Self.json(["t": "ok", "rid": rid]))
    }

    /// Where the fake computer keeps a pasted image.
    static func pastedPath(_ image: FakeImage) -> String {
        "/tmp/atelier/pasted-\(image.number).\(image.kind == .png ? "png" : "jpg")"
    }
}

extension FakeHostLink {
    /// Images past their ten minutes are let go; the per-minute count keeps the last minute.
    func forgetImages(before now: Date) {
        images = images.filter { now.timeIntervalSince($0.value.at) < FakeHost.imageLife }
        imageTimes.removeAll { now.timeIntervalSince($0.at) >= 60 }
    }
}
