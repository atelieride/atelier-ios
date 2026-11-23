import Foundation
import Observation

/// Keeps the widget snapshot in step with the computer the app shows: it writes at most once per `delay`, only when
/// what widgets show changed, then asks WidgetKit to reload (`reload`: this module doesn't link WidgetKit). Nothing
/// is written until a `state` arrived on the current connection: before the first one an empty list would claim
/// "All clear", and after a resume the lists kept from before may be older than what the notification extension
/// patched in meanwhile. The snapshot never outlives its computer's pairing.
@MainActor
public final class WidgetFeed {
    private let model: AppModel
    private let store: WidgetStore
    private let reload: @MainActor () -> Void
    private let delay: Duration
    /// What the store holds, as last read or written.
    private var written: WidgetSnapshot?
    private var pending: Task<Void, Never>?

    public init(model: AppModel, store: WidgetStore, reload: @escaping @MainActor () -> Void,
                delay: Duration = .seconds(1)) {
        self.model = model
        self.store = store
        self.reload = reload
        self.delay = delay
    }

    /// Follows the model from now on.
    public func start() {
        written = store.load()
        changed()
    }

    /// The app is going to the background: writes what widgets show now, even when nothing changed, and reloads them.
    /// The snapshot is dated when its lists were last known current (`AppModel.widgetSnapshot`): now if the computer
    /// was online until the app left, earlier if it had gone away; widgets say how old their data is.
    public func flush() {
        write(evenIfUnchanged: true)
    }

    /// Something widgets may show changed (or the feed just started): follow the model again, and write after the
    /// delay; at once when the stored snapshot's computer is no longer paired.
    private func changed() {
        withObservationTracking {
            // Building the snapshot reads exactly what a write would.
            _ = model.computers
            _ = model.selectedConnection?.hasFreshState
            _ = model.widgetSnapshot(now: Date())
        } onChange: { [weak self] in
            // Called before the change lands: look again once it has.
            Task { @MainActor [weak self] in self?.changed() }
        }
        if let written, !isPaired(written) {
            write(evenIfUnchanged: false)
        } else if pending == nil {
            pending = Task { [weak self, delay] in
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
                self?.write(evenIfUnchanged: false)
            }
        }
    }

    private func write(evenIfUnchanged: Bool) {
        pending?.cancel()
        pending = nil
        // The notification extension may have patched the file since this feed's last write.
        written = store.load()
        var wrote = false
        if let stale = written, !isPaired(stale), (try? store.clear()) != nil {
            written = nil
            wrote = true
        }
        if let snapshot = current(now: Date()) {
            let unchanged = written.map(snapshot.showsTheSame(as:)) ?? false
            if evenIfUnchanged || !unchanged, (try? store.save(snapshot)) != nil {
                written = snapshot
                wrote = true
            }
        }
        if wrote { reload() }
    }

    /// The snapshot to write; nil until a `state` arrived on the current connection. A connection the app paused for
    /// the background keeps whether the computer was online: pausing says nothing about the computer.
    private func current(now: Date) -> WidgetSnapshot? {
        guard let connection = model.selectedConnection, connection.hasFreshState,
              var snapshot = model.widgetSnapshot(now: now) else { return nil }
        if connection.status == .paused, let written, written.computer.id == snapshot.computer.id {
            snapshot.computer.online = written.computer.online
        }
        return snapshot
    }

    private func isPaired(_ snapshot: WidgetSnapshot) -> Bool {
        model.computers.contains { $0.id == snapshot.computer.id }
    }
}
