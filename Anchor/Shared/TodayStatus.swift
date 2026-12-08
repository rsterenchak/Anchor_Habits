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
}

/// Days done this week against a weekly target.
nonisolated struct WeekCount: Equatable, Sendable {
    let done: Int
    let target: Int
}

/// What the widget shows for today.
nonisolated struct TodayStatus: Equatable, Sendable {
    let dayType: DayType
    /// The habits due today, in the order `DaySchedule.dueHabits` returns.
    let habits: [TodayHabit]
    /// The habit name of today's most recent check-off, which undo would
    /// remove. Nil when there is nothing to undo.
    let undoName: String?

    var doneCount: Int { habits.filter(\.isDone).count }

    /// The first due habit that is not checked off yet.
    var next: TodayHabit? { habits.first { !$0.isDone } }
}

extension AnchorStore {
    /// Today's day type, due habits and undo target, for the day `date` falls on.
    ///
    /// The day type comes from `dayType(on:workDays:)`: that day's
    /// `DayOverride`, otherwise whether it is one of `workDays`.
    func todayStatus(at date: Date = .now, workDays: Set<Int> = WorkDays.current()) throws -> TodayStatus {
        let today = DayKey.string(for: date, calendar: calendar)
        let dayType = try dayType(on: date, workDays: workDays)
        let todayCompletions = try completions(on: today)
        let weekCompletions = try weekDayKeys(of: date).flatMap { try completions(on: $0) }

        let due = DaySchedule.dueHabits(
            try habits(),
            on: date,
            dayType: dayType,
            weekCompletions: weekCompletions,
            calendar: calendar
        )

        let doneToday = Set(todayCompletions.compactMap { $0.habit?.id })
        var weekDays: [UUID: Set<String>] = [:]
        for completion in weekCompletions {
            guard let id = completion.habit?.id else { continue }
            weekDays[id, default: []].insert(completion.day)
        }

        // Every habit, not only today's, since they share one freeze pool.
        let stats = HabitStats(
            habits: try habits(),
            completions: try liveCompletions(),
            date: date,
            calendar: calendar,
            dayType: try dayTypeLookup(workDays: workDays)
        )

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
                thirtyDayPercentage: stats.thirtyDayPercentage(for: habit)
            )
        }

        return TodayStatus(
            dayType: dayType,
            habits: habits,
            undoName: todayCompletions.last?.habit?.name
        )
    }

    /// Every live completion, for the streaks and percentages.
    private func liveCompletions() throws -> [Completion] {
        try context.fetch(FetchDescriptor<Completion>(predicate: #Predicate { $0.deletedAt == nil }))
    }

    /// The day type of any date, as `dayType(on:workDays:)` gives it, with the
    /// day overrides read once up front rather than once per day asked about.
    private func dayTypeLookup(workDays: Set<Int>) throws -> (Date) -> DayType {
        let live = try context.fetch(FetchDescriptor<DayOverride>(predicate: #Predicate { $0.deletedAt == nil }))
        var overrides: [String: DayType] = [:]
        for override in live {
            overrides[override.day] = override.dayType
        }
        let calendar = calendar
        return { date in
            DayTypeResolver.dayType(
                on: date,
                override: overrides[DayKey.string(for: date, calendar: calendar)],
                workDays: workDays,
                calendar: calendar
            )
        }
    }

    /// The `DayKey` strings of the seven days in the calendar week containing `date`.
    private func weekDayKeys(of date: Date) -> [String] {
        guard let week = calendar.dateInterval(of: .weekOfYear, for: date) else {
            return [DayKey.string(for: date, calendar: calendar)]
        }
        return (0..<7).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: week.start)
                .map { DayKey.string(for: $0, calendar: calendar) }
        }
    }
}
