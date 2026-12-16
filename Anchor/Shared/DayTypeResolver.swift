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

    /// The seven weekday numbers in the calendar's week order, so a
    /// Monday-first locale starts on Monday.
    static func weekOrder(calendar: Calendar = .current) -> [Int] {
        (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
    }

    /// The work days in short form, in the calendar's week order: a run of
    /// three or more neighbouring days is a range, such as "Mon–Fri", and
    /// other days are listed, such as "Mon, Wed, Fri". All seven days read
    /// "Every day" and no days read "None".
    static func shortLabel(for workDays: Set<Int>, calendar: Calendar = .current) -> String {
        let ordered = weekOrder(calendar: calendar).filter(workDays.contains)
        if ordered.isEmpty { return "None" }
        if ordered.count == 7 { return "Every day" }
        let positions = Dictionary(uniqueKeysWithValues: weekOrder(calendar: calendar).enumerated().map { ($1, $0) })
        var runs: [[Int]] = []
        for day in ordered {
            if let last = runs.last?.last, positions[last]! + 1 == positions[day]! {
                runs[runs.count - 1].append(day)
            } else {
                runs.append([day])
            }
        }
        let symbols = calendar.shortWeekdaySymbols
        return runs.flatMap { run -> [String] in
            if run.count >= 3 {
                return ["\(symbols[run.first! - 1])–\(symbols[run.last! - 1])"]
            }
            return run.map { symbols[$0 - 1] }
        }
        .joined(separator: ", ")
    }
}

/// Decides whether a day is a routine day or a free day.
nonisolated enum DayTypeResolver {
    /// The type of the day `date` falls in. That day's override wins.
    /// Otherwise a work day is a routine day and any other day is a free day.
    static func dayType(
        on date: Date,
        override: DayType?,
        workDays: Set<Int>,
        clock: DayClock
    ) -> DayType {
        if let override { return override }
        return workDays.contains(clock.weekday(of: date)) ? .routine : .free
    }

    /// `dayType(on:override:workDays:clock:)` with days starting at midnight.
    static func dayType(
        on date: Date,
        override: DayType?,
        workDays: Set<Int>,
        calendar: Calendar = .current
    ) -> DayType {
        dayType(on: date, override: override, workDays: workDays, clock: DayClock(calendar: calendar))
    }
}

extension AnchorStore {
    /// The day type of the day `date` falls in, from that day's
    /// `DayOverride` and the work days.
    func dayType(on date: Date, workDays: Set<Int> = WorkDays.current()) throws -> DayType {
        let override = try dayOverride(for: dayClock.dayKey(for: date))
        return DayTypeResolver.dayType(
            on: date,
            override: override?.dayType,
            workDays: workDays,
            clock: dayClock
        )
    }
}
