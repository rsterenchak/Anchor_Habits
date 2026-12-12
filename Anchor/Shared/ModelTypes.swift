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
    /// Checked off for yesterday from the Today screen's yesterday card,
    /// after that day had ended.
    case loggedLater
}

/// Whether a day revolves around the routine anchors or not.
nonisolated enum DayType: String, Codable, CaseIterable, Sendable {
    case routine
    case free
}

/// Why habits are paused, as the pause sheet's "Why" chips offer it. Shown
/// inside the app only, never in a notification.
nonisolated enum PauseReason: String, Codable, CaseIterable, Sendable {
    case sick
    case injured
    case travelling
    case other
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
