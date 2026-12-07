//
//  ModelTypes.swift
//  Shared (Anchor app and AnchorWidgetExtension)
//
//  Value types the SwiftData models store as raw values.
//

import Foundation

/// Which of the three schedule shapes a habit uses.
nonisolated enum ScheduleKind: String, Codable, CaseIterable, Sendable {
    case daily
    case weekdays
    case timesPerWeek
}

/// A habit's schedule, assembled from the flat fields `Habit` stores.
nonisolated enum HabitSchedule: Equatable, Sendable {
    /// Every day.
    case daily
    /// Only on these weekdays, as `Calendar` weekday numbers (1 = Sunday ... 7 = Saturday).
    case weekdays(Set<Int>)
    /// A target count per week, on any days.
    case timesPerWeek(Int)
}

/// How hard reminders push for a habit.
nonisolated enum ReminderLevel: String, Codable, CaseIterable, Sendable {
    /// No reminders, just a place to check it off.
    case logOnly
    /// One nudge at the anchor.
    case gentle
    /// A nudge, a follow-up, and a last call.
    case persistent
}

/// The slot a check-off landed in.
nonisolated enum CompletionSlot: String, Codable, CaseIterable, Sendable {
    case primary
    case secondChance
    case window
    case freeDay
}

/// Whether a day revolves around the routine anchors or not.
nonisolated enum DayType: String, Codable, CaseIterable, Sendable {
    case routine
    case free
}

/// How many habits are checked off on a day, out of how many there are.
nonisolated struct DayProgress: Equatable, Sendable {
    let done: Int
    let total: Int
}

/// A habit's identity and name, without the stored record.
nonisolated struct HabitSummary: Equatable, Sendable {
    let id: UUID
    let name: String
}

/// What the widget shows for a day.
nonisolated struct DayStatus: Equatable, Sendable {
    let progress: DayProgress
    /// The first habit in list order that is not checked off. Nil when every
    /// habit is checked off, or there are no habits.
    let nextHabit: HabitSummary?
    /// Whether the day has a check-off that undo could step back over.
    let canUndo: Bool
}

/// Fields every stored record carries so it can sync later without restructuring.
nonisolated protocol SyncedRecord: AnyObject {
    var id: UUID { get }
    var ownerID: UUID { get }
    var createdAt: Date { get }
    var updatedAt: Date { get set }
    /// Set instead of deleting the row, so a later sync can propagate the removal.
    var deletedAt: Date? { get set }
}
