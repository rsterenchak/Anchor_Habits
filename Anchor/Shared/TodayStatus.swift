//
//  TodayStatus.swift
//  Shared (Anchor app and AnchorWidgetExtension)
//

import Foundation
import SwiftData

/// One habit due today, as the widget draws it.
nonisolated struct TodayHabit: Equatable, Sendable {
    let id: UUID
    let name: String
    /// The habit's anchor name, or nil when it has none.
    let anchorName: String?
    let isDone: Bool
    /// For a times-per-week habit, the days done this week (today included)
    /// and the weekly target. Nil for other schedules.
    let week: WeekCount?
    /// Due days in a row checked off, or weeks in a row that met the target
    /// for a times-per-week habit. From `HabitStats.streak(for:)`.
    let streak: Int
    /// The share of the last 30 days' due days checked off, from 0 to 1, or
    /// nil when there is no history yet. From
    /// `HabitStats.thirtyDayPercentage(for:)`.
    let thirtyDayPercentage: Double?
    /// "Remind at", as minutes after local midnight. Nil when the habit has
    /// no reminder time, which puts it under "Any time" on the Today screen.
    var reminderMinutes: Int? = nil
    /// The second-chance slot's anchor name, or nil when it has none.
    var secondChanceAnchorName: String? = nil
    /// When the habit's window closes, as minutes after local midnight, or
    /// nil when it has no window.
    var windowEndMinutes: Int? = nil

    /// The streak and 30-day percentage under the habit's name on the routine
    /// medium face: "3-day streak · 60% of last 30 days", "3-week streak"
    /// for a times-per-week habit, or "No streak yet". The percentage is left
    /// off when there is no history.
    var streakLine: String {
        let streakText: String
        if streak == 0 {
            streakText = "No streak yet"
        } else {
            streakText = "\(streak)-\(week == nil ? "day" : "week") streak"
        }
        guard let thirtyDayPercentage else { return streakText }
        return "\(streakText) · \(Int((thirtyDayPercentage * 100).rounded()))% of last 30 days"
    }

    /// The short streak at the right of a free-day row, such as "3d". A
    /// times-per-week habit shows its week count, such as "2/4 wk", instead.
    /// Nil when there is nothing to show.
    var shortStreak: String? {
        if let week { return "\(week.done)/\(week.target) wk" }
        return streak == 0 ? nil : "\(streak)d"
    }

    /// The streak at the right of a Today screen row, such as "3d". A
    /// times-per-week habit shows "2 of 4 wk" instead. Nil when there is
    /// nothing to show.
    var todayStreak: String? {
        if let week { return "\(week.done) of \(week.target) wk" }
        return streak == 0 ? nil : "\(streak)d"
    }

    /// The Today screen group this habit's reminder time falls in.
    var timeOfDay: TimeOfDay { TimeOfDay(minutes: reminderMinutes) }

    /// The line under the name on a Today screen row: the anchor, then
    /// "again <second-chance anchor>" and "Open until <time>" where they
    /// apply, joined by " · ". `formatTime` turns minutes after midnight
    /// into a clock time. Nil when there is nothing to show.
    func anchorLine(formatTime: (Int) -> String = TimeOfDay.clockTime) -> String? {
        var parts: [String] = []
        if let anchorName { parts.append(anchorName) }
        if let secondChanceAnchorName {
            parts.append("again \(secondChanceAnchorName.prefix(1).lowercased())\(secondChanceAnchorName.dropFirst())")
        }
        if let windowEndMinutes { parts.append("Open until \(formatTime(windowEndMinutes))") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// The groups the Today screen sorts rows into, by reminder time.
nonisolated enum TimeOfDay: CaseIterable, Sendable {
    /// Midnight until 5 AM.
    case night
    /// 5 AM until noon.
    case morning
    /// Noon until 5 PM.
    case afternoon
    /// 5 PM onwards.
    case evening
    /// No reminder time.
    case anyTime

    init(minutes: Int?) {
        guard let minutes else { self = .anyTime; return }
        switch minutes {
        case ..<(5 * 60): self = .night
        case ..<(12 * 60): self = .morning
        case ..<(17 * 60): self = .afternoon
        default: self = .evening
        }
    }

    /// Where each group with a time starts on the clock, as minutes after
    /// midnight, in clock order.
    static let clockStarts: [(minutes: Int, timeOfDay: TimeOfDay)] = [
        (0, .night), (5 * 60, .morning), (12 * 60, .afternoon), (17 * 60, .evening),
    ]

    var title: String {
        switch self {
        case .night: "Night"
        case .morning: "Morning"
        case .afternoon: "Afternoon"
        case .evening: "Evening"
        case .anyTime: "Any time"
        }
    }

    /// Minutes after local midnight as a clock time in the current locale,
    /// such as "5:00 PM".
    static func clockTime(_ minutes: Int) -> String {
        let date = Calendar.current.date(
            bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now
        ) ?? .now
        return date.formatted(date: .omitted, time: .shortened)
    }
}

/// Days done this week against a weekly target.
nonisolated struct WeekCount: Equatable, Sendable {
    let done: Int
    let target: Int
}

/// One time-of-day group of rows on the Today screen.
nonisolated struct TodayGroup: Equatable, Sendable {
    let timeOfDay: TimeOfDay
    let habits: [TodayHabit]
}

/// A pause that covers today, as the widget's paused face draws it.
nonisolated struct TodayPause: Equatable, Sendable {
    /// How many live habits the pause covers, whether or not they would
    /// have been due today.
    let habitCount: Int
    /// Whether the pause covers every habit.
    let coversAllHabits: Bool
    /// Why the habits are paused, or nil when no reason was given.
    let reason: PauseReason?
    /// The last paused day, as a `DayKey` string.
    let lastDay: String
}

/// What the widget shows for today.
nonisolated struct TodayStatus: Equatable, Sendable {
    let dayType: DayType
    /// The habits due today, in the order `DaySchedule.dueHabits` returns.
    let habits: [TodayHabit]
    /// The habit name of today's most recent check-off, which undo would
    /// remove. Nil when there is nothing to undo.
    let undoName: String?
    /// Freezes banked in the shared pool, from `HabitStats.bankedFreezes`.
    var bankedFreezes: Int = 0
    /// The pause that covers today, or nil when no pause does.
    var pause: TodayPause? = nil
    /// When the day starts, as minutes after midnight, which orders the
    /// Today screen's groups.
    var dayStartMinutes: Int = 0

    /// Whether the widget shows its paused face: no habit is due today and
    /// a pause covers today.
    var showsPausedFace: Bool { habits.isEmpty && pause != nil }

    var doneCount: Int { habits.filter(\.isDone).count }

    /// Today's habits in the Today screen's groups, in the order the groups
    /// fall in the day from its start, with "Any time" last. With a 7:30 PM
    /// start the day runs Evening, Night, Morning, Afternoon, then Evening
    /// again, so a group that falls at both ends of the day can appear twice:
    /// first with the times after the start, last with the times before it.
    /// Each group keeps the order of `habits`, and empty groups are left out.
    var groups: [TodayGroup] {
        let clock = DayClock(dayStartMinutes: dayStartMinutes)
        // Each stretch of the day as its start in minutes after the day's
        // start, with the group it belongs to; the first starts with the day.
        var stretches = [(start: 0, timeOfDay: TimeOfDay(minutes: clock.dayStartMinutes))]
        stretches += TimeOfDay.clockStarts
            .map { (start: clock.minutesSinceStart(ofClockTime: $0.minutes), timeOfDay: $0.timeOfDay) }
            .filter { $0.start > 0 }
            .sorted { $0.start < $1.start }

        var rows = Array(repeating: [TodayHabit](), count: stretches.count)
        var anyTime: [TodayHabit] = []
        for habit in habits {
            guard let minutes = habit.reminderMinutes else {
                anyTime.append(habit)
                continue
            }
            let sinceStart = clock.minutesSinceStart(ofClockTime: minutes)
            let index = stretches.lastIndex { $0.start <= sinceStart } ?? 0
            rows[index].append(habit)
        }

        var groups = zip(stretches, rows).compactMap { stretch, rows in
            rows.isEmpty ? nil : TodayGroup(timeOfDay: stretch.timeOfDay, habits: rows)
        }
        if !anyTime.isEmpty {
            groups.append(TodayGroup(timeOfDay: .anyTime, habits: anyTime))
        }
        return groups
    }

    /// The freeze count on the Today screen's score card, such as
    /// "2 freezes banked".
    var freezeLine: String {
        "\(bankedFreezes) \(bankedFreezes == 1 ? "freeze" : "freezes") banked"
    }

    /// The first due habit that is not checked off yet.
    var next: TodayHabit? { habits.first { !$0.isDone } }
}

extension AnchorStore {
    /// Today's day type, due habits and undo target, for the day `date` falls in.
    ///
    /// The day type comes from `dayType(on:workDays:)`: that day's
    /// `DayOverride`, otherwise whether it is one of `workDays`.
    func todayStatus(at date: Date = .now, workDays: Set<Int> = WorkDays.current()) throws -> TodayStatus {
        let today = dayClock.dayKey(for: date)
        let dayType = try dayType(on: date, workDays: workDays)
        let todayCompletions = try completions(on: today)
        let weekCompletions = try dayClock.weekDayKeys(of: date).flatMap { try completions(on: $0) }

        let allHabits = try habits()
        let allPauses = try pauses()
        let due = DaySchedule.dueHabits(
            allHabits,
            on: date,
            dayType: dayType,
            weekCompletions: weekCompletions,
            pauses: allPauses,
            clock: dayClock
        )

        let doneToday = Set(todayCompletions.compactMap { $0.habit?.id })
        var weekDays: [UUID: Set<String>] = [:]
        for completion in weekCompletions {
            guard let id = completion.habit?.id else { continue }
            weekDays[id, default: []].insert(completion.day)
        }

        let stats = try habitStats(at: date, workDays: workDays)

        let habits = due.map { habit in
            var week: WeekCount?
            if case .timesPerWeek(let target) = habit.schedule {
                week = WeekCount(done: weekDays[habit.id, default: []].count, target: target)
            }
            return TodayHabit(
                id: habit.id,
                name: habit.name,
                anchorName: habit.anchor?.name,
                isDone: doneToday.contains(habit.id),
                week: week,
                streak: stats.streak(for: habit),
                thirtyDayPercentage: stats.thirtyDayPercentage(for: habit),
                reminderMinutes: habit.reminderMinutes,
                secondChanceAnchorName: habit.secondChanceAnchor?.name,
                windowEndMinutes: habit.windowEndMinutes
            )
        }

        var todayPause: TodayPause?
        if let pause = allPauses.first(where: { $0.contains(today) }) {
            todayPause = TodayPause(
                habitCount: allHabits.filter { pause.covers($0.id, on: today) }.count,
                coversAllHabits: pause.coversAllHabits,
                reason: pause.reason,
                lastDay: pause.lastDay
            )
        }

        return TodayStatus(
            dayType: dayType,
            habits: habits,
            undoName: todayCompletions.last?.habit?.name,
            bankedFreezes: stats.bankedFreezes,
            pause: todayPause,
            dayStartMinutes: dayClock.dayStartMinutes
        )
    }

    /// Streaks, freezes, percentages and heatmaps as of `date`, over every
    /// live habit, not only today's, since they share one freeze pool.
    func habitStats(at date: Date = .now, workDays: Set<Int> = WorkDays.current()) throws -> HabitStats {
        HabitStats(
            habits: try habits(),
            completions: try liveCompletions(),
            pauses: try pauses(),
            date: date,
            clock: dayClock,
            dayType: try dayTypeLookup(workDays: workDays)
        )
    }

    /// Every live completion, for the streaks and percentages.
    func liveCompletions() throws -> [Completion] {
        try context.fetch(FetchDescriptor<Completion>(predicate: #Predicate { $0.deletedAt == nil }))
    }

    /// The day type of any date, as `dayType(on:workDays:)` gives it, with the
    /// day overrides read once up front rather than once per day asked about.
    func dayTypeLookup(workDays: Set<Int>) throws -> (Date) -> DayType {
        let live = try context.fetch(FetchDescriptor<DayOverride>(predicate: #Predicate { $0.deletedAt == nil }))
        var overrides: [String: DayType] = [:]
        for override in live {
            overrides[override.day] = override.dayType
        }
        let clock = dayClock
        return { date in
            DayTypeResolver.dayType(
                on: date,
                override: overrides[clock.dayKey(for: date)],
                workDays: workDays,
                clock: clock
            )
        }
    }
}
