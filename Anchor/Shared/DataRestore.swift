//
//  DataRestore.swift
//  Shared (Anchor app and AnchorWidgetExtension)
//
//  Reads an export file back into the store. A restore only adds: it
//  inserts the file's records the store does not hold and never changes or
//  removes a record already there.
//

import Foundation
import SwiftData

/// What a restore of an export file adds to a store, worked out without
/// changing anything.
///
/// A record is held when the store has a record of the same model with its
/// id, soft-deleted or not. A held record is left as it is, whatever the
/// file says about it. Every other record is added, except one that a skip
/// rule turns away:
/// - a completion whose habit is neither in the file nor in the store,
/// - a live completion for a habit and day that already has a live one,
/// - a live day override for a day that already has a live one,
/// - a live pause whose days overlap a live pause,
/// - a skip whose habit is neither in the file nor in the store,
/// - a live skip for a habit and day that already has a live one.
/// The rules compare with the records the store held before the restore.
nonisolated enum DataRestore {
    /// One model's records in the file, by what a restore does with them.
    struct Counts: Equatable, Sendable {
        var added = 0
        var held = 0
        var skipped = 0
    }

    /// What a restore adds, per model. The preview and the restore give the
    /// same summary for the same file and store.
    struct Summary: Equatable, Sendable {
        var anchors = Counts()
        var habits = Counts()
        var completions = Counts()
        var dayOverrides = Counts()
        var pauses = Counts()
        var skips = Counts()
        /// Whether the store held no records of any model, so the restore
        /// also takes the file's work days and day start.
        var takesSettings = false
        /// How many of the added habits are not soft-deleted.
        var liveHabitsAdded = 0
        /// How many of the added completions are not soft-deleted.
        var liveCompletionsAdded = 0

        /// How many records the restore adds, over every model.
        var totalAdded: Int {
            anchors.added + habits.added + completions.added + dayOverrides.added + pauses.added
                + skips.added
        }

        /// How many of the file's records the store already holds.
        var totalHeld: Int {
            anchors.held + habits.held + completions.held + dayOverrides.held + pauses.held + skips.held
        }

        /// How many of the file's records a skip rule turns away.
        var totalSkipped: Int {
            anchors.skipped + habits.skipped + completions.skipped + dayOverrides.skipped + pauses.skipped
                + skips.skipped
        }
    }

    enum RestoreError: LocalizedError, Equatable {
        /// The file was written by a newer version of the app, in a format
        /// this code does not know.
        case newerFormat(found: Int, supported: Int)
        /// The file is not an export file this app wrote.
        case notABackup

        var errorDescription: String? {
            switch self {
            case .newerFormat: "This backup is from a newer version of Anchor. Update the app and try again."
            case .notABackup: "This file is not an Anchor backup."
            }
        }
    }

    // MARK: Reading a file

    /// Reads an export file's bytes. A file that does not decode throws
    /// `newerFormat` when it names a format version above this code's, and
    /// `notABackup` otherwise.
    static func decodeBackup(_ data: Data) throws -> DataExport {
        do {
            return try DataExport.decoded(from: data)
        } catch {
            if let version = try? JSONDecoder().decode(FormatVersion.self, from: data).formatVersion,
               version > DataExport.currentFormatVersion {
                throw RestoreError.newerFormat(found: version, supported: DataExport.currentFormatVersion)
            }
            throw RestoreError.notABackup
        }
    }

    private struct FormatVersion: Decodable {
        var formatVersion: Int
    }

    // MARK: Wording

    /// The confirmation's title: "Backup from Dec 20, 2026", with the day
    /// the file was exported.
    static func backupTitle(exportedAt date: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, calendar: calendar)
        style.timeZone = calendar.timeZone
        return "Backup from \(date.formatted(style))"
    }

    /// The message shown before a restore: what it adds, then, each only
    /// when it applies, the records it leaves as they are, the records it
    /// cannot add and the settings it takes. "Everything in this backup is
    /// already on this phone." when it adds nothing.
    static func confirmationMessage(for summary: Summary) -> String {
        guard summary.totalAdded > 0 else { return "Everything in this backup is already on this phone." }
        var sentences = ["Adds \(addedCounts(summary))."]
        if summary.totalHeld > 0 {
            sentences.append(summary.totalHeld == 1
                ? "1 record already on this phone stays as it is."
                : "\(summary.totalHeld) records already on this phone stay as they are.")
        }
        if summary.totalSkipped > 0 {
            sentences.append("\(count(summary.totalSkipped, "record")) could not be added.")
        }
        if summary.takesSettings {
            sentences.append("Also restores your work days and day start.")
        }
        return sentences.joined(separator: " ")
    }

    /// The message shown after a restore, with the same counts in the past
    /// tense: "Added 5 habits and 212 check-offs."
    static func completedMessage(for summary: Summary) -> String {
        guard summary.totalAdded > 0 else { return "Everything in this backup is already on this phone." }
        var sentences = ["Added \(addedCounts(summary))."]
        if summary.totalHeld > 0 {
            sentences.append(summary.totalHeld == 1
                ? "1 record already on this phone stayed as it was."
                : "\(summary.totalHeld) records already on this phone stayed as they were.")
        }
        if summary.totalSkipped > 0 {
            sentences.append("\(count(summary.totalSkipped, "record")) could not be added.")
        }
        if summary.takesSettings {
            sentences.append("Also restored your work days and day start.")
        }
        return sentences.joined(separator: " ")
    }

    /// "5 habits and 212 check-offs", naming only live records and only the
    /// non-zero counts, or "3 records" when neither is added.
    private static func addedCounts(_ summary: Summary) -> String {
        var parts: [String] = []
        if summary.liveHabitsAdded > 0 {
            parts.append(count(summary.liveHabitsAdded, "habit"))
        }
        if summary.liveCompletionsAdded > 0 {
            parts.append(count(summary.liveCompletionsAdded, "check-off"))
        }
        return parts.isEmpty ? count(summary.totalAdded, "record") : parts.joined(separator: " and ")
    }

    private static func count(_ number: Int, _ noun: String) -> String {
        number == 1 ? "1 \(noun)" : "\(number) \(noun)s"
    }

    /// The summary, with the ids of the records to add.
    struct Plan: Sendable {
        var summary = Summary()
        var anchorIDs: Set<UUID> = []
        var habitIDs: Set<UUID> = []
        var completionIDs: Set<UUID> = []
        var dayOverrideIDs: Set<UUID> = []
        var pauseIDs: Set<UUID> = []
        var skipIDs: Set<UUID> = []
    }

    /// What restoring `file` into a store holding `store`'s records would
    /// do. `store` is that store's own export, so this is pure.
    static func preview(of file: DataExport, into store: DataExport) throws -> Summary {
        try plan(file, into: store).summary
    }

    static func plan(_ file: DataExport, into store: DataExport) throws -> Plan {
        guard file.formatVersion <= DataExport.currentFormatVersion else {
            throw RestoreError.newerFormat(found: file.formatVersion, supported: DataExport.currentFormatVersion)
        }
        var plan = Plan()
        plan.summary.takesSettings = store.anchors.isEmpty && store.habits.isEmpty
            && store.completions.isEmpty && store.dayOverrides.isEmpty && store.pauses.isEmpty
            && (store.skips ?? []).isEmpty

        // Anchors and habits have no skip rule.
        let heldAnchors = Set(store.anchors.map(\.id))
        for record in file.anchors {
            if heldAnchors.contains(record.id) || !plan.anchorIDs.insert(record.id).inserted {
                plan.summary.anchors.held += 1
            } else {
                plan.summary.anchors.added += 1
            }
        }
        let heldHabits = Set(store.habits.map(\.id))
        for record in file.habits {
            if heldHabits.contains(record.id) || !plan.habitIDs.insert(record.id).inserted {
                plan.summary.habits.held += 1
            } else {
                plan.summary.habits.added += 1
                if record.deletedAt == nil { plan.summary.liveHabitsAdded += 1 }
            }
        }

        let knownHabits = heldHabits.union(plan.habitIDs)
        let heldCompletions = Set(store.completions.map(\.id))
        let liveCompletions = Set(store.completions.filter { $0.deletedAt == nil }.compactMap { record in
            record.habitID.map { HabitDay(habitID: $0, day: record.day) }
        })
        for record in file.completions {
            if heldCompletions.contains(record.id) || plan.completionIDs.contains(record.id) {
                plan.summary.completions.held += 1
            } else if let habitID = record.habitID, knownHabits.contains(habitID),
                      record.deletedAt != nil || !liveCompletions.contains(HabitDay(habitID: habitID, day: record.day)) {
                plan.completionIDs.insert(record.id)
                plan.summary.completions.added += 1
                if record.deletedAt == nil { plan.summary.liveCompletionsAdded += 1 }
            } else {
                plan.summary.completions.skipped += 1
            }
        }

        let heldOverrides = Set(store.dayOverrides.map(\.id))
        let liveOverrideDays = Set(store.dayOverrides.filter { $0.deletedAt == nil }.map(\.day))
        for record in file.dayOverrides {
            if heldOverrides.contains(record.id) || plan.dayOverrideIDs.contains(record.id) {
                plan.summary.dayOverrides.held += 1
            } else if record.deletedAt != nil || !liveOverrideDays.contains(record.day) {
                plan.dayOverrideIDs.insert(record.id)
                plan.summary.dayOverrides.added += 1
            } else {
                plan.summary.dayOverrides.skipped += 1
            }
        }

        let heldPauses = Set(store.pauses.map(\.id))
        let livePauses = store.pauses.filter { $0.deletedAt == nil }
        for record in file.pauses {
            if heldPauses.contains(record.id) || plan.pauseIDs.contains(record.id) {
                plan.summary.pauses.held += 1
            } else if record.deletedAt != nil || !livePauses.contains(where: {
                // `DayKey` strings sort in date order.
                $0.firstDay <= record.lastDay && record.firstDay <= $0.lastDay
            }) {
                plan.pauseIDs.insert(record.id)
                plan.summary.pauses.added += 1
            } else {
                plan.summary.pauses.skipped += 1
            }
        }

        let storeSkips = store.skips ?? []
        let heldSkips = Set(storeSkips.map(\.id))
        let liveSkips = Set(storeSkips.filter { $0.deletedAt == nil }.map { HabitDay(habitID: $0.habitID, day: $0.day) })
        for record in file.skips ?? [] {
            if heldSkips.contains(record.id) || plan.skipIDs.contains(record.id) {
                plan.summary.skips.held += 1
            } else if knownHabits.contains(record.habitID),
                      record.deletedAt != nil || !liveSkips.contains(HabitDay(habitID: record.habitID, day: record.day)) {
                plan.skipIDs.insert(record.id)
                plan.summary.skips.added += 1
            } else {
                plan.summary.skips.skipped += 1
            }
        }
        return plan
    }

    private struct HabitDay: Hashable {
        var habitID: UUID
        var day: String
    }
}

extension AnchorStore {
    /// What `restore(_:settings:)` would add from `file`, without changing
    /// anything.
    func restorePreview(of file: DataExport) throws -> DataRestore.Summary {
        try DataRestore.preview(of: file, into: dataExport(workDays: []))
    }

    /// Adds the records of `file` the store does not hold, by the rules of
    /// `DataRestore`, and returns what it added.
    ///
    /// A restored record keeps the file's id, dates and raw values and takes
    /// this store's `ownerID`; relationships are joined by id to records in
    /// the file or already in the store. Everything is saved at once at the
    /// end, and if anything throws the context is rolled back, so a failed
    /// restore adds nothing.
    ///
    /// When the store held no records before, the file's work days and, if
    /// it has one, its day start are saved to `defaults`; otherwise both
    /// settings are left alone. The restore neither reloads the widget nor
    /// refreshes the reminders; the caller does.
    ///
    /// `beforeSave` runs after every record is inserted and before the save;
    /// tests throw from it to check the rollback.
    @discardableResult
    func restore(
        _ file: DataExport,
        settings defaults: UserDefaults? = UserDefaults(suiteName: OwnerID.appGroup),
        beforeSave: () throws -> Void = {}
    ) throws -> DataRestore.Summary {
        let plan = try DataRestore.plan(file, into: dataExport(workDays: []))
        do {
            try insert(file, plan: plan)
            try beforeSave()
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        if plan.summary.takesSettings {
            WorkDays.save(Set(file.workDays), defaults: defaults)
            if let dayStart = file.dayStartMinutes {
                DayClock.saveDayStart(dayStart, defaults: defaults)
            }
        }
        return plan.summary
    }

    /// Inserts the records `plan` adds, each id once, without saving.
    private func insert(_ file: DataExport, plan: DataRestore.Plan) throws {
        var pending = plan
        var anchors = Dictionary(try allRecords(HabitAnchor.self).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for record in file.anchors where pending.anchorIDs.remove(record.id) != nil {
            let anchor = HabitAnchor(name: record.name, sortOrder: record.sortOrder, ownerID: ownerID, id: record.id)
            anchor.createdAt = record.createdAt
            anchor.updatedAt = record.updatedAt
            anchor.deletedAt = record.deletedAt
            context.insert(anchor)
            anchors[record.id] = anchor
        }

        var habits = Dictionary(try allRecords(Habit.self).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for record in file.habits where pending.habitIDs.remove(record.id) != nil {
            let habit = Habit(name: record.name, ownerID: ownerID, id: record.id)
            context.insert(habit)
            habit.why = record.why
            habit.scheduleKindRaw = record.scheduleKindRaw
            habit.weekdays = record.weekdays
            habit.timesPerWeek = record.timesPerWeek
            habit.skipOnFreeDays = record.skipOnFreeDays
            habit.anchor = record.anchorID.flatMap { anchors[$0] }
            habit.reminderMinutes = record.reminderMinutes
            habit.secondChanceAnchor = record.secondChanceAnchorID.flatMap { anchors[$0] }
            habit.secondChanceMinutes = record.secondChanceMinutes
            habit.windowEndMinutes = record.windowEndMinutes
            habit.reminderLevelRaw = record.reminderLevelRaw
            habit.routineOrder = record.routineOrder ?? 0
            habit.pastRules = record.pastRules ?? ""
            habit.createdAt = record.createdAt
            habit.updatedAt = record.updatedAt
            habit.deletedAt = record.deletedAt
            habits[record.id] = habit
        }

        for record in file.completions where pending.completionIDs.remove(record.id) != nil {
            guard let habit = record.habitID.flatMap({ habits[$0] }) else { continue }
            let completion = Completion(
                habit: habit,
                completedAt: record.completedAt,
                day: record.day,
                slot: .primary,
                ownerID: ownerID,
                id: record.id
            )
            context.insert(completion)
            completion.slotRaw = record.slotRaw
            completion.createdAt = record.createdAt
            completion.updatedAt = record.updatedAt
            completion.deletedAt = record.deletedAt
        }

        for record in file.dayOverrides where pending.dayOverrideIDs.remove(record.id) != nil {
            let override = DayOverride(day: record.day, dayType: .routine, ownerID: ownerID, id: record.id)
            context.insert(override)
            override.dayTypeRaw = record.dayTypeRaw
            override.createdAt = record.createdAt
            override.updatedAt = record.updatedAt
            override.deletedAt = record.deletedAt
        }

        for record in file.pauses where pending.pauseIDs.remove(record.id) != nil {
            let pause = HabitPause(
                firstDay: record.firstDay,
                lastDay: record.lastDay,
                coversAllHabits: record.coversAllHabits,
                habitIDs: record.habitIDs,
                ownerID: ownerID,
                id: record.id
            )
            context.insert(pause)
            pause.reasonRaw = record.reasonRaw
            pause.createdAt = record.createdAt
            pause.updatedAt = record.updatedAt
            pause.deletedAt = record.deletedAt
        }

        for record in file.skips ?? [] where pending.skipIDs.remove(record.id) != nil {
            let skip = HabitSkip(
                habitID: record.habitID,
                day: record.day,
                skippedAt: record.skippedAt,
                ownerID: ownerID,
                id: record.id
            )
            context.insert(skip)
            skip.createdAt = record.createdAt
            skip.updatedAt = record.updatedAt
            skip.deletedAt = record.deletedAt
        }
    }
}
