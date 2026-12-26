//
//  SyncUpload.swift
//  Anchor
//
//  One sync with the server while an account is signed in: a download of what
//  changed there, then an upload of every record the server does not have yet.
//  The download comes first, so a phone that has just signed in takes what
//  the account holds before it sends anything. Reading the rows is in
//  SyncDownload.swift, and SyncApply.swift alone writes them to the store.
//
//  Which records to send comes from a ledger of what was sent, not from the
//  time of the last upload: a restore adds records with old `updatedAt`
//  values, which a time would skip.
//
//  Never print or log a token or the key, and put none in a failure's text.
//

import Foundation
import os
import WidgetKit

// MARK: Ledger

/// A row of a store record, as the ledger tracks it. The settings row is not
/// one: it has no record behind it.
nonisolated protocol SyncRecordRow: SyncRow {
    var id: UUID { get }
    var updatedAt: Date { get }
    var deletedAt: Date? { get }
}

nonisolated extension SyncAnchorRow: SyncRecordRow {}
nonisolated extension SyncHabitRow: SyncRecordRow {}
nonisolated extension SyncCompletionRow: SyncRecordRow {}
nonisolated extension SyncDayOverrideRow: SyncRecordRow {}
nonisolated extension SyncPauseRow: SyncRecordRow {}

/// What the server already has for one account, by what was last sent.
nonisolated struct SyncLedger: Codable, Equatable, Sendable {
    struct Settings: Codable, Equatable, Sendable {
        var workDays: [Int]
        var dayStartMinutes: Int

        init(workDays: [Int], dayStartMinutes: Int) {
            self.workDays = workDays
            self.dayStartMinutes = dayStartMinutes
        }

        init(_ export: DataExport) {
            self.init(workDays: export.workDays, dayStartMinutes: export.dayStartMinutes ?? 0)
        }
    }

    let userID: UUID
    /// The last settings sent, or nil before the first time.
    var settings: Settings?
    /// Per table, each sent record's id and the `updatedAt` it was sent with,
    /// in whole milliseconds since 1970: the precision that is sent, and a
    /// number a file gives back exactly. A downloaded record counts as sent.
    private var sent: [String: [String: Int64]] = [:]
    /// Per table, the newest `synced_at` a finished download read, as the
    /// server wrote it. Optional, so a ledger file from before downloads
    /// still decodes.
    var cursors: [String: String]?

    init(userID: UUID) {
        self.userID = userID
    }

    /// Whether the record was sent with the `updatedAt` it has now.
    func holds<Row: SyncRecordRow>(_ row: Row) -> Bool {
        sent[Row.table]?[row.id.uuidString] == Self.milliseconds(row.updatedAt)
    }

    mutating func record<Row: SyncRecordRow>(_ rows: [Row]) {
        for row in rows {
            sent[Row.table, default: [:]][row.id.uuidString] = Self.milliseconds(row.updatedAt)
        }
    }

    /// Records the rows a download read whose record the store, exported as
    /// `store` after it, holds as it was read, so they are not sent back. A
    /// record the download retired is left out, so that its deletion is sent.
    mutating func record(_ rows: SyncDownload.Rows, heldIn store: DataExport, plan: SyncDownload.Plan) {
        record(rows.anchors, heldIn: store.anchors.map { ($0.id, $0.updatedAt) }, except: plan.anchors.retired)
        record(rows.habits, heldIn: store.habits.map { ($0.id, $0.updatedAt) }, except: plan.habits.retired)
        record(rows.completions, heldIn: store.completions.map { ($0.id, $0.updatedAt) }, except: plan.completions.retired)
        record(rows.dayOverrides, heldIn: store.dayOverrides.map { ($0.id, $0.updatedAt) }, except: plan.dayOverrides.retired)
        record(rows.pauses, heldIn: store.pauses.map { ($0.id, $0.updatedAt) }, except: plan.pauses.retired)
        if let row = rows.settings {
            let account = Settings(workDays: row.workDays, dayStartMinutes: row.dayStartMinutes)
            if plan.settings == account || account == Settings(store) { settings = account }
        }
    }

    private mutating func record<Row: SyncRecordRow>(
        _ rows: [Row], heldIn records: [(id: UUID, updatedAt: Date)], except retired: Set<UUID>
    ) {
        let held = Dictionary(records.map { ($0.id, Self.milliseconds($0.updatedAt)) }, uniquingKeysWith: max)
        record(rows.filter { !retired.contains($0.id) && held[$0.id] == Self.milliseconds($0.updatedAt) })
    }

    /// The precision in which two times of a record are compared.
    static func milliseconds(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000).rounded())
    }
}

// MARK: Status

/// How the syncs have gone, and how the Account row and sheet say it.
nonisolated struct SyncStatus: Equatable, Sendable {
    /// When a sync last finished, its download and its upload both.
    var lastFinished: Date?
    /// Why the last sync failed, or nil when it finished.
    var failure: String?

    /// The failure's text: a status code at most, never what was sent.
    static func failureText(for error: Error) -> String {
        if error is SyncDownload.UnreadableRows { return "Could not read the server's rows" }
        if error is SyncDownload.NotSaved { return "Could not save the download on this phone" }
        return switch error as? AuthError {
        case .offline: "No connection"
        case .signedOut: "Sign in again"
        case .refused(let status): "Server error \(status)"
        case .unreachable: "No answer from the server"
        // The store or the Keychain could not be read.
        case .notConfigured, nil: "Could not read the data on this phone"
        }
    }

    /// The Account row's value: "Off", "Sign in again", or when signed in
    /// "On · sync failed", "On · not synced yet", "On · today",
    /// "On · yesterday" or "On · 4 days ago".
    static func rowText(account: AccountStatus, sync: SyncStatus, now: Date, calendar: Calendar = .current) -> String {
        switch account {
        case .signedOut: return "Off"
        case .needsSignIn: return "Sign in again"
        case .signedIn: break
        }
        if sync.failure != nil { return "On · sync failed" }
        guard let lastFinished = sync.lastFinished else { return "On · not synced yet" }
        return switch daysAgo(lastFinished, now: now, calendar: calendar) {
        case ...0: "On · today"
        case 1: "On · yesterday"
        case let days: "On · \(days) days ago"
        }
    }

    /// The sheet's line: "Sync failed", "Not synced yet", "Synced today at
    /// 8:14 AM", "Synced yesterday" or "Synced Dec 20".
    func line(now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        if failure != nil { return "Sync failed" }
        guard let lastFinished else { return "Not synced yet" }
        switch Self.daysAgo(lastFinished, now: now, calendar: calendar) {
        case ...0:
            let time = calendar.dateComponents([.hour, .minute], from: lastFinished)
            return "Synced today at \(DayClock.clockText((time.hour ?? 0) * 60 + (time.minute ?? 0)))"
        case 1:
            return "Synced yesterday"
        default:
            var style = Date.FormatStyle(locale: locale, calendar: calendar).month(.abbreviated).day()
            style.timeZone = calendar.timeZone
            return "Synced \(lastFinished.formatted(style))"
        }
    }

    /// Calendar days from `date` to `now`; below 0 once the clock was moved back.
    private static func daysAgo(_ date: Date, now: Date, calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
    }
}

// MARK: State

/// Keeps the ledger, in a file, and the status, in UserDefaults.
///
/// A sign-out clears both, and can come while a sync waits on the network.
/// So each sync writes under the run number it began with, and a write from
/// a run older than the last `clear()` is dropped.
nonisolated final class SyncState: Sendable {
    static let shared = SyncState(
        ledgerFile: .applicationSupportDirectory.appending(path: "SyncLedger.json"),
        defaults: .standard
    )

    /// Posted on the main thread when the status may have changed.
    static let didChange = Notification.Name("SyncState.didChange")

    private static let lastFinishedKey = "syncLastFinished"
    private static let failureKey = "syncLastFailure"

    private let ledgerFile: URL
    /// UserDefaults is safe to use from any thread.
    private nonisolated(unsafe) let defaults: UserDefaults
    /// The current run number. Held while writing, so a clear cannot fall
    /// between the check and the write.
    private let currentRun = OSAllocatedUnfairLock(initialState: 0)

    init(ledgerFile: URL, defaults: UserDefaults) {
        self.ledgerFile = ledgerFile
        self.defaults = defaults
    }

    var status: SyncStatus {
        SyncStatus(
            lastFinished: defaults.object(forKey: Self.lastFinishedKey) as? Date,
            failure: defaults.string(forKey: Self.failureKey)
        )
    }

    /// The number to write under, and the user's ledger: an empty one when
    /// the file is missing, unreadable or another user's. The status that
    /// came with another user's ledger is cleared.
    func begin(for userID: UUID) -> (run: Int, ledger: SyncLedger) {
        currentRun.withLock { run in
            guard let kept = keptLedger() else { return (run, SyncLedger(userID: userID)) }
            if kept.userID == userID { return (run, kept) }
            clearStatus()
            return (run, SyncLedger(userID: userID))
        }
    }

    private func keptLedger() -> SyncLedger? {
        (try? Data(contentsOf: ledgerFile)).flatMap { try? JSONDecoder().decode(SyncLedger.self, from: $0) }
    }

    func isCurrent(_ run: Int) -> Bool {
        currentRun.withLock { $0 == run }
    }

    /// A ledger that cannot be written is let go: its rows are sent again
    /// next time, which changes nothing on the server.
    func save(_ ledger: SyncLedger, run: Int) {
        write(run: run) {
            try? FileManager.default.createDirectory(
                at: ledgerFile.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try? JSONEncoder().encode(ledger).write(to: ledgerFile, options: .atomic)
        }
    }

    func finish(at date: Date, run: Int) {
        write(run: run) {
            defaults.set(date, forKey: Self.lastFinishedKey)
            defaults.removeObject(forKey: Self.failureKey)
        }
        postChange()
    }

    func fail(_ text: String, run: Int) {
        write(run: run) { defaults.set(text, forKey: Self.failureKey) }
        postChange()
    }

    /// Deletes the ledger and the status, and shuts out the run in flight.
    func clear() {
        currentRun.withLock { run in
            run += 1
            try? FileManager.default.removeItem(at: ledgerFile)
            clearStatus()
        }
        postChange()
    }

    private func clearStatus() {
        defaults.removeObject(forKey: Self.lastFinishedKey)
        defaults.removeObject(forKey: Self.failureKey)
    }

    private func write(run: Int, _ body: @Sendable () -> Void) {
        currentRun.withLock { current in
            if current == run { body() }
        }
    }

    private func postChange() {
        Task { @MainActor in NotificationCenter.default.post(name: Self.didChange, object: nil) }
    }
}

// MARK: Uploader

/// Syncs the store with the account: a download, then an upload. Use `shared`
/// in the app, so only one sync runs at a time.
actor SyncUploader {
    nonisolated static let shared = SyncUploader(
        client: .shared,
        config: .live,
        transport: URLSessionTransport(),
        state: .shared,
        settings: UserDefaults(suiteName: OwnerID.appGroup),
        didApply: showDownload(in:)
    )

    /// Posted on the main thread when a download has changed the store or the
    /// settings, for `ContentView` to open the store again.
    nonisolated static let storeDidChange = Notification.Name("SyncUploader.storeDidChange")

    /// How long a sync may hold up a reminder's button.
    nonisolated static let reminderLimit: Duration = .seconds(10)
    /// How long a sync may run once the app is left.
    nonisolated static let backgroundLimit: Duration = .seconds(10)
    /// The most rows in one request.
    private static let batchSize = 500

    private let client: AuthClient
    private let config: SupabaseConfig
    private let transport: any AuthTransport
    private let state: SyncState
    /// Where the work days and the day start are kept. UserDefaults is safe to
    /// use from any thread.
    private nonisolated(unsafe) let settings: UserDefaults?
    private let didApply: @MainActor @Sendable (AnchorStore) async -> Void
    private let now: @Sendable () -> Date

    /// The sync in flight. Its value is nil when there is nothing to say of
    /// its download.
    private var running: Task<SyncDownload.Outcome?, Never>?

    /// `didApply` runs after a download that changed anything, before the
    /// upload.
    init(
        client: AuthClient,
        config: SupabaseConfig,
        transport: any AuthTransport,
        state: SyncState,
        settings: UserDefaults?,
        didApply: @escaping @MainActor @Sendable (AnchorStore) async -> Void,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.client = client
        self.config = config
        self.transport = transport
        self.state = state
        self.settings = settings
        self.didApply = didApply
        self.now = now
    }

    /// Downloads what changed on the account since the last sync and uploads
    /// what the server does not have yet, when an account is signed in. The
    /// outcome is recorded in the state; nothing is thrown.
    ///
    /// During a sync, a second call starts nothing and returns when that sync
    /// ends.
    func sync(from store: AnchorStore) async {
        _ = await (running ?? start(store)).value
    }

    /// `sync(from:)`, stopped where it is after `limit`. A download is applied
    /// whole or not at all. The limit also stops a sync that was already
    /// running: this is for a caller the system suspends the app after, which
    /// would cut the sync off anyway.
    func sync(from store: AnchorStore, within limit: Duration) async {
        let sync = running ?? start(store)
        await wait(for: sync, within: limit) { sync.cancel() }
    }

    /// A sync that sends a change just made. A sync in flight may have read
    /// the store before the change, so this waits for it to end and then runs
    /// one of its own.
    func syncAfterChange(from store: AnchorStore) async {
        while let running { _ = await running.value }
        // The limit ran out during the wait.
        guard !Task.isCancelled else { return }
        _ = await start(store).value
    }

    /// `syncAfterChange(from:)`, stopped where it is after `limit`, which
    /// covers the wait for the sync in flight too and stops that one the same
    /// way.
    func syncAfterChange(from store: AnchorStore, within limit: Duration) async {
        let sync = Task { await syncAfterChange(from: store) }
        await wait(for: sync, within: limit) { await self.stop(sync) }
    }

    /// Stops a sync after a change, whether it runs or still waits for another.
    private func stop(_ syncAfterChange: Task<Void, Never>) {
        // First, so that it starts nothing when the running one ends.
        syncAfterChange.cancel()
        running?.cancel()
    }

    /// Returns when `sync` ends, or after `limit`, once `stop` was called.
    private func wait<Value: Sendable>(
        for sync: Task<Value, Never>, within limit: Duration, stop: @escaping @Sendable () async -> Void
    ) async {
        // Not a task group, which would wait for the sync past the limit
        // while the sync waits on the client's shared token refresh.
        let (ended, end) = AsyncStream<Never>.makeStream()
        Task {
            _ = await sync.value
            end.finish()
        }
        let timer = Task {
            try await Task.sleep(for: limit)
            await stop()
            end.finish()
        }
        for await _ in ended {}
        timer.cancel()
    }

    /// "Sync now": a sync that reads every row of the account, whatever was
    /// read before, which puts right a phone that missed something. Returns
    /// how its download went, or nil when there is nothing to say: no account
    /// is signed in, it was signed out meanwhile, or the sync was stopped.
    func syncNow(from store: AnchorStore) async -> SyncDownload.Outcome? {
        // The sync in flight may read only what changed.
        while let running { _ = await running.value }
        return await start(store, readsEverything: true).value
    }

    /// A task of its own, so a view that goes away does not stop it.
    private func start(_ store: AnchorStore, readsEverything: Bool = false) -> Task<SyncDownload.Outcome?, Never> {
        let task = Task {
            let outcome = await run(store, readsEverything: readsEverything)
            running = nil
            return outcome
        }
        running = task
        return task
    }

    private func run(_ store: AnchorStore, readsEverything: Bool) async -> SyncDownload.Outcome? {
        guard config.isConfigured, let userID = await client.userID() else { return nil }
        let (run, kept) = state.begin(for: userID)
        var ledger = kept

        var applied: Applied?
        var downloadError: Error?
        do {
            let reader = SyncDownload.Reader(
                config: config, userID: userID, cursors: readsEverything ? [:] : ledger.cursors ?? [:]
            ) { try await self.send($0, run: run) }
            let result = try await apply(try await reader.read(), to: store, ledger: ledger, run: run)
            ledger = result.ledger
            applied = result
            if result.plan.changesAnything { await didApply(store) }
        } catch {
            if Self.isStopped(by: error) { return nil }
            downloadError = error
        }

        // The upload goes ahead without the download: the server keeps the
        // newest of each record.
        var uploaded: DataExport?
        var uploadError: Error?
        do {
            // A phone that has not read the account yet must not put its own
            // settings over the account's.
            let sendsSettings = downloadError == nil || ledger.settings != nil
            uploaded = try await upload(store, userID: userID, sendsSettings: sendsSettings, run: run, ledger: &ledger)
        } catch {
            if !Self.isStopped(by: error) { uploadError = error }
        }

        if let error = downloadError ?? uploadError {
            state.fail(SyncStatus.failureText(for: error), run: run)
        } else if uploaded != nil {
            state.finish(at: now(), run: run)
        }
        // After a sign-out the outcome is of an account the phone has left.
        guard state.isCurrent(run) else { return nil }
        if let downloadError { return .init(error: downloadError) }
        return applied.map { .init(rows: $0.rows, plan: $0.plan, uploaded: uploaded) }
    }

    /// Whether `error` comes from the limit or a sign-out, which is no
    /// failure.
    private static func isStopped(by error: Error) -> Bool {
        Task.isCancelled || error is CancellationError
    }

    // MARK: Download

    /// A download that was applied and saved.
    private struct Applied: Sendable {
        var rows: SyncDownload.Rows
        var plan: SyncDownload.Plan
        /// With the rows and the cursors of the download in it.
        var ledger: SyncLedger
    }

    /// Applies what was read and then moves the cursors, with nothing awaited
    /// in between, so a sync is never stopped half-way through it.
    @MainActor
    private func apply(
        _ reading: SyncDownload.Reading, to store: AnchorStore, ledger: SyncLedger, run: Int
    ) throws -> Applied {
        try Task.checkCancellation()
        guard state.isCurrent(run) else { throw CancellationError() }
        let plan: SyncDownload.Plan
        do {
            plan = try store.applyDownload(reading.rows, lastSent: ledger.settings, now: now(), settings: settings)
        } catch {
            throw SyncDownload.NotSaved()
        }
        var updated = ledger
        if !reading.cursors.isEmpty {
            updated.cursors = (ledger.cursors ?? [:]).merging(reading.cursors) { $1 }
        }
        // Without the export the rows are sent back, which changes nothing.
        if let export = try? store.syncExport(at: now(), settings: settings) {
            updated.record(reading.rows, heldIn: export, plan: plan)
        }
        if updated != ledger { state.save(updated, run: run) }
        return Applied(rows: reading.rows, plan: plan, ledger: updated)
    }

    /// Shows a download that changed something: in the widget, in the app's
    /// tabs and in the reminders. Returns once the reminders are refreshed.
    @MainActor
    private static func showDownload(in store: AnchorStore) async {
        WidgetCenter.shared.reloadAllTimelines()
        NotificationCenter.default.post(name: storeDidChange, object: nil)
        // Opened again, for the day start the download may have saved.
        await ReminderScheduler.refreshAndWait(store: AnchorStore(container: store.container))
    }

    // MARK: Upload

    /// Sends what the server does not have yet, and returns the export it was
    /// taken from.
    private func upload(
        _ store: AnchorStore, userID: UUID, sendsSettings: Bool, run: Int, ledger: inout SyncLedger
    ) async throws -> DataExport {
        let export = try await store.syncExport(at: now(), settings: settings)
        // Later tables refer to earlier ones.
        try await send(export.anchors.map { SyncAnchorRow($0, accountID: userID) }, run: run, ledger: &ledger)
        try await send(export.habits.map { SyncHabitRow($0, accountID: userID) }, run: run, ledger: &ledger)
        try await send(export.completions.map { SyncCompletionRow($0, accountID: userID) }, run: run, ledger: &ledger)
        try await send(export.dayOverrides.map { SyncDayOverrideRow($0, accountID: userID) }, run: run, ledger: &ledger)
        try await send(export.pauses.map { SyncPauseRow($0, accountID: userID) }, run: run, ledger: &ledger)
        if sendsSettings {
            try await sendSettings(SyncSettingsRow(export, accountID: userID, updatedAt: now()), run: run, ledger: &ledger)
        }
        return export
    }

    /// Sends the rows the ledger does not hold, and saves the ledger after
    /// each request, so a failure resends only what is left.
    private func send<Row: SyncRecordRow>(_ rows: [Row], run: Int, ledger: inout SyncLedger) async throws {
        let unsent = rows.filter { !ledger.holds($0) }
        for start in stride(from: 0, to: unsent.count, by: Self.batchSize) {
            let batch = Array(unsent[start..<min(start + Self.batchSize, unsent.count)])
            try await post(batch, run: run)
            ledger.record(batch)
            state.save(ledger, run: run)
        }
    }

    private func sendSettings(_ row: SyncSettingsRow, run: Int, ledger: inout SyncLedger) async throws {
        let settings = SyncLedger.Settings(workDays: row.workDays, dayStartMinutes: row.dayStartMinutes)
        guard ledger.settings != settings else { return }
        try await post([row], run: run)
        ledger.settings = settings
        state.save(ledger, run: run)
    }

    // MARK: Requests

    /// Sends one batch.
    private func post<Row: SyncRow>(_ rows: [Row], run: Int) async throws {
        guard let url = URL(string: "\(config.url)/rest/v1/\(Row.table)") else { throw AuthError.notConfigured }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("resolution=merge-duplicates,return=minimal", forHTTPHeaderField: "Prefer")
        request.httpBody = try Row.requestBody(for: rows)
        _ = try await send(request, run: run)
    }

    /// Sends one request of a sync and returns the body of a
    /// 200–299 answer. A 401 renews the token and tries once more.
    private func send(_ request: URLRequest, run: Int) async throws -> Data {
        try Task.checkCancellation()
        let token = try await client.accessToken()
        var answer = try await send(request, token: token, run: run)
        if answer.status == 401 {
            let renewed = try await client.accessToken(replacing: token)
            answer = try await send(request, token: renewed, run: run)
            if answer.status == 401 { throw AuthError.signedOut }
        }
        guard (200..<300).contains(answer.status) else { throw AuthError.refused(status: answer.status) }
        return answer.body
    }

    /// Adds the key, the token and the timeout, and sends the request once.
    private func send(_ request: URLRequest, token: String, run: Int) async throws -> (body: Data, status: Int) {
        // After a sign-out the token can be another account's.
        guard state.isCurrent(run) else { throw CancellationError() }
        try Task.checkCancellation()
        var request = request
        request.timeoutInterval = 15
        request.setValue(config.publishableKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        do {
            return try await transport.send(request)
        } catch {
            throw AuthError(transportError: error)
        }
    }
}
