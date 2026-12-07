//
//  Habit.swift
//  Shared (Anchor app and AnchorWidgetExtension)
//

import Foundation
import SwiftData

/// Something to do, attached to an anchor, done or not done.
///
/// Streaks, percentages and other stats are derived from `completions`; none
/// are stored here.
@Model
nonisolated final class Habit: SyncedRecord {
    @Attribute(.unique) var id: UUID
    var ownerID: UUID
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?

    var name: String

    // Schedule, stored flat. Use `schedule` to read or write it as one value.
    var scheduleKindRaw: String
    /// `Calendar` weekday numbers (1 = Sunday ... 7 = Saturday) for "Certain days".
    var weekdays: [Int]
    /// Weekly target for "Times a week".
    var timesPerWeek: Int?

    /// When on, a free day neither shows the habit nor counts against it.
    var skipOnFreeDays: Bool

    /// The moment this habit attaches to.
    var anchor: HabitAnchor?
    /// "Remind at", as minutes after local midnight.
    var reminderMinutes: Int?

    /// The second-chance slot's anchor.
    var secondChanceAnchor: HabitAnchor?
    /// The second-chance slot's time, as minutes after local midnight. Nil means no second chance.
    var secondChanceMinutes: Int?

    /// When the habit's time window closes, as minutes after local midnight. Nil means no window.
    var windowEndMinutes: Int?

    var reminderLevelRaw: String

    @Relationship(deleteRule: .cascade, inverse: \Completion.habit)
    var completions: [Completion] = []

    init(
        name: String,
        schedule: HabitSchedule = .daily,
        skipOnFreeDays: Bool = false,
        anchor: HabitAnchor? = nil,
        reminderMinutes: Int? = nil,
        secondChanceAnchor: HabitAnchor? = nil,
        secondChanceMinutes: Int? = nil,
        windowEndMinutes: Int? = nil,
        reminderLevel: ReminderLevel = .gentle,
        ownerID: UUID,
        id: UUID = UUID(),
        now: Date = .now
    ) {
        self.id = id
        self.ownerID = ownerID
        self.createdAt = now
        self.updatedAt = now
        self.deletedAt = nil
        self.name = name
        self.scheduleKindRaw = ScheduleKind.daily.rawValue
        self.weekdays = []
        self.timesPerWeek = nil
        self.skipOnFreeDays = skipOnFreeDays
        self.anchor = anchor
        self.reminderMinutes = reminderMinutes
        self.secondChanceAnchor = secondChanceAnchor
        self.secondChanceMinutes = secondChanceMinutes
        self.windowEndMinutes = windowEndMinutes
        self.reminderLevelRaw = reminderLevel.rawValue
        self.schedule = schedule
    }

    var schedule: HabitSchedule {
        get {
            switch ScheduleKind(rawValue: scheduleKindRaw) ?? .daily {
            case .daily: .daily
            case .weekdays: .weekdays(Set(weekdays))
            case .timesPerWeek: .timesPerWeek(timesPerWeek ?? 1)
            }
        }
        set {
            switch newValue {
            case .daily:
                scheduleKindRaw = ScheduleKind.daily.rawValue
                weekdays = []
                timesPerWeek = nil
            case .weekdays(let days):
                scheduleKindRaw = ScheduleKind.weekdays.rawValue
                weekdays = days.sorted()
                timesPerWeek = nil
            case .timesPerWeek(let count):
                scheduleKindRaw = ScheduleKind.timesPerWeek.rawValue
                weekdays = []
                timesPerWeek = count
            }
        }
    }

    var reminderLevel: ReminderLevel {
        get { ReminderLevel(rawValue: reminderLevelRaw) ?? .gentle }
        set { reminderLevelRaw = newValue.rawValue }
    }
}
