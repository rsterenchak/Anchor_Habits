//
//  SyncLedger.swift
//  Shared (Anchor app and AnchorWidgetExtension)
//
//  Which records the server already has, and the rows it is kept by. Only the
//  app keeps a ledger, in a file of `SyncState`; it is in Shared/ because the
//  rules of a download, which the widget runs too, compare times and settings
//  through it.
//

import Foundation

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
nonisolated extension SyncSkipRow: SyncRecordRow {}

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
    /// record the download retired is left out, so that its deletion is sent,
    /// and so is a pause it shortened.
    mutating func record(_ rows: SyncDownload.Rows, heldIn store: DataExport, plan: SyncDownload.Plan) {
        record(rows.anchors, heldIn: store.anchors.map { ($0.id, $0.updatedAt) }, except: plan.anchors.retired)
        record(rows.habits, heldIn: store.habits.map { ($0.id, $0.updatedAt) }, except: plan.habits.retired)
        record(rows.completions, heldIn: store.completions.map { ($0.id, $0.updatedAt) }, except: plan.completions.retired)
        record(rows.dayOverrides, heldIn: store.dayOverrides.map { ($0.id, $0.updatedAt) }, except: plan.dayOverrides.retired)
        record(
            rows.pauses, heldIn: store.pauses.map { ($0.id, $0.updatedAt) },
            except: plan.pauses.retired.union(plan.pauses.shortened.keys)
        )
        record(rows.skips, heldIn: (store.skips ?? []).map { ($0.id, $0.updatedAt) }, except: plan.skips.retired)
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
