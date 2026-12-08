//
//  DayTypeResolver.swift
//  Shared (Anchor app and AnchorWidgetExtension)
//

import Foundation

/// The weekdays that are work days, kept in the App Group's UserDefaults so
/// the app and the widget read the same setting.
///
/// Weekdays are `Calendar` weekday numbers (1 = Sunday ... 7 = Saturday).
/// Until a set is saved, the work days are Monday through Friday.
nonisolated enum WorkDays {
    private static let key = "workDays"

    /// Monday through Friday.
    static let standard: Set<Int> = [2, 3, 4, 5, 6]

    static func current(defaults: UserDefaults? = UserDefaults(suiteName: OwnerID.appGroup)) -> Set<Int> {
        let defaults = defaults ?? .standard
        guard let stored = defaults.array(forKey: key) as? [Int] else { return standard }
        return Set(stored.filter { (1...7).contains($0) })
    }

    static func save(_ workDays: Set<Int>, defaults: UserDefaults? = UserDefaults(suiteName: OwnerID.appGroup)) {
        let defaults = defaults ?? .standard
        defaults.set(workDays.sorted(), forKey: key)
    }
}

/// Decides whether a date is a routine day or a free day.
nonisolated enum DayTypeResolver {
    /// That day's override wins. Otherwise a work day is a routine day and
    /// any other day is a free day.
    static func dayType(
        on date: Date,
        override: DayType?,
        workDays: Set<Int>,
        calendar: Calendar = .current
    ) -> DayType {
        if let override { return override }
        return workDays.contains(calendar.component(.weekday, from: date)) ? .routine : .free
    }
}

extension AnchorStore {
    /// The day type of the day `date` falls on, from that day's
    /// `DayOverride` and the work days.
    func dayType(on date: Date, workDays: Set<Int> = WorkDays.current()) throws -> DayType {
        let override = try dayOverride(for: DayKey.string(for: date, calendar: calendar))
        return DayTypeResolver.dayType(
            on: date,
            override: override?.dayType,
            workDays: workDays,
            calendar: calendar
        )
    }
}
