//
//  HabitStats.swift
//  Shared (Anchor app and AnchorWidgetExtension)
//

import Foundation

/// Done against due for one day.
nonisolated struct DailyScore: Equatable, Sendable {
    let done: Int
    let due: Int

    /// `done` over `due`, or nil when nothing was due.
    var fraction: Double? { due == 0 ? nil : Double(done) / Double(due) }
}

/// Streaks, 30-day percentages and daily scores, derived from completion
/// records as of `date`. Nothing here is stored.
///
/// Undone completions are ignored, and several check-offs of one habit on
/// one day count once. A habit's history starts on the earlier of the day it
/// was created and the day of its first completion; days before that are
/// neither due nor missed.
nonisolated struct HabitStats {
    let habits: [Habit]
    let date: Date
    let calendar: Calendar
    /// The day type of the day a date falls on.
    let dayType: (Date) -> DayType

    /// The live completions, for working out which habits are due on a day.
    private let completions: [Completion]
    /// For each habit, the `DayKey` strings of the days it was checked off.
    private let doneDays: [UUID: Set<String>]

    init(
        habits: [Habit],
        completions: [Completion],
        date: Date,
        calendar: Calendar = .current,
        dayType: @escaping (Date) -> DayType
    ) {
        self.habits = habits
        self.date = date
        self.calendar = calendar
        self.dayType = dayType

        let live = completions.filter { $0.deletedAt == nil }
        self.completions = live
        var doneDays: [UUID: Set<String>] = [:]
        for completion in live {
            guard let id = completion.habit?.id else { continue }
            doneDays[id, default: []].insert(completion.day)
        }
        self.doneDays = doneDays
    }

    // MARK: Streak

    /// How many due days in a row `habit` was checked off, back from `date`.
    ///
    /// Today still open does not break the streak. Days the habit is not
    /// scheduled, and free days for a habit that skips them, are passed over
    /// rather than counted as misses.
    ///
    /// A times-per-week habit counts weeks instead: consecutive weeks that met
    /// the target, where the current week counts only once it is met and does
    /// not break the streak before then.
    func streak(for habit: Habit) -> Int {
        if case .timesPerWeek(let target) = habit.schedule {
            return weekStreak(for: habit, target: target)
        }
        let today = calendar.startOfDay(for: date)
        let start = startDay(of: habit)
        var streak = 0
        var day = today
        while day >= start {
            if isDue(habit, on: day) {
                if isDone(habit, on: day) {
                    streak += 1
                } else if day != today {
                    break
                }
            }
            guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = previous
        }
        return streak
    }

    private func weekStreak(for habit: Habit, target: Int) -> Int {
        let start = startDay(of: habit)
        guard var week = calendar.dateInterval(of: .weekOfYear, for: date) else { return 0 }
        var streak = 0
        var isCurrentWeek = true
        while week.end > start {
            if daysDone(habit, in: week) >= target {
                streak += 1
            } else if !isCurrentWeek {
                break
            }
            isCurrentWeek = false
            guard let previous = calendar.date(byAdding: .day, value: -1, to: week.start),
                  let previousWeek = calendar.dateInterval(of: .weekOfYear, for: previous) else { break }
            week = previousWeek
        }
        return streak
    }

    // MARK: 30-day percentage

    /// The share of `habit`'s due days in the 30 days ending on `date` that
    /// were checked off, from 0 to 1. Nil when no day in that span was due.
    ///
    /// Today counts only once it is done, so an open today does not pull the
    /// percentage down. Days before the habit's history starts are left out.
    ///
    /// A times-per-week habit has no fixed due days. Its percentage is the
    /// days done in the span over the target spread across the span
    /// (target × days / 7), capped at 1.
    func thirtyDayPercentage(for habit: Habit) -> Double? {
        let today = calendar.startOfDay(for: date)
        let start = startDay(of: habit)
        let days = (0..<30)
            .compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
            .filter { $0 >= start }

        if case .timesPerWeek(let target) = habit.schedule {
            let expected = Double(target) * Double(days.count) / 7
            guard expected > 0 else { return nil }
            let done = days.filter { isDone(habit, on: $0) }.count
            return min(1, Double(done) / expected)
        }

        var due = 0
        var done = 0
        for day in days where isDue(habit, on: day) {
            if isDone(habit, on: day) {
                due += 1
                done += 1
            } else if day != today {
                due += 1
            }
        }
        return due == 0 ? nil : Double(done) / Double(due)
    }

    // MARK: Daily score

    /// The habits due on the day `day` falls on, and how many of them were
    /// checked off. Which habits are due follows `DaySchedule.dueHabits`, so
    /// for today it matches what the widget shows. Defaults to `date`.
    func dailyScore(on day: Date? = nil) -> DailyScore {
        let day = day ?? date
        let due = DaySchedule.dueHabits(
            habits,
            on: day,
            dayType: dayType(day),
            weekCompletions: completions,
            calendar: calendar
        )
        return DailyScore(done: due.filter { isDone($0, on: day) }.count, due: due.count)
    }

    // MARK: Helpers

    /// Whether a daily or certain-days habit is due on `day`.
    private func isDue(_ habit: Habit, on day: Date) -> Bool {
        !DaySchedule.dueHabits(
            [habit],
            on: day,
            dayType: dayType(day),
            weekCompletions: [],
            calendar: calendar
        ).isEmpty
    }

    private func isDone(_ habit: Habit, on day: Date) -> Bool {
        doneDays[habit.id]?.contains(DayKey.string(for: day, calendar: calendar)) ?? false
    }

    /// The number of distinct days in `week` that `habit` was checked off.
    private func daysDone(_ habit: Habit, in week: DateInterval) -> Int {
        (0..<7)
            .compactMap { calendar.date(byAdding: .day, value: $0, to: week.start) }
            .filter { isDone(habit, on: $0) }
            .count
    }

    /// The start of the day `habit`'s history begins: the earlier of the day
    /// it was created and the day of its first completion.
    private func startDay(of habit: Habit) -> Date {
        let created = calendar.startOfDay(for: habit.createdAt)
        let firstDone = completions
            .filter { $0.habit?.id == habit.id }
            .map { calendar.startOfDay(for: $0.completedAt) }
            .min()
        return min(created, firstDone ?? created)
    }
}
