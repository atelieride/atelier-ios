import Foundation

/// Keeps the images a device sends within the relay's budget and the computer's limits. The relay closes a device
/// connection that sends more than 4 MiB in 10 s (protocol §4.3), and keeping to it is the device's duty (§6.4): the
/// images' base64 stays within 3 MiB per rolling 10 s, room left for the frames' overhead and everything else the
/// phone sends meanwhile. The computer takes at most 20 images and 12 MiB of them (decoded) a minute (§6.4): an image
/// that would pass either waits until there is room, rather than be refused. Images go one at a time; times are in
/// milliseconds.
public struct UploadPacer: Sendable {
    public static let defaultWindow: Double = 10_000
    public static let defaultBudget = 3 * 1024 * 1024
    /// The computer's own limits per channel.
    public static let minute: Double = 60_000
    public static let imagesPerMinute = 20
    public static let bytesPerMinute = 12 * 1024 * 1024

    let window: Double
    let budget: Int
    /// What went (or is booked to go), oldest first: when, its base64's size and its bytes'.
    private var sent: [(at: Double, wire: Int, decoded: Int)] = []

    public init(window: Double = defaultWindow, budget: Int = defaultBudget) {
        self.window = window
        self.budget = budget
    }

    /// How long to wait from `now` before sending `bytes` more of base64 (`decoded` bytes of image), and that send
    /// booked for that moment.
    public mutating func reserve(_ bytes: Int, decoded: Int = 0, now: Double) -> Double {
        sent.removeAll { $0.at <= now - max(window, Self.minute) }
        // One at a time: never before one booked earlier.
        var start = max(now, sent.last?.at ?? now)
        // Each step waits for the oldest send in a window it would overfill to leave that window.
        while true {
            var leaves: [Double] = []
            let recent = sent.filter { $0.at > start - window }
            if let oldest = recent.first, recent.reduce(0, { $0 + $1.wire }) + bytes > budget {
                leaves.append(oldest.at + window)
            }
            let lastMinute = sent.filter { $0.at > start - Self.minute }
            if let oldest = lastMinute.first, lastMinute.count + 1 > Self.imagesPerMinute
                || lastMinute.reduce(0, { $0 + $1.decoded }) + decoded > Self.bytesPerMinute {
                leaves.append(oldest.at + Self.minute)
            }
            guard let next = leaves.min() else { break }
            start = next
        }
        sent.append((at: start, wire: bytes, decoded: decoded))
        return start - now
    }

    /// The computer answered the last send at `at`: it counts from then, so a send that crawled up a slow link can't
    /// share a window with the next one at the relay.
    public mutating func delivered(at: Double) {
        guard let last = sent.indices.last else { return }
        sent[last].at = max(sent[last].at, at)
    }
}
