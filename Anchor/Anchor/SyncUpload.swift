//
//  SyncUpload.swift
//  Anchor
//
//  The one-way upload to the sync server: every record of the store the
//  server does not have yet, while an account is signed in. The phone stays
//  the source of truth. The upload reads the store through `dataExport()`,
//  never writes to it, and downloads nothing. "Sync now" follows it with the
//  check in SyncDownload.swift, which writes nothing either.
//
//  Which records to send comes from a ledger of what was sent, not from the
//  time of the last upload: a restore adds records with old `updatedAt`
//  values, which a time would skip.
//
//  Never print or log a token or the key, and put none in a failure's text.
//

import Foundation
import os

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
    }

    let userID: UUID
    /// The last settings sent, or nil before the first time.
    var settings: Settings?
    /// Per table, each sent record's id and the `updatedAt` it was sent with,
    /// in whole milliseconds since 1970: the precision that is sent, and a
    /// number a file gives back exactly.
    private var sent: [String: [String: Int64]] = [:]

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

    /// The precision in which two times of a record are compared.
    static func milliseconds(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000).rounded())
    }
}

// MARK: Status

/// How the uploads have gone, and how the Account row and sheet say it.
nonisolated struct SyncStatus: Equatable, Sendable {
    /// When an upload last finished with nothing left to send.
    var lastFinished: Date?
    /// Why the last upload stopped, or nil when it finished.
    var failure: String?

    /// The failure's text: a status code at most, never what was sent.
    static func failureText(for error: Error) -> String {
        switch error as? AuthError {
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
/// A sign-out clears both, and can come while an upload waits on the network.
/// So each upload writes under the run number it began with, and a write from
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

    /// What `begin(for:)` returns, for a check, which changes nothing: the
    /// status that came with another user's ledger stays.
    func read(for userID: UUID) -> (run: Int, ledger: SyncLedger) {
        currentRun.withLock { run in
            let kept = keptLedger().flatMap { $0.userID == userID ? $0 : nil }
            return (run, kept ?? SyncLedger(userID: userID))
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

/// Sends the store's unsent records, and checks what a download would change.
/// Use `shared` in the app, so only one upload or check runs at a time.
actor SyncUploader {
    nonisolated static let shared = SyncUploader(
        client: .shared,
        config: .live,
        transport: URLSessionTransport(),
        state: .shared
    )

    /// How long an upload may hold up a reminder's button.
    nonisolated static let reminderLimit: Duration = .seconds(10)
    /// The most rows in one request.
    private static let batchSize = 500

    private let client: AuthClient
    private let config: SupabaseConfig
    private let transport: any AuthTransport
    private let state: SyncState
    private let now: @Sendable () -> Date

    /// The upload in flight.
    private var running: Task<Void, Never>?
    /// The check in flight, which an upload waits for.
    private var checking: Task<SyncDownload.Check?, Never>?

    init(
        client: AuthClient,
        config: SupabaseConfig,
        transport: any AuthTransport,
        state: SyncState,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.client = client
        self.config = config
        self.transport = transport
        self.state = state
        self.now = now
    }

    /// Uploads what the server does not have yet, when an account is signed
    /// in. The outcome is recorded in the state; nothing is thrown.
    ///
    /// During an upload, a second call sends nothing and returns when that
    /// upload ends.
    func upload(from store: AnchorStore) async {
        await (running ?? start(store)).value
    }

    /// `upload(from:)`, stopped where it is after `limit`. The limit also
    /// stops an upload that was already running: this is for a caller the
    /// system suspends the app after, which would cut the upload off anyway.
    func upload(from store: AnchorStore, within limit: Duration) async {
        let upload = running ?? start(store)
        // Not a task group, which would wait for the upload past the limit
        // while the upload waits on the client's shared token refresh.
        let (ended, end) = AsyncStream<Never>.makeStream()
        Task {
            await upload.value
            end.finish()
        }
        let timer = Task {
            try await Task.sleep(for: limit)
            upload.cancel()
            end.finish()
        }
        for await _ in ended {}
        timer.cancel()
    }

    /// "Sync now": `upload(from:)`, then a check of what a download would
    /// change, whether or not the upload went well. The check reads the
    /// account's rows and writes nothing, here or on the server. Returns nil
    /// when there is nothing to say: no account is signed in, or it was
    /// signed out meanwhile.
    func uploadAndCheck(from store: AnchorStore) async -> SyncDownload.Check? {
        await upload(from: store)
        // Another upload can have started since.
        while let running { await running.value }
        if let checking { return await checking.value }
        let task = Task {
            let check = await check(store)
            checking = nil
            return check
        }
        checking = task
        return await task.value
    }

    /// A task of its own, so a view that goes away does not stop it.
    private func start(_ store: AnchorStore) -> Task<Void, Never> {
        let task = Task {
            _ = await checking?.value
            await run(store)
            running = nil
        }
        running = task
        return task
    }

    private func run(_ store: AnchorStore) async {
        guard config.isConfigured, let userID = await client.userID() else { return }
        var (run, ledger) = state.begin(for: userID)
        do {
            let export = try await store.dataExport(at: now())
            // Later tables refer to earlier ones.
            try await send(export.anchors.map { SyncAnchorRow($0, accountID: userID) }, run: run, ledger: &ledger)
            try await send(export.habits.map { SyncHabitRow($0, accountID: userID) }, run: run, ledger: &ledger)
            try await send(export.completions.map { SyncCompletionRow($0, accountID: userID) }, run: run, ledger: &ledger)
            try await send(export.dayOverrides.map { SyncDayOverrideRow($0, accountID: userID) }, run: run, ledger: &ledger)
            try await send(export.pauses.map { SyncPauseRow($0, accountID: userID) }, run: run, ledger: &ledger)
            try await sendSettings(SyncSettingsRow(export, accountID: userID, updatedAt: now()), run: run, ledger: &ledger)
            state.finish(at: now(), run: run)
        } catch {
            // Stopped by the limit or a sign-out, which is no failure.
            if Task.isCancelled || error is CancellationError { return }
            state.fail(SyncStatus.failureText(for: error), run: run)
        }
    }

    private func check(_ store: AnchorStore) async -> SyncDownload.Check? {
        guard config.isConfigured, let userID = await client.userID() else { return nil }
        let (run, ledger) = state.read(for: userID)
        let result: SyncDownload.Check
        do {
            let reader = SyncDownload.Reader(config: config, userID: userID) { try await self.send($0, run: run) }
            let rows = try await reader.rows()
            let export = try await store.dataExport(at: now())
            result = .init(rows: rows, plan: SyncDownload.plan(rows, into: export, lastSent: ledger.settings))
        } catch {
            result = .init(error: error)
        }
        // After a sign-out the result is of an account the phone has left.
        return state.isCurrent(run) ? result : nil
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

    /// Sends one request of an upload or a check and returns the body of a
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
