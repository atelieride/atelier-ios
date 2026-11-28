import Foundation
import Observation

/// What fills one Claude session's context, as the computer last analysed it, and the analysis going on. The last
/// report stays through a new analysis and a failed one, so the sheet never goes blank while it refreshes.
@MainActor
@Observable
public final class ContextAnalysis {
    public enum Phase: Equatable, Sendable {
        /// Never analysed while the app ran.
        case idle
        /// On its way; the step once the computer said one.
        case analyzing(ContextStep?)
        case done
        /// Why the last one failed, in the computer's words (or the connection's).
        case failed(String)
        /// The computer's Atelier predates the request: it needs an update.
        case needsNewerAtelier
    }

    /// A report this old, or this many points off the session's context now, is asked for again.
    static let staleAfter: TimeInterval = 5 * 60
    static let driftPoints = 5.0

    public let id: String
    public private(set) var phase: Phase = .idle
    public private(set) var report: ContextReport?
    /// When the last report came, by this phone's clock (the computer's may differ).
    public private(set) var receivedAt: Date?
    @ObservationIgnored private weak var connection: ComputerConnection?
    /// The Atelier version that didn't know the request: an update is asked again, the same one isn't.
    @ObservationIgnored private var refusedBy: String?

    init(id: String, connection: ComputerConnection) {
        self.id = id
        self.connection = connection
    }

    public var analyzing: Bool {
        if case .analyzing = phase { return true }
        return false
    }

    /// Whether opening the sheet should ask the computer: never while one runs, while it is away, or when the same
    /// Atelier said it doesn't know the request; else when there is no report, it is 5 minutes old, or the session's
    /// context moved 5 points from it (a compaction, `/clear`, a long reply).
    public func wanted(contextPct: Double?, now: Date = Date()) -> Bool {
        guard !analyzing, let connection, connection.status == .online else { return false }
        if phase == .needsNewerAtelier { return connection.hostVersion != refusedBy }
        guard let report, let receivedAt, phase == .done else { return true }
        if now.timeIntervalSince(receivedAt) >= Self.staleAfter { return true }
        guard let contextPct, report.max > 0 else { return false }
        return abs(Double(report.total) / Double(report.max) * 100 - contextPct) >= Self.driftPoints
    }

    /// Asks the computer again, unless an analysis is already on its way.
    public func analyze() {
        guard !analyzing, let connection else { return }
        phase = .analyzing(nil)
        Task {
            do {
                let report = try await connection.analyzeContext(id) { [weak self] step in
                    guard let self, self.analyzing else { return }
                    self.phase = .analyzing(step)
                }
                self.report = report
                receivedAt = Date()
                phase = .done
            } catch let error as RequestError {
                if error.needsNewerHost {
                    refusedBy = connection.hostVersion
                    phase = .needsNewerAtelier
                } else {
                    phase = .failed(Self.describe(error))
                }
            } catch {
                phase = .failed("The session couldn't be analyzed.")
            }
        }
    }

    static func describe(_ error: RequestError) -> String {
        switch error {
        case .host(_, let message) where !message.isEmpty: message
        case .notConnected, .connectionLost: "The computer isn't connected."
        case .timedOut: "The computer didn't answer in time."
        default: "The session couldn't be analyzed."
        }
    }
}
