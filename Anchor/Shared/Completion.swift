//
//  Completion.swift
//  Shared (Anchor app and AnchorWidgetExtension)
//

import Foundation
import SwiftData

/// One check-off of one habit.
///
/// Undo sets `deletedAt` rather than deleting the row, so a later sync can
/// send the removal to the server.
@Model
nonisolated final class Completion: SyncedRecord {
    @Attribute(.unique) var id: UUID
    var ownerID: UUID
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?

    var habit: Habit?
    /// The moment of the check-off.
    var completedAt: Date
    /// The local day it counts for, as a `DayKey` string.
    var day: String
    var slotRaw: String

    init(
        habit: Habit,
        completedAt: Date,
        day: String,
        slot: CompletionSlot,
        ownerID: UUID,
        id: UUID = UUID(),
        now: Date = .now
    ) {
        self.id = id
        self.ownerID = ownerID
        self.createdAt = now
        self.updatedAt = now
        self.deletedAt = nil
        self.habit = habit
        self.completedAt = completedAt
        self.day = day
        self.slotRaw = slot.rawValue
    }

    var slot: CompletionSlot {
        get { CompletionSlot(rawValue: slotRaw) ?? .primary }
        set { slotRaw = newValue.rawValue }
    }
}
