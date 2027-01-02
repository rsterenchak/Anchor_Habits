//
//  SyncApply.swift
//  Shared (Anchor app and AnchorWidgetExtension)
//
//  Carries a download out: the only sync code that writes to the store, in
//  the app's process and in the widget's. The rules for what to add, change,
//  retire and shorten are in `SyncDownload.plan`.
//

import Foundation
import SwiftData

extension AnchorStore {
    /// Puts the account's `rows` into the store by `SyncDownload.plan`, and
    /// returns the plan.
    ///
    /// - An added row becomes a record with the row's id and dates, owned by
    ///   the phone that made it. Raw values are kept as they are, whether this
    ///   build knows them or not.
    /// - A changed record takes every value of its row, `updatedAt` and
    ///   `deletedAt` included, and keeps its `ownerID` and `createdAt`.
    /// - A retired record is soft-deleted at `now`.
    /// - A shortened pause takes its new last day, and `now` as its
    ///   `updatedAt`.
    ///
    /// Relationships are joined by id to a record in the rows or the store.
    /// No record is ever removed, and none the plan does not name is touched.
    ///
    /// Nothing is awaited, so no other write falls between the plan and the
    /// save. Everything is saved at once at the end; if anything throws, the
    /// context is rolled back and nothing is applied. A plan with nothing to
    /// do saves nothing. The account's settings, when the plan takes them, are
    /// saved to `defaults`. Neither the widget nor the reminders are told; the
    /// caller does that.
    ///
    /// `beforeSave` runs after every record is changed and before the save;
    /// tests throw from it to check the rollback.
    @discardableResult
    func applyDownload(
        _ rows: SyncDownload.Rows,
        lastSent: SyncLedger.Settings?,
        now: Date,
        settings defaults: UserDefaults? = UserDefaults(suiteName: OwnerID.appGroup),
        beforeSave: () throws -> Void = {}
    ) throws -> SyncDownload.Plan {
        let plan = SyncDownload.plan(rows, into: try syncExport(at: now, settings: defaults), lastSent: lastSent)
        if plan.changesRecords {
            do {
                try write(rows, plan, now: now)
                try beforeSave()
                try context.save()
            } catch {
                context.rollback()
                throw error
            }
        }
        if let settings = plan.settings {
            WorkDays.save(Set(settings.workDays), defaults: defaults)
            DayClock.saveDayStart(settings.dayStartMinutes, defaults: defaults)
        }
        return plan
    }

    /// The store's export with the work days and the day start as `defaults`
    /// has them now. This store's own clock can be from before a download or
    /// the user changed the day start, and would send the old one back.
    func syncExport(at now: Date, settings defaults: UserDefaults?) throws -> DataExport {
        var export = try dataExport(at: now, workDays: WorkDays.current(defaults: defaults))
        export.dayStartMinutes = DayClock.storedDayStart(defaults: defaults)
        return export
    }

    // MARK: Records

    /// Makes the changes of `plan` in the context, without saving. Anchors
    /// come first, since habits refer to them, and habits before check-offs and
    /// skips.
    private func write(_ rows: SyncDownload.Rows, _ plan: SyncDownload.Plan, now: Date) throws {
        let anchors = try write(rows.anchors, plan.anchors, now: now) { row in
            HabitAnchor(name: row.name, sortOrder: row.sortOrder, ownerID: row.localOwnerID, id: row.id, now: row.createdAt)
        } update: { (anchor: HabitAnchor, row) in
            anchor.name = row.name
            anchor.sortOrder = row.sortOrder
        }

        let habits = try write(rows.habits, plan.habits, now: now) { row in
            Habit(name: row.name, ownerID: row.localOwnerID, id: row.id, now: row.createdAt)
        } update: { (habit: Habit, row) in
            habit.name = row.name
            habit.why = row.why
            habit.scheduleKindRaw = row.scheduleKind
            habit.weekdays = row.weekdays
            habit.timesPerWeek = row.timesPerWeek
            habit.skipOnFreeDays = row.skipOnFreeDays
            habit.anchor = row.anchorID.flatMap { anchors[$0] }
            habit.reminderMinutes = row.reminderMinutes
            habit.secondChanceAnchor = row.secondChanceAnchorID.flatMap { anchors[$0] }
            habit.secondChanceMinutes = row.secondChanceMinutes
            habit.windowEndMinutes = row.windowEndMinutes
            habit.reminderLevelRaw = row.reminderLevel
            habit.routineOrder = row.routineOrder
            habit.pastRules = row.pastRules
        }

        _ = try write(rows.completions, plan.completions, now: now) { row in
            // The plan skips a check-off whose habit is not known.
            row.habitID.flatMap { habits[$0] }.map { habit in
                Completion(
                    habit: habit, completedAt: row.completedAt, day: row.day, slot: .primary,
                    ownerID: row.localOwnerID, id: row.id, now: row.createdAt
                )
            }
        } update: { (completion: Completion, row) in
            completion.habit = row.habitID.flatMap { habits[$0] }
            completion.completedAt = row.completedAt
            completion.day = row.day
            completion.slotRaw = row.slot
        }

        _ = try write(rows.dayOverrides, plan.dayOverrides, now: now) { row in
            DayOverride(day: row.day, dayType: .routine, ownerID: row.localOwnerID, id: row.id, now: row.createdAt)
        } update: { (override: DayOverride, row) in
            override.day = row.day
            override.dayTypeRaw = row.dayType
        }

        let pauses = try write(rows.pauses, plan.pauses, now: now) { row in
            HabitPause(
                firstDay: row.firstDay, lastDay: row.lastDay, coversAllHabits: row.coversAllHabits,
                ownerID: row.localOwnerID, id: row.id, now: row.createdAt
            )
        } update: { (pause: HabitPause, row) in
            pause.firstDay = row.firstDay
            pause.lastDay = row.lastDay
            pause.reasonRaw = row.reason
            pause.coversAllHabits = row.coversAllHabits
            pause.habitIDs = row.habitIDs
        }
        for (id, lastDay) in plan.pauses.shortened {
            pauses[id]?.lastDay = lastDay
            pauses[id]?.updatedAt = now
        }

        _ = try write(rows.skips, plan.skips, now: now) { row in
            HabitSkip(
                habitID: row.habitID, day: row.day, skippedAt: row.skippedAt,
                ownerID: row.localOwnerID, id: row.id, now: row.createdAt
            )
        } update: { (skip: HabitSkip, row) in
            skip.habitID = row.habitID
            skip.day = row.day
            skip.skippedAt = row.skippedAt
        }
    }

    /// One table's part of `write(_:_:now:)`. `make` gives a new record its
    /// id, owner and creation date, `update` sets the values of its own model.
    /// Returns the model's records by id, the new ones included.
    ///
    /// An id the store holds is never inserted again: `id` is unique, so
    /// SwiftData would replace the record that has it.
    private func write<Row: SyncRecordRow, Model: PersistentModel & SyncedRecord>(
        _ rows: [Row], _ plan: SyncDownload.TablePlan, now: Date, make: (Row) -> Model?, update: (Model, Row) -> Void
    ) throws -> [UUID: Model] {
        var records = Dictionary(try allRecords(Model.self).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for row in rows where plan.added.contains(row.id) || plan.changed.contains(row.id) {
            let record: Model
            if let held = records[row.id] {
                record = held
            } else if let made = make(row) {
                context.insert(made)
                records[row.id] = made
                record = made
            } else {
                continue
            }
            update(record, row)
            record.updatedAt = row.updatedAt
            record.deletedAt = row.deletedAt
        }
        for id in plan.retired {
            records[id]?.deletedAt = now
            records[id]?.updatedAt = now
        }
        return records
    }
}
