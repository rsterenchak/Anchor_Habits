//
//  HabitSkip.swift
//  Shared (Anchor app and AnchorWidgetExtension)
//

import Foundation
import SwiftData

/// One habit skipped for one day with the widget's skip button, so the
/// routine face moves on to the next habit.
///
/// A skip is not a check-off: the habit still counts as missed. It is its own
/// record rather than a `Completion`, because everything that reads
/// completions counts them as done. Taking a skip back sets `deletedAt`.
///
/// Skips stay on the phone they were made on. The sync does not send them.
@Model
nonisolated final class HabitSkip: SyncedRecord {
    @Attribute(.unique) var id: UUID
    var ownerID: UUID
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?

    /// The skipped habit's id. Not a relationship, so `Habit` has no
    /// matching property.
    var habitID: UUID
    /// The day the habit is skipped for, as a `DayKey` string.
    var day: String
    /// The moment of the skip.
    var skippedAt: Date

    init(
        habitID: UUID,
        day: String,
        skippedAt: Date,
        ownerID: UUID,
        id: UUID = UUID(),
        now: Date = .now
    ) {
        self.id = id
        self.ownerID = ownerID
        self.createdAt = now
        self.updatedAt = now
        self.deletedAt = nil
        self.habitID = habitID
        self.day = day
        self.skippedAt = skippedAt
    }
}
