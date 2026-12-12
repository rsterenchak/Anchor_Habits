//
//  DaySchedule.swift
//  Shared (Anchor app and AnchorWidgetExtension)
//

import Foundation

/// Decides which habits are due on a day.
nonisolated enum DaySchedule {
    /// The habits due on `date`, in anchor order.
    ///
    /// - Every-day habits are always due.
    /// - Certain-days habits are due on their weekdays.
    /// - Times-per-week habits are due until the week's target is met. A
    ///   check-off on `date` itself does not count toward that, so a habit
    ///   that meets its target today stays due today and shows as done.
    /// - A habit with `skipOnFreeDays` is not due on a free day.
    /// - A habit is not due on a day inside one of `pauses` that covers it,
    ///   unless it has a live check-off in `weekCompletions` on that day, in
    ///   which case it is due and counts as done as usual.
    ///
    /// `weekCompletions` are the completions of the week `date` falls in.
    /// Undone completions and any outside that week are ignored, and several
    /// check-offs of one habit on one day count once. Pass `date`'s own
    /// completions too, or a paused habit checked off that day is left out.
    /// `pauses` may hold any pauses; deleted ones are ignored.
    ///
    /// Habits are ordered by their anchor's `sortOrder`. Habits with no anchor
    /// come last. Habits that tie keep the order they were given in.
    static func dueHabits(
        _ habits: [Habit],
        on date: Date,
        dayType: DayType,
        weekCompletions: [Completion],
        pauses: [HabitPause],
        calendar: Calendar = .current
    ) -> [Habit] {
        let today = DayKey.string(for: date, calendar: calendar)
        let weekday = calendar.component(.weekday, from: date)
        let weekDays = dayKeys(inWeekOf: date, calendar: calendar)

        // For each habit, the earlier days of this week it was checked off.
        var doneDays: [UUID: Set<String>] = [:]
        // The habits checked off on `date` itself.
        var doneToday: Set<UUID> = []
        for completion in weekCompletions where completion.deletedAt == nil {
            guard let habitID = completion.habit?.id else { continue }
            if completion.day == today {
                doneToday.insert(habitID)
            } else if weekDays.contains(completion.day) {
                doneDays[habitID, default: []].insert(completion.day)
            }
        }
        let todayPauses = pauses.filter { $0.deletedAt == nil && $0.contains(today) }

        let due = habits.filter { habit in
            if habit.skipOnFreeDays && dayType == .free { return false }
            if !doneToday.contains(habit.id),
               todayPauses.contains(where: { $0.covers(habit.id, on: today) }) {
                return false
            }
            switch habit.schedule {
            case .daily:
                return true
            case .weekdays(let days):
                return days.contains(weekday)
            case .timesPerWeek(let target):
                return doneDays[habit.id, default: []].count < target
            }
        }

        return due.enumerated()
            .sorted { lhs, rhs in
                let left = lhs.element.anchor?.sortOrder ?? Int.max
                let right = rhs.element.anchor?.sortOrder ?? Int.max
                return left != right ? left < right : lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    /// The `DayKey` strings of the seven days in the calendar week containing `date`.
    private static func dayKeys(inWeekOf date: Date, calendar: Calendar) -> Set<String> {
        guard let week = calendar.dateInterval(of: .weekOfYear, for: date) else {
            return [DayKey.string(for: date, calendar: calendar)]
        }
        var keys: Set<String> = []
        for offset in 0..<7 {
            if let day = calendar.date(byAdding: .day, value: offset, to: week.start) {
                keys.insert(DayKey.string(for: day, calendar: calendar))
            }
        }
        return keys
    }
}
