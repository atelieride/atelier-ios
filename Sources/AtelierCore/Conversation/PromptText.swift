import Foundation

/// A prompt's text as Claude Code writes it in the transcript: an image pasted into its prompt shows as `[Image #N]`
/// (N is Claude Code's own counter in that conversation), the pasted images first, then the words after a space
/// (protocol §6.6). The phone draws those markers as chips and says them as words; matching a prompt sent from here
/// to its entry leaves them out.
public enum PromptText {
    public enum Part: Equatable, Sendable {
        case text(String)
        case image(Int)
    }

    /// The text cut at its markers, in order; text that only looks like one stays text.
    public static func parts(_ text: String) -> [Part] {
        var parts: [Part] = []
        var pending = ""
        var rest = Substring(text)
        while let open = rest.range(of: "[Image #") {
            let digits = rest[open.upperBound...].prefix { $0.isASCII && $0.isNumber }
            let after = digits.endIndex
            guard !digits.isEmpty, after < rest.endIndex, rest[after] == "]", let number = Int(digits) else {
                // Not a marker: keep it as text and look past its bracket.
                pending += rest[..<open.upperBound]
                rest = rest[open.upperBound...]
                continue
            }
            pending += rest[..<open.lowerBound]
            if !pending.isEmpty { parts.append(.text(pending)) }
            pending = ""
            parts.append(.image(number))
            rest = rest[rest.index(after: after)...]
        }
        pending += rest
        if !pending.isEmpty { parts.append(.text(pending)) }
        return parts
    }

    /// The markers at the start of the prompt (where pasted images go), only whitespace between them, and the text
    /// after them, trimmed.
    public static func leadingImages(_ text: String) -> (images: [Int], rest: String) {
        var images: [Int] = []
        var parts = parts(text)[...]
        while let first = parts.first {
            if case .image(let n) = first {
                images.append(n)
            } else if case .text(let words) = first, words.allSatisfy(\.isWhitespace), parts.count > 1 {
                // Whitespace between two markers, or before the first.
            } else {
                break
            }
            parts.removeFirst()
        }
        let rest = parts.map { part in
            switch part {
            case .text(let words): words
            case .image(let n): marker(n)
            }
        }.joined()
        return (images, rest.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// As VoiceOver says it: each marker "Image N", the leading ones listed before the words.
    public static func spoken(_ text: String) -> String {
        let (images, rest) = leadingImages(text)
        let inline = parts(rest).map { part in
            switch part {
            case .text(let words): words
            case .image(let n): "Image \(n)"
            }
        }.joined()
        return (images.map { "Image \($0)" } + (inline.isEmpty ? [] : [inline])).joined(separator: ", ")
    }

    /// The prompt's words without its markers, trimmed and every run of whitespace one space, and how many markers
    /// it had: what a prompt sent from here is matched with.
    static func withoutImages(_ text: String) -> (words: String, images: Int) {
        var images = 0
        let words = parts(text).map { part -> String in
            switch part {
            case .text(let words): return words
            case .image:
                images += 1
                return " "
            }
        }.joined()
        return (words.split(whereSeparator: \.isWhitespace).joined(separator: " "), images)
    }

    static func marker(_ n: Int) -> String { "[Image #\(n)]" }
}
