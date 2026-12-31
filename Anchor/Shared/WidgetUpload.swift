//
//  WidgetUpload.swift
//  Shared (Anchor app and AnchorWidgetExtension)
//
//  Sends what a tap on the widget changed to the account, from the widget's
//  process. It takes nothing from the account; `WidgetDownload` does. Only the
//  widget uses it; it is in Shared/ so the tests reach it.
//
//  The app's sync does not depend on it. Its ledger does not know what was
//  sent here, so it sends the same rows again, which changes nothing on the
//  server. A row that is given up here is therefore only late.
//
//  Never print or log a token or the key.
//

import Foundation

nonisolated struct WidgetUpload: Sendable {
    /// The App Group's key for the time from which changes are still to be
    /// sent, absent when none are.
    static let sinceKey = "widgetUploadSince"
    /// The most rows in one request.
    private static let batchSize = 500

    private let client: AuthClient
    private let config: SupabaseConfig
    private let requests: WidgetRequests
    /// UserDefaults is safe to use from any thread.
    private nonisolated(unsafe) let defaults: UserDefaults
    private let limit: Duration

    /// `limit` is how long one `send` may hold up the tap's intent.
    init(
        client: AuthClient,
        config: SupabaseConfig,
        transport: any AuthTransport,
        defaults: UserDefaults,
        limit: Duration = .seconds(5)
    ) {
        self.client = client
        self.config = config
        requests = WidgetRequests(client: client, config: config, transport: transport)
        self.defaults = defaults
        self.limit = limit
    }

    /// Sends the records changed at `start` or later, and those an earlier
    /// call could not send, when an account is signed in. Returns when that is
    /// done or the limit is reached. `start` is the moment just before the
    /// tap's write.
    func send(from store: AnchorStore, changedSince start: Date) async {
        // Not a task group, which would wait past the limit for a token
        // refresh, since that does not stop when its caller does.
        let sending = Task { await sendChanges(in: store, since: start) }
        let (ended, end) = AsyncStream<Never>.makeStream()
        Task {
            await sending.value
            end.finish()
        }
        let timer = Task {
            try await Task.sleep(for: limit)
            end.finish()
        }
        for await _ in ended {}
        timer.cancel()
        sending.cancel()
    }

    private func sendChanges(in store: AnchorStore, since start: Date) async {
        let since = keep(start)
        guard config.isConfigured, let userID = await client.userID() else {
            defaults.removeObject(forKey: Self.sinceKey)
            return
        }
        do {
            let export = try await store.dataExport()
            // Later tables refer to earlier ones.
            try await post(export.anchors.filter { $0.updatedAt >= since }.map { SyncAnchorRow($0, accountID: userID) })
            try await post(export.habits.filter { $0.updatedAt >= since }.map { SyncHabitRow($0, accountID: userID) })
            try await post(export.completions.filter { $0.updatedAt >= since }.map { SyncCompletionRow($0, accountID: userID) })
            try await post(export.dayOverrides.filter { $0.updatedAt >= since }.map { SyncDayOverrideRow($0, accountID: userID) })
            try await post(export.pauses.filter { $0.updatedAt >= since }.map { SyncPauseRow($0, accountID: userID) })
            try await post((export.skips ?? []).filter { $0.updatedAt >= since }.map { SyncSkipRow($0, accountID: userID) })
            forget(since)
        } catch AuthError.signedOut {
            forget(since)
        } catch AuthError.refused(let status) where (400..<500).contains(status) {
            // The app's sync sorts it out. Kept, it would be refused again on
            // every tap.
            forget(since)
        } catch {
            // Kept again, since another tap's call may have removed it.
            _ = keep(since)
        }
    }

    // MARK: What is still to be sent

    /// Whether an earlier call could not send its changes.
    var hasUnsent: Bool { defaults.object(forKey: Self.sinceKey) is Date }

    /// Stores the earlier of `date` and the stored date, and returns it.
    private func keep(_ date: Date) -> Date {
        let since = min(date, defaults.object(forKey: Self.sinceKey) as? Date ?? date)
        defaults.set(since, forKey: Self.sinceKey)
        return since
    }

    /// Removes the stored date, unless another call has put an earlier one
    /// there.
    private func forget(_ date: Date) {
        guard defaults.object(forKey: Self.sinceKey) as? Date == date else { return }
        defaults.removeObject(forKey: Self.sinceKey)
    }

    // MARK: Requests

    /// Sends the rows as `SyncUploader` does, and makes no request for none.
    private func post<Row: SyncRow>(_ rows: [Row]) async throws {
        guard let url = URL(string: "\(config.url)/rest/v1/\(Row.table)") else { throw AuthError.notConfigured }
        for start in stride(from: 0, to: rows.count, by: Self.batchSize) {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("resolution=merge-duplicates,return=minimal", forHTTPHeaderField: "Prefer")
            request.httpBody = try Row.requestBody(for: Array(rows[start..<min(start + Self.batchSize, rows.count)]))
            _ = try await requests.send(request)
        }
    }
}

/// The requests of the widget's upload and download, all with the widget's
/// one client.
nonisolated struct WidgetRequests: Sendable {
    let client: AuthClient
    let config: SupabaseConfig
    let transport: any AuthTransport

    /// Sends one request and returns the body of a 200–299 answer. A 401
    /// renews the token and tries once more.
    func send(_ request: URLRequest) async throws -> Data {
        let token = try await client.accessToken()
        var answer = try await send(request, token: token)
        if answer.status == 401 {
            answer = try await send(request, token: try await client.accessToken(replacing: token))
        }
        guard (200..<300).contains(answer.status) else { throw AuthError.refused(status: answer.status) }
        return answer.body
    }

    /// Adds the key and the token, and sends the request once.
    private func send(_ request: URLRequest, token: String) async throws -> (body: Data, status: Int) {
        try Task.checkCancellation()
        var request = request
        request.setValue(config.publishableKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        do {
            return try await transport.send(request)
        } catch {
            throw AuthError(transportError: error)
        }
    }
}
