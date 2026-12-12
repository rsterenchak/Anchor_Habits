//
//  HabitPause.swift
//  Shared (Anchor app and AnchorWidgetExtension)
//
//  The pause from docs/mockups/pause-sheet.html: a run of days on which some
//  or all habits are not due.
//

import Foundation
import SwiftData

/// A run of days, from `firstDay` to `lastDay` inclusive, on which the habits
/// it covers are not due. A covered habit gets no reminders on those days,
/// and a paused day neither adds to its streak nor breaks it.
///
/// Every pause has a last day. `AnchorStore` keeps at most one live pause,
/// one whose last day is today or later, by updating it instead of adding a
/// second.
@Model
nonisolated final class HabitPause: SyncedRecord {
    @Attribute(.unique) var id: UUID
    var ownerID: UUID
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?

    /// The first paused day, as a `DayKey` string.
    var firstDay: String
    /// The last paused day, as a `DayKey` string. The covered habits are due
    /// again the day after.
    var lastDay: String
    /// Why the habits are paused. Nil means no reason was given.
    var reasonRaw: String?
    /// When true the pause covers every habit, including ones added during
    /// it, and `habitIDs` is ignored.
    var coversAllHabits: Bool
    /// The habits the pause covers when `coversAllHabits` is false.
    var habitIDs: [UUID]

    init(
        firstDay: String,
        lastDay: String,
        reason: PauseReason? = nil,
        coversAllHabits: Bool,
        habitIDs: [UUID] = [],
        ownerID: UUID,
        id: UUID = UUID(),
        now: Date = .now
    ) {
        self.id = id
        self.ownerID = ownerID
        self.createdAt = now
        self.updatedAt = now
        self.deletedAt = nil
        self.firstDay = firstDay
        self.lastDay = lastDay
        self.reasonRaw = reason?.rawValue
        self.coversAllHabits = coversAllHabits
        self.habitIDs = habitIDs
    }

    var reason: PauseReason? {
        get { reasonRaw.flatMap(PauseReason.init(rawValue:)) }
        set { reasonRaw = newValue?.rawValue }
    }

    /// Whether `day`, a `DayKey` string, falls between the first and last
    /// day. `DayKey` strings sort in date order, so this compares them as
    /// strings.
    func contains(_ day: String) -> Bool {
        firstDay <= day && day <= lastDay
    }

    /// Whether this pause, if not deleted, covers the habit with `habitID`
    /// on `day`.
    func covers(_ habitID: UUID, on day: String) -> Bool {
        deletedAt == nil && contains(day) && (coversAllHabits || habitIDs.contains(habitID))
    }
}
