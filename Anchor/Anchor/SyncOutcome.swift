//
//  SyncOutcome.swift
//  Anchor
//
//  How a download ended, and how the Account sheet says it.
//

import Foundation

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
