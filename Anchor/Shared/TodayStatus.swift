//
//  TodayStatus.swift
//  Shared (Anchor app and AnchorWidgetExtension)
//

import Foundation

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
                week: week
            )
        }

        return TodayStatus(
            dayType: dayType,
            habits: habits,
            undoName: todayCompletions.last?.habit?.name
        )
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
