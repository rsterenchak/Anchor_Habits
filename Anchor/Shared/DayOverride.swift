//
//  DayOverride.swift
//  Shared (Anchor app and AnchorWidgetExtension)
//

import Foundation
import SwiftData

/// Marks one date as a routine day or a free day, overriding the weekday default.
///
/// `AnchorStore` keeps at most one live override per day by updating the
/// existing record instead of adding a second.
@Model
nonisolated final class DayOverride: SyncedRecord {
    @Attribute(.unique) var id: UUID
    var ownerID: UUID
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?

    /// The overridden day, as a `DayKey` string.
    var day: String
    var dayTypeRaw: String

    init(
        day: String,
        dayType: DayType,
        ownerID: UUID,
        id: UUID = UUID(),
        now: Date = .now
    ) {
        self.id = id
        self.ownerID = ownerID
        self.createdAt = now
        self.updatedAt = now
        self.deletedAt = nil
        self.day = day
        self.dayTypeRaw = dayType.rawValue
    }

    var dayType: DayType {
        get { DayType(rawValue: dayTypeRaw) ?? .routine }
        set { dayTypeRaw = newValue.rawValue }
    }
}
