//
//  SyncDownload.swift
//  Anchor
//
//  The parts of a download that write nothing: the requests that read the
//  account's rows back from the sync server, the pure rules for what a
//  download would do with them, and how the Account sheet says it. Applying
//  the plan to the store does not exist yet.
//
//  `SyncUploader.uploadAndCheck(from:)` runs it, for "Sync now" only.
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

    /// An answer that is not the rows it should be. Carries nothing of it.
    struct UnreadableRows: Error, Equatable {}
}

// MARK: Reading

nonisolated extension SyncDownload {
    /// Reads every row of the account, a page at a time.
    struct Reader {
        /// The most rows in one answer. The project's "Max rows" setting must
        /// not be lower, or the first page would look like the last.
        static let pageSize = 500

        let config: SupabaseConfig
        let userID: UUID
        /// Adds the key and the token, sends, and returns the body of a
        /// 200–299 answer.
        let send: @Sendable (URLRequest) async throws -> Data

        /// Children first, the reverse of the upload's order: the habit a
        /// check-off names was already on the server when `habits` is read.
        func rows() async throws -> Rows {
            var rows = Rows()
            rows.completions = try await records()
            rows.habits = try await records()
            rows.anchors = try await records()
            rows.dayOverrides = try await records()
            rows.pauses = try await records()
            // The settings row has no id; its owner is its key.
            rows.settings = try await table(thenBy: "owner_id").first
            return rows
        }

        /// One record table, each id once. A row uploaded again while the
        /// pages are read can be on two of them; its later version counts.
        private func records<Row: SyncRecordRow>() async throws -> [Row] {
            var kept: [Row] = []
            var places: [UUID: Int] = [:]
            for row: Row in try await table(thenBy: "id") {
                if let place = places[row.id] {
                    if row.updatedAt > kept[place].updatedAt { kept[place] = row }
                } else {
                    places[row.id] = kept.count
                    kept.append(row)
                }
            }
            return kept
        }

        private func table<Row: SyncRow>(thenBy key: String) async throws -> [Row] {
            var rows: [Row] = []
            var offset = 0
            while true {
                let page: [Row] = try await page(at: offset, thenBy: key)
                offset += page.count
                // Row level security already returns only the account's rows.
                rows += page.filter { $0.ownerID == userID }
                if page.count < Self.pageSize { return rows }
            }
        }

        private func page<Row: SyncRow>(at offset: Int, thenBy key: String) async throws -> [Row] {
            let query = "select=*&order=synced_at.asc,\(key).asc&limit=\(Self.pageSize)&offset=\(offset)"
            guard let url = URL(string: "\(config.url)/rest/v1/\(Row.table)?\(query)") else {
                throw AuthError.notConfigured
            }
            var request = URLRequest(url: url)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            return try SyncDownload.decode(try await send(request))
        }
    }

    /// The rows of one answer. One row that does not decode fails them all.
    static func decode<Row: SyncRow>(_ body: Data) throws -> [Row] {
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
    /// What a download would do with the rows of one table.
    struct TablePlan: Equatable, Sendable {
        /// Rows whose record the store does not have, soft-deleted or not.
        var added: Set<UUID> = []
        /// Records that would take every value of their row, `deletedAt`
        /// included, and keep their own `ownerID` and `createdAt`.
        var changed: Set<UUID> = []
        /// Live records that would be soft-deleted, stamped with the time of
        /// the download so that it uploads. One can also be in `added` or
        /// `changed`.
        var retired: Set<UUID> = []
        /// Rows whose record the store has as new or newer.
        var held = 0
        /// Check-offs whose habit is nowhere to be found.
        var skipped = 0
    }

    /// What a download would do, worked out without changing anything.
    struct Plan: Equatable, Sendable {
        var anchors = TablePlan()
        var habits = TablePlan()
        var completions = TablePlan()
        var dayOverrides = TablePlan()
        var pauses = TablePlan()
        /// The account's work days and day start, when the phone would take
        /// them.
        var settings: SyncLedger.Settings?

        private var tables: [TablePlan] { [anchors, habits, completions, dayOverrides, pauses] }
        var totalAdded: Int { tables.reduce(0) { $0 + $1.added.count } }
        var totalChanged: Int { tables.reduce(0) { $0 + $1.changed.count } }
        var totalRetired: Int { tables.reduce(0) { $0 + $1.retired.count } }
        var totalSkipped: Int { tables.reduce(0) { $0 + $1.skipped } }
    }

    /// What downloading `rows` into a store holding `store`'s records would
    /// do. `store` is that store's own export, which also has the phone's work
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
            let phone = SyncLedger.Settings(workDays: store.workDays, dayStartMinutes: store.dayStartMinutes ?? 0)
            if lastSent == nil || (account != lastSent && phone == lastSent) {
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
    /// How a check ended, for the Account sheet.
    enum Check: Equatable, Sendable {
        /// The account's live habits and check-offs, and the plan.
        case planned(habits: Int, checkOffs: Int, plan: Plan)
        case failed(reason: String)

        init(rows: Rows, plan: Plan) {
            self = .planned(
                habits: rows.habits.count { $0.deletedAt == nil },
                checkOffs: rows.completions.count { $0.deletedAt == nil },
                plan: plan
            )
        }

        init(error: Error) {
            self = .failed(
                reason: error is UnreadableRows ? "the server's rows could not be read" : SyncStatus.failureText(for: error)
            )
        }

        /// The sheet's lines, each a paragraph of its own.
        var lines: [String] {
            switch self {
            case let .planned(habits, checkOffs, plan):
                [
                    "On your account: \(count(habits, "habit")) and \(count(checkOffs, "check-off")).",
                    planLine(plan),
                ]
            case let .failed(reason):
                ["Could not check the download: \(reason)"]
            }
        }
    }

    /// "A download would add 14 records, change 2 and remove 1 duplicate on
    /// this phone.", naming only what is not zero, then the settings it would
    /// take and the rows it could not add.
    static func planLine(_ plan: Plan) -> String {
        var parts: [String] = []
        if plan.totalAdded > 0 {
            parts.append("add \(count(plan.totalAdded, "record"))")
        }
        if plan.totalChanged > 0 {
            parts.append("change \(parts.isEmpty ? count(plan.totalChanged, "record") : "\(plan.totalChanged)")")
        }
        if plan.totalRetired > 0 {
            parts.append("remove \(count(plan.totalRetired, "duplicate"))")
        }

        var sentences: [String] = []
        if let last = parts.popLast() {
            let list = parts.isEmpty ? last : "\(parts.joined(separator: ", ")) and \(last)"
            sentences.append("A download would \(list) on this phone.")
            if plan.settings != nil {
                sentences.append("It would also take your account's work days and day start.")
            }
        } else if plan.settings != nil {
            // Not "change nothing": the settings would change.
            sentences.append("A download would take your account's work days and day start.")
        } else {
            sentences.append("A download would change nothing on this phone.")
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
