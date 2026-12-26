//
//  AutoSync.swift
//  Anchor
//
//  Sends the app's changes without being asked: a few seconds after the last
//  one, and at once when the app is left.
//
//  Only a write the user makes on the app's screens calls `changed()`. Code
//  that applies or shows a download, or opens the store again, never does, so
//  a sync that takes the other phone's changes never starts another one.
//

import Foundation

/// Decides when a change made in the app is synced. Use `shared` in the app.
@MainActor
final class AutoSync {
    static let shared = AutoSync(
        wait: { try? await Task.sleep(for: .seconds(3)) },
        syncAfterChange: { await SyncUploader.shared.syncAfterChange(from: $0) },
        leaveAfterChange: { await SyncUploader.shared.syncAfterChange(from: $0, within: SyncUploader.backgroundLimit) },
        leave: { await SyncUploader.shared.sync(from: $0, within: SyncUploader.backgroundLimit) },
        settings: UserDefaults(suiteName: OwnerID.appGroup)
    )

    typealias Sync = @MainActor (AnchorStore) async -> Void

    /// The store the app's screens are on. A sync takes the one held when it
    /// starts: a container opened earlier can answer from records it has
    /// cached.
    var store: AnchorStore?

    private let wait: @MainActor () async -> Void
    private let syncAfterChange: Sync
    private let leaveAfterChange: Sync
    private let leave: Sync
    private let settings: UserDefaults?
    private let now: () -> Date
    /// The wait after the last change, until its sync starts.
    private var waiting: Task<Void, Never>?

    /// `wait` is the pause after a change; it is cancelled when another change
    /// or leaving the app takes its place. `leaveAfterChange` and `leave` are
    /// the syncs on leaving with a change waiting and with none. `settings` is
    /// where the widget looks before it reads the account.
    init(
        wait: @escaping @MainActor () async -> Void,
        syncAfterChange: @escaping Sync,
        leaveAfterChange: @escaping Sync,
        leave: @escaping Sync,
        settings: UserDefaults?,
        now: @escaping () -> Date = { Date() }
    ) {
        self.wait = wait
        self.syncAfterChange = syncAfterChange
        self.leaveAfterChange = leaveAfterChange
        self.leave = leave
        self.settings = settings
        self.now = now
    }

    /// Syncs once no other change has been made for the length of the wait,
    /// and leaves the reading of the account to the app for the next minutes.
    /// Call it after each write the user makes, once it has succeeded.
    func changed() {
        if let settings {
            WidgetDownload.holdOff(until: now().addingTimeInterval(WidgetDownload.interval), in: settings)
        }
        waiting?.cancel()
        waiting = Task {
            await wait()
            guard !Task.isCancelled else { return }
            // From here a new change starts a wait of its own and leaves this
            // sync alone.
            waiting = nil
            if let store { await syncAfterChange(store) }
        }
    }

    /// Syncs at once, in place of the wait if there is one. Returns when the
    /// sync has ended or reached its limit.
    func appLeft() async {
        let hasChange = waiting != nil
        waiting?.cancel()
        waiting = nil
        guard let store else { return }
        if hasChange {
            await leaveAfterChange(store)
        } else {
            await leave(store)
        }
    }
}
