//
//  HabitAnchor.swift
//  Shared (Anchor app and AnchorWidgetExtension)
//
//  Named HabitAnchor, not Anchor, because Anchor is the app's module name and
//  SwiftUI already has an Anchor type.
//

import Foundation
import SwiftData

/// A reusable named moment ("Before shower", "With coffee") that habits attach to.
@Model
nonisolated final class HabitAnchor: SyncedRecord {
    @Attribute(.unique) var id: UUID
    var ownerID: UUID
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?

    var name: String
    /// Habits that tie on `Habit.routineOrder` come in anchor order.
    var sortOrder: Int

    /// Habits whose primary slot is this anchor.
    @Relationship(deleteRule: .nullify, inverse: \Habit.anchor)
    var habits: [Habit] = []

    /// Habits whose second-chance slot is this anchor.
    @Relationship(deleteRule: .nullify, inverse: \Habit.secondChanceAnchor)
    var secondChanceHabits: [Habit] = []

    init(
        name: String,
        sortOrder: Int,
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
        self.sortOrder = sortOrder
    }
}
