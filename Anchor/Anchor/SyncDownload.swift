//
//  SyncDownload.swift
//  Anchor
//
//  The parts of a download that write nothing: the requests that read the
//  account's rows back from the sync server, the pure rules for what a
//  download does with them, and how the Account sheet says it.
//  `AnchorStore.applyDownload` in SyncApply.swift carries the plan out, and
//  `SyncUploader` runs it all.
//

import Foundation

nonisolated enum SyncDownload {
    /// The signed-in account's rows, soft-deleted ones included.
    struct Rows: Equatable, Sendable {
        var anchors: [SyncAnchorRow] = []
        var habits: [SyncHabitRow] = []
        var completions: [SyncCompletionRow] = []
        var dayOverrides: [SyncDayOverrideRow] = []
        var pauses: [SyncPauseRow] = []
        /// Nil until the account's first settings are uploaded.
        var settings: SyncSettingsRow?
    }

    /// What one read of the server found.
    struct Reading: Equatable, Sendable {
        var rows = Rows()
        /// Per table, the newest `synced_at` read, as the server wrote it. A
        /// table whose answer was empty has none.
        var cursors: [String: String] = [:]
    }

    /// An answer that is not the rows it should be. Carries nothing of it.
    struct UnreadableRows: Error, Equatable {}

    /// The store could not be read or written, so nothing was applied.
    struct NotSaved: Error, Equatable {}
}

// MARK: Reading

nonisolated extension SyncDownload {
    /// Reads the account's rows, newest first, a page at a time.
    ///
    /// A row only ever moves to the newest end, when it is uploaded again. So
    /// one that moves while the pages are read is read twice or left for the
    /// next sync, and never pushes another row past the reader.
    struct Reader {
        /// The most rows in one answer. The project's "Max rows" setting must
        /// not be lower, or the first page would look like the last.
        static let pageSize = 500
        /// How far before a cursor a read begins. The server stamps
        /// `synced_at` with the time a row's upload began, so a row saved just
        /// after a read can carry a time just before that read's cursor.
        static let overlap: TimeInterval = 60

        let config: SupabaseConfig
        let userID: UUID
        /// Per table, the `synced_at` to read from. A table without one is
        /// read whole.
        var cursors: [String: String] = [:]
        /// Adds the key and the token, sends, and returns the body of a
        /// 200–299 answer.
        let send: @Sendable (URLRequest) async throws -> Data

        /// Children first, the reverse of the upload's order: the habit a
        /// check-off names was already on the server when `habits` is read.
        func read() async throws -> Reading {
            var reading = Reading()
            reading.rows.completions = try await records(&reading.cursors)
            reading.rows.habits = try await records(&reading.cursors)
            reading.rows.anchors = try await records(&reading.cursors)
            reading.rows.dayOverrides = try await records(&reading.cursors)
            reading.rows.pauses = try await records(&reading.cursors)
            // The settings row has no id; its owner is its key.
            reading.rows.settings = try await table(thenBy: "owner_id", &reading.cursors).first
            return reading
        }

        /// One record table, each id once. A row uploaded again while the
        /// pages are read can be on two of them; its later version counts.
        private func records<Row: SyncRecordRow>(_ newest: inout [String: String]) async throws -> [Row] {
            var kept: [Row] = []
            var places: [UUID: Int] = [:]
            for row: Row in try await table(thenBy: "id", &newest) {
                if let place = places[row.id] {
                    if row.updatedAt > kept[place].updatedAt { kept[place] = row }
                } else {
                    places[row.id] = kept.count
                    kept.append(row)
                }
            }
            return kept
        }

        /// One table's rows. Sets its cursor in `newest` to the `synced_at` of
        /// the first row of the first page.
        private func table<Row: SyncRow>(thenBy key: String, _ newest: inout [String: String]) async throws -> [Row] {
            var rows: [Row] = []
            var offset = 0
            while true {
                let page: [StampedRow<Row>] = try await page(at: offset, thenBy: key)
                if offset == 0, let first = page.first { newest[Row.table] = first.syncedAt }
                offset += page.count
                // Row level security already returns only the account's rows.
                rows += page.map(\.row).filter { $0.ownerID == userID }
                if page.count < Self.pageSize { return rows }
            }
        }

        private func page<Row: SyncRow>(at offset: Int, thenBy key: String) async throws -> [StampedRow<Row>] {
            let filter = cursors[Row.table].flatMap(Self.start(before:)).map { "&synced_at=gte.\($0)" } ?? ""
            let query = "select=*\(filter)&order=synced_at.desc,\(key).desc&limit=\(Self.pageSize)&offset=\(offset)"
            guard let url = URL(string: "\(config.url)/rest/v1/\(Row.table)?\(query)") else {
                throw AuthError.notConfigured
            }
            var request = URLRequest(url: url)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            return try SyncDownload.decode(try await send(request))
        }

        /// The time a read begins for a table with this cursor, in UTC with
        /// milliseconds and a "Z", which needs no percent-encoding. Nil for a
        /// cursor that is no time, which reads the table whole.
        static func start(before cursor: String) -> String? {
            SyncDownload.date(from: cursor).map { date in
                let formatter = ISO8601DateFormatter()
                formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                return formatter.string(from: date.addingTimeInterval(-overlap))
            }
        }
    }

    /// A row with the `synced_at` the server stamped it with.
    private struct StampedRow<Row: SyncRow>: Decodable {
        let row: Row
        let syncedAt: String

        private enum CodingKeys: String, CodingKey {
            case syncedAt = "synced_at"
        }

        init(from decoder: Decoder) throws {
            row = try Row(from: decoder)
            syncedAt = try decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .syncedAt)
            guard SyncDownload.date(from: syncedAt) != nil else { throw UnreadableRows() }
        }
    }

    /// The rows of one answer. One row that does not decode fails them all.
    static func decode<Row: Decodable>(_ body: Data) throws -> [Row] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            guard let date = date(from: try decoder.singleValueContainer().decode(String.self)) else {
                throw UnreadableRows()
            }
            return date
        }
        do {
            return try decoder.decode([Row].self, from: body)
        } catch {
            // The decoder's own error can quote the answer.
            throw UnreadableRows()
        }
    }

    // MARK: Times

    /// A time as the server writes it, such as "2026-12-25T09:26:12.5+00:00":
    /// no fraction or one to nine digits of it, then "Z" or an offset. Nil
    /// for any other text.
    static func date(from text: String) -> Date? {
        var rest = Substring(text)

        func take(_ character: Character) -> Bool {
            guard rest.first == character else { return false }
            rest.removeFirst()
            return true
        }
        func digits(_ count: ClosedRange<Int>) -> Substring? {
            let found = rest.prefix { ("0"..."9").contains($0) }
            guard count.contains(found.count) else { return nil }
            rest = rest.dropFirst(found.count)
            return found
        }
        func number(_ count: Int) -> Int? {
            digits(count...count).flatMap { Int($0) }
        }

        guard let year = number(4), take("-"), let month = number(2), take("-"), let day = number(2), take("T"),
              let hour = number(2), take(":"), let minute = number(2), take(":"), let second = number(2)
        else { return nil }
        let parts = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
        guard parts.isValidDate(in: utc), let whole = utc.date(from: parts) else { return nil }

        var fraction = 0.0
        if take(".") {
            guard let found = digits(1...9), let value = Double("0.\(found)") else { return nil }
            fraction = value
        }

        var offset = 0
        if !take("Z") {
            let sign = take("+") ? 1 : take("-") ? -1 : 0
            guard sign != 0, let hours = number(2), take(":"), let minutes = number(2), hours < 24, minutes < 60
            else { return nil }
            offset = sign * (hours * 60 + minutes) * 60
        }
        guard rest.isEmpty else { return nil }
        return Date(timeIntervalSince1970: whole.timeIntervalSince1970 - Double(offset) + fraction)
    }

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()
}

// MARK: Deciding

nonisolated extension SyncDownload {
    /// What a download does with the rows of one table.
    struct TablePlan: Equatable, Sendable {
        /// Rows whose record the store does not have, soft-deleted or not.
        var added: Set<UUID> = []
        /// Records that take every value of their row, `deletedAt` included,
        /// and keep their own `ownerID` and `createdAt`.
        var changed: Set<UUID> = []
        /// Live records that are soft-deleted, stamped with the time of
        /// the download so that it uploads. One can also be in `added` or
        /// `changed`.
        var retired: Set<UUID> = []
        /// Rows whose record the store has as new or newer.
        var held = 0
        /// Check-offs whose habit is nowhere to be found.
        var skipped = 0
    }

    /// What a download does, worked out without changing anything.
    struct Plan: Equatable, Sendable {
        var anchors = TablePlan()
        var habits = TablePlan()
        var completions = TablePlan()
        var dayOverrides = TablePlan()
        var pauses = TablePlan()
        /// The account's work days and day start, when the phone takes them.
        var settings: SyncLedger.Settings?

        private var tables: [TablePlan] { [anchors, habits, completions, dayOverrides, pauses] }
        var totalAdded: Int { tables.reduce(0) { $0 + $1.added.count } }
        var totalChanged: Int { tables.reduce(0) { $0 + $1.changed.count } }
        var totalRetired: Int { tables.reduce(0) { $0 + $1.retired.count } }
        var totalSkipped: Int { tables.reduce(0) { $0 + $1.skipped } }
        var changesRecords: Bool { totalAdded + totalChanged + totalRetired > 0 }
        /// Whether carrying the plan out changes anything on the phone.
        var changesAnything: Bool { changesRecords || settings != nil }
    }

    /// What downloading `rows` into a store holding `store`'s records does.
    /// `store` is that store's own export, which also has the phone's work
    /// days and day start. `lastSent` is the settings the ledger says this
    /// phone last sent.
    ///
    /// Two phones can each make a record of which one phone keeps only one:
    /// the same habit checked off on both, say. So the plan also retires all
    /// but one, over what the store would hold afterwards, and by rules that
    /// choose the same record on both phones.
    static func plan(
        _ rows: Rows, into store: DataExport, lastSent: SyncLedger.Settings?, calendar: Calendar = .current
    ) -> Plan {
        var plan = Plan()
        plan.anchors = compare(rows.anchors, with: store.anchors.map { ($0.id, $0.updatedAt) })
        plan.habits = compare(rows.habits, with: store.habits.map { ($0.id, $0.updatedAt) })
        plan.dayOverrides = compare(rows.dayOverrides, with: store.dayOverrides.map { ($0.id, $0.updatedAt) })
        plan.pauses = compare(rows.pauses, with: store.pauses.map { ($0.id, $0.updatedAt) })

        let knownHabits = Set(store.habits.map(\.id)).union(rows.habits.map(\.id))
        plan.completions = compare(rows.completions, with: store.completions.map { ($0.id, $0.updatedAt) }) { row in
            row.habitID.map(knownHabits.contains) ?? false
        }

        plan.completions.retired = duplicateCompletions(
            merged(rows.completions, over: store.completions.map { SyncCompletionRow($0, accountID: $0.ownerID) }, plan.completions)
        )
        plan.dayOverrides.retired = duplicateDayOverrides(
            merged(rows.dayOverrides, over: store.dayOverrides.map { SyncDayOverrideRow($0, accountID: $0.ownerID) }, plan.dayOverrides)
        )
        let clock = DayClock(calendar: calendar, dayStartMinutes: store.dayStartMinutes ?? 0)
        plan.pauses.retired = overlappingPauses(
            merged(rows.pauses, over: store.pauses.map { SyncPauseRow($0, accountID: $0.ownerID) }, plan.pauses),
            today: clock.dayKey(for: store.exportedAt)
        )

        if let row = rows.settings {
            let account = SyncLedger.Settings(workDays: row.workDays, dayStartMinutes: row.dayStartMinutes)
            let phone = SyncLedger.Settings(store)
            if account != phone, lastSent == nil || phone == lastSent {
                plan.settings = account
            }
        }
        return plan
    }

    /// Sorts one table's rows into added, changed, held and skipped, by the
    /// ids and `updatedAt` of the store's records. `canApply` turns away a row
    /// that would otherwise be added or changed.
    private static func compare<Row: SyncRecordRow>(
        _ rows: [Row],
        with records: [(id: UUID, updatedAt: Date)],
        canApply: (Row) -> Bool = { _ in true }
    ) -> TablePlan {
        let held = Dictionary(records.map { ($0.id, $0.updatedAt) }, uniquingKeysWith: max)
        var plan = TablePlan()
        for row in rows {
            let heldAt = held[row.id]
            if let heldAt, SyncLedger.milliseconds(row.updatedAt) <= SyncLedger.milliseconds(heldAt) {
                plan.held += 1
            } else if !canApply(row) {
                plan.skipped += 1
            } else if heldAt == nil {
                plan.added.insert(row.id)
            } else {
                plan.changed.insert(row.id)
            }
        }
        return plan
    }

    /// The live records the store would hold after the adds and changes of
    /// `plan`.
    private static func merged<Row: SyncRecordRow>(_ rows: [Row], over records: [Row], _ plan: TablePlan) -> [Row] {
        let taken = plan.added.union(plan.changed)
        return (records.filter { !taken.contains($0.id) } + rows.filter { taken.contains($0.id) })
            .filter { $0.deletedAt == nil }
    }

    // MARK: One live record

    /// Of the check-offs of one habit on one day, all but the earliest.
    private static func duplicateCompletions(_ live: [SyncCompletionRow]) -> Set<UUID> {
        struct HabitDay: Hashable {
            var habitID: UUID
            var day: String
        }
        var seen: Set<HabitDay> = []
        return Set(live.sorted { first($0, $1, by: \.completedAt, <) }.filter { row in
            guard let habitID = row.habitID else { return false }
            return !seen.insert(HabitDay(habitID: habitID, day: row.day)).inserted
        }.map(\.id))
    }

    /// Of the overrides of one day, all but the one updated last.
    private static func duplicateDayOverrides(_ live: [SyncDayOverrideRow]) -> Set<UUID> {
        var seen: Set<String> = []
        return Set(live.sorted { first($0, $1, by: \.updatedAt, >) }.filter { !seen.insert($0.day).inserted }.map(\.id))
    }

    /// Of pauses whose days overlap, all but the one updated last. A pause
    /// that overlaps only a retired one stays.
    ///
    /// Only pauses whose last day is `today` or later count, the ones the
    /// store keeps one of. One phone can start a pause on the last day of a
    /// pause that has ended, and then both are right.
    private static func overlappingPauses(_ live: [SyncPauseRow], today: String) -> Set<UUID> {
        // `DayKey` strings sort in date order.
        let notEnded = live.filter { $0.lastDay >= today }
        var staying: [SyncPauseRow] = []
        var retired: Set<UUID> = []
        for row in notEnded.sorted(by: { first($0, $1, by: \.updatedAt, >) }) {
            if staying.contains(where: { $0.firstDay <= row.lastDay && row.firstDay <= $0.lastDay }) {
                retired.insert(row.id)
            } else {
                staying.append(row)
            }
        }
        return retired
    }

    /// Whether `a` sorts before `b`. In milliseconds, because the other phone
    /// has this phone's times only to that precision; a tie goes to the lower
    /// id.
    private static func first<Row: SyncRecordRow>(
        _ a: Row, _ b: Row, by time: KeyPath<Row, Date>, _ order: (Int64, Int64) -> Bool
    ) -> Bool {
        let (timeA, timeB) = (SyncLedger.milliseconds(a[keyPath: time]), SyncLedger.milliseconds(b[keyPath: time]))
        return timeA == timeB ? a.id.uuidString < b.id.uuidString : order(timeA, timeB)
    }
}

// MARK: Showing

nonisolated extension SyncDownload {
    /// How the download of a "Sync now" ended, for the Account sheet.
    enum Outcome: Equatable, Sendable {
        /// The account's live habits and check-offs, and what was applied.
        case applied(habits: Int, checkOffs: Int, plan: Plan)
        case failed(reason: String)

        /// `rows` is every row of the account, and `uploaded` the store's
        /// export if the upload after the download sent all of it.
        init(rows: Rows, plan: Plan, uploaded: DataExport?) {
            self = .applied(
                habits: SyncDownload.liveCount(rows.habits, uploaded?.habits.map { ($0.id, $0.deletedAt) }),
                checkOffs: SyncDownload.liveCount(rows.completions, uploaded?.completions.map { ($0.id, $0.deletedAt) }),
                plan: plan
            )
        }

        init(error: Error) {
            self = .failed(reason: SyncStatus.failureText(for: error))
        }

        /// The sheet's lines, each a paragraph of its own.
        var lines: [String] {
            switch self {
            case let .applied(habits, checkOffs, plan):
                [
                    "On your account: \(count(habits, "habit")) and \(count(checkOffs, "check-off")).",
                    planLine(plan),
                ]
            case let .failed(reason):
                ["Could not download: \(reason)"]
            }
        }
    }

    /// How many of the account's records are not deleted: the rows read, with
    /// what was uploaded since in their place.
    private static func liveCount<Row: SyncRecordRow>(_ rows: [Row], _ uploaded: [(id: UUID, deletedAt: Date?)]?) -> Int {
        var isLive = Dictionary(rows.map { ($0.id, $0.deletedAt == nil) }, uniquingKeysWith: { first, _ in first })
        for record in uploaded ?? [] { isLive[record.id] = record.deletedAt == nil }
        return isLive.values.count { $0 }
    }

    /// "The download added 14 records, changed 2 and removed 1 duplicate on
    /// this phone.", naming only what is not zero, then the settings it took
    /// and the rows it could not add.
    static func planLine(_ plan: Plan) -> String {
        var parts: [String] = []
        if plan.totalAdded > 0 {
            parts.append("added \(count(plan.totalAdded, "record"))")
        }
        if plan.totalChanged > 0 {
            parts.append("changed \(parts.isEmpty ? count(plan.totalChanged, "record") : "\(plan.totalChanged)")")
        }
        if plan.totalRetired > 0 {
            parts.append("removed \(count(plan.totalRetired, "duplicate"))")
        }

        var sentences: [String] = []
        if let last = parts.popLast() {
            let list = parts.isEmpty ? last : "\(parts.joined(separator: ", ")) and \(last)"
            sentences.append("The download \(list) on this phone.")
            if plan.settings != nil {
                sentences.append("It also took your account's work days and day start.")
            }
        } else if plan.settings != nil {
            // Not "changed nothing": the settings changed.
            sentences.append("The download took your account's work days and day start.")
        } else {
            sentences.append("The download changed nothing on this phone.")
        }
        if plan.totalSkipped > 0 {
            sentences.append("\(count(plan.totalSkipped, "row")) could not be added.")
        }
        return sentences.joined(separator: " ")
    }

    private static func count(_ number: Int, _ noun: String) -> String {
        number == 1 ? "1 \(noun)" : "\(number) \(noun)s"
    }
}
