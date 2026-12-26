//
//  WidgetDownload.swift
//  Shared (Anchor app and AnchorWidgetExtension)
//
//  Takes the account's changes in the widget's process, when iOS reloads the
//  widget, and decides when to ask for the next reload. Only the widget runs
//  it; it is in Shared/ so the tests reach it, and because the app tells it
//  what the app has read already.
//
//  The app's sync does not depend on it. The ledger does not know what was
//  read here, so the app reads the same rows again and finds them held.
//
//  Never print or log a token or the key.
//

import Foundation

nonisolated struct WidgetDownload: Sendable {
    /// The App Group's key for the time before which the widget reads nothing.
    static let notBeforeKey = "widgetDownloadNotBefore"
    /// The App Group's key for the cursors, with the user they belong to.
    static let cursorsKey = "widgetDownloadCursors"
    /// The least time between two reads, and from a read or a change in the
    /// app to the widget's next one.
    static let interval: TimeInterval = 5 * 60
    /// How long after a tap the widget reads nothing, so the reload that shows
    /// the tap does not wait on the network.
    static let tapPause: TimeInterval = 30

    private let client: AuthClient
    private let config: SupabaseConfig
    private let requests: WidgetRequests
    /// UserDefaults is safe to use from any thread.
    private nonisolated(unsafe) let defaults: UserDefaults
    private let limit: Duration
    private let now: @Sendable () -> Date

    /// `limit` is how long one `run` may hold up the widget's reload.
    init(
        client: AuthClient,
        config: SupabaseConfig,
        transport: any AuthTransport,
        defaults: UserDefaults,
        limit: Duration = .seconds(5),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.client = client
        self.config = config
        requests = WidgetRequests(client: client, config: config, transport: transport)
        self.defaults = defaults
        self.limit = limit
        self.now = now
    }

    /// Whether there is an account to read. Makes no request.
    func isSignedIn() async -> Bool {
        guard config.isConfigured else { return false }
        return await client.userID() != nil
    }

    // MARK: Taking changes

    /// Set in the same step as the save, so a limit that runs out then does
    /// not hide that records changed.
    @MainActor
    private final class Outcome {
        var changedRecords = false
    }

    /// Puts what changed on the account since the last read into `store`, and
    /// returns whether that changed any record. Does nothing when no account
    /// is signed in or the time to read has not come. Whatever fails or takes
    /// longer than the limit applies nothing, and is read again next time.
    ///
    /// The account's work days and day start are never taken: the app does
    /// that, which knows whether this phone has changed its own.
    @MainActor
    func run(in store: AnchorStore) async -> Bool {
        let outcome = Outcome()
        // Not a task group, which would wait past the limit for a token
        // refresh, since that does not stop when its caller does.
        let taking = Task { try await takeChanges(into: store, outcome) }
        let (ended, end) = AsyncStream<Never>.makeStream()
        Task {
            _ = await taking.result
            end.finish()
        }
        let timer = Task {
            try await Task.sleep(for: limit)
            end.finish()
        }
        for await _ in ended {}
        timer.cancel()
        // From here an apply that has not begun never does.
        taking.cancel()
        return outcome.changedRecords
    }

    @MainActor
    private func takeChanges(into store: AnchorStore, _ outcome: Outcome) async throws {
        guard config.isConfigured, let userID = await client.userID() else { return }
        // Nothing is awaited between the look and the new time, so of two
        // faces that reload together one reads.
        guard !isHeldOff else { return }
        defaults.set(now().addingTimeInterval(Self.interval), forKey: Self.notBeforeKey)

        let reader = SyncDownload.Reader(
            config: config, userID: userID, cursors: Self.cursors(of: userID, in: defaults)
        ) { [requests] in try await requests.send($0) }
        var reading = try await reader.read()
        reading.rows.settings = nil
        // The app can have signed out, or in to another account, meanwhile.
        guard await client.userID() == userID else { return }

        // Nothing is awaited from here, so a run is never stopped half-way.
        try Task.checkCancellation()
        let plan = try store.applyDownload(reading.rows, lastSent: nil, now: now(), settings: defaults)
        outcome.changedRecords = plan.changesRecords
        Self.save(Self.cursors(of: userID, in: defaults).merging(reading.cursors) { $1 }, of: userID, in: defaults)
    }

    // MARK: When to read

    /// Whether the time to read has not come yet.
    var isHeldOff: Bool {
        guard let notBefore = defaults.object(forKey: Self.notBeforeKey) as? Date else { return false }
        return now() < notBefore
    }

    /// Reads nothing for the next 30 seconds. Each of the widget's buttons
    /// calls it first.
    func holdOffForTap() {
        Self.holdOff(until: now().addingTimeInterval(Self.tapPause), in: defaults)
    }

    /// Reads nothing before `date`, or before the stored time if that is later.
    static func holdOff(until date: Date, in defaults: UserDefaults) {
        if let stored = defaults.object(forKey: notBeforeKey) as? Date, stored >= date { return }
        defaults.set(date, forKey: notBeforeKey)
    }

    // MARK: Cursors

    /// Has the widget go on from what the app read and saved at `date`, for as
    /// long as the same user is signed in.
    static func continueFrom(_ cursors: [String: String], of userID: UUID, at date: Date, in defaults: UserDefaults) {
        save(cursors, of: userID, in: defaults)
        defaults.set(date.addingTimeInterval(interval), forKey: notBeforeKey)
    }

    private static let userField = "userID"
    private static let cursorsField = "cursors"

    /// The stored cursors, or none when they are another user's.
    private static func cursors(of userID: UUID, in defaults: UserDefaults) -> [String: String] {
        guard let stored = defaults.dictionary(forKey: cursorsKey),
              stored[userField] as? String == userID.uuidString else { return [:] }
        return stored[cursorsField] as? [String: String] ?? [:]
    }

    private static func save(_ cursors: [String: String], of userID: UUID, in defaults: UserDefaults) {
        defaults.set([userField: userID.uuidString, cursorsField: cursors] as [String: Any], forKey: cursorsKey)
    }
}

/// When the widget's timeline asks for its next reload, and the coming day's
/// entry it carries.
nonisolated struct WidgetReload: Equatable, Sendable {
    /// How long after an entry a signed-in widget looks at the account again.
    static let accountInterval: TimeInterval = 20 * 60

    let date: Date
    /// The date of the timeline's second entry, the day's end, or nil when that
    /// is not ahead. It does not depend on `date`: iOS may give no reload near
    /// the day's end, and with this entry the widget turns to the new day
    /// without one.
    let nextDayEntryDate: Date?

    /// `entryDate` is the date of the timeline's first entry, and `dayEnd` the
    /// end of the day it falls in.
    init(after entryDate: Date, dayEnd: Date, isSignedIn: Bool) {
        let nextLook = entryDate.addingTimeInterval(Self.accountInterval)
        if dayEnd <= entryDate {
            date = entryDate.addingTimeInterval(3600)
            nextDayEntryDate = nil
        } else {
            date = isSignedIn ? min(nextLook, dayEnd) : dayEnd
            nextDayEntryDate = dayEnd
        }
    }
}
