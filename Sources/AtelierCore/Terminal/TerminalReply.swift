import Foundation

/// What a terminal sends by itself, answering its program rather than the person: focus reports (once the program
/// turns them on, the terminal says at once whether it has the focus), cursor and status reports, device attributes,
/// mode and window reports, keyboard flags, colors and other OSC, DCS or APC strings. Such answers come one call at a
/// time, never mixed with typing; anything else (text, Enter, a key, a paste, a mouse report) is the person's input.
public enum TerminalReply {
    /// Whether `data` is only the terminal's own answers to its program.
    public static func only(_ data: String) -> Bool {
        let bytes = Array(data.utf8)
        guard !bytes.isEmpty else { return false }
        var i = 0
        while i < bytes.count {
            guard bytes[i] == esc, i + 1 < bytes.count else { return false }
            switch bytes[i + 1] {
            case UInt8(ascii: "["):
                guard let end = csiReply(bytes, from: i + 2) else { return false }
                i = end
            case UInt8(ascii: "]"), UInt8(ascii: "P"), UInt8(ascii: "_"):
                guard let end = stringEnd(bytes, from: i + 2) else { return false }
                i = end
            default:
                return false
            }
        }
        return true
    }

    private static let esc: UInt8 = 0x1b

    /// The end of a control sequence that starts at `start` (after ESC [) when it is an answer, else nil. Keys end in
    /// A–D, H, F, P, Q, S, Z, ~ or u without "?", mouse reports in M or m: none of these. One key overlaps: a modified
    /// F3 from a hardware keyboard (ESC [ 1 ; mod R) has the shape of a cursor report on the first row and is taken for
    /// one, so it never takes the size and, while the phone only looks, never reaches the program.
    private static func csiReply(_ bytes: [UInt8], from start: Int) -> Int? {
        var j = start
        // Parameters (0–9 ; : < = > ?), then intermediates (space … /), then the final byte.
        while j < bytes.count, (0x30...0x3f).contains(bytes[j]) { j += 1 }
        let parameters = bytes[start..<j]
        let intermediatesStart = j
        while j < bytes.count, (0x20...0x2f).contains(bytes[j]) { j += 1 }
        let intermediates = bytes[intermediatesStart..<j]
        guard j < bytes.count, (0x40...0x7e).contains(bytes[j]) else { return nil }
        let final = bytes[j]
        let question = parameters.first == UInt8(ascii: "?")
        let isReply: Bool
        switch final {
        // Focus in and out.
        case UInt8(ascii: "I"), UInt8(ascii: "O"):
            isReply = parameters.isEmpty && intermediates.isEmpty
        // Cursor position (a modified F3 too, see above), device status.
        case UInt8(ascii: "R"), UInt8(ascii: "n"):
            isReply = intermediates.isEmpty
        // A macro space report (DECMSR).
        case UInt8(ascii: "{"):
            isReply = intermediates.elementsEqual([UInt8(ascii: "*")])
        // Device attributes, primary and secondary.
        case UInt8(ascii: "c"):
            isReply = intermediates.isEmpty && !parameters.isEmpty
        // Window and in-band size reports.
        case UInt8(ascii: "t"):
            isReply = intermediates.isEmpty && !parameters.isEmpty
        // A mode's state (DECRQM).
        case UInt8(ascii: "y"):
            isReply = intermediates.elementsEqual([UInt8(ascii: "$")])
        // The keyboard enhancement flags; a key in that protocol has no "?".
        case UInt8(ascii: "u"):
            isReply = question && intermediates.isEmpty
        default:
            isReply = false
        }
        return isReply ? j + 1 : nil
    }

    /// The end of an OSC, DCS or APC string that starts at `start`: after its BEL or ST (ESC \), else nil.
    private static func stringEnd(_ bytes: [UInt8], from start: Int) -> Int? {
        var j = start
        while j < bytes.count {
            if bytes[j] == 0x07 { return j + 1 }
            if bytes[j] == esc, j + 1 < bytes.count, bytes[j + 1] == UInt8(ascii: "\\") { return j + 2 }
            j += 1
        }
        return nil
    }
}
