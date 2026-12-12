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

/// How a habit's routine days went for its second-chance slot: checked off
/// in the primary slot, rescued in the second-chance slot, or missed.
nonisolated struct SlotSplit: Equatable, Sendable {
    let onTime: Int
    let rescued: Int
    let missed: Int

    var total: Int { onTime + rescued + missed }

    /// Each count over `total`, or 0 when `total` is 0.
    var onTimeFraction: Double { fraction(onTime) }
    var rescuedFraction: Double { fraction(rescued) }
    var missedFraction: Double { fraction(missed) }

    private func fraction(_ count: Int) -> Double {
        total == 0 ? 0 : Double(count) / Double(total)
    }
}

/// How one day went for one habit, as a heatmap cell shows it.
nonisolated enum DayMark: Equatable, Sendable {
    /// Checked off.
    case done
    /// Due, and the day ended without a check-off.
    case missed
    /// Not due, before the habit's history starts, or today still open.
    case notDue
}

/// Streaks, freezes, 30-day percentages, daily scores, weekday patterns and
/// second-chance splits, derived from completion records as of `date`.
/// Nothing here is stored.
///
/// Undone completions are ignored, and several check-offs of one habit on
/// one day count once. A habit's history starts on the earlier of the day it
/// was created and the day of its first completion; days before that are
/// neither due nor missed.
///
/// Freezes come from one pool shared by every every-day and certain-days
/// habit in `habits`, so pass all of them, not only today's. The pool is
/// worked out by replaying each day from the first habit's start:
///
/// - A habit whose streak reaches a multiple of 7 adds a freeze, up to
///   `maxFreezes`.
/// - When a day ends with such a habit due and not done, a banked freeze is
///   spent on it and its streak holds without growing. The habits missed that
///   day draw on the pool in `DaySchedule.dueHabits` order, after that day's
///   check-offs have added theirs. With the pool empty the streak breaks.
/// - Times-per-week habits neither earn nor use freezes.
///
/// A frozen day still counts as missed in the 30-day percentage.
///
/// A day inside one of `pauses` that covers a habit is not due for it, as
/// `DaySchedule.dueHabits` decides, unless it was checked off that day: it
/// neither adds to the streak nor breaks it, spends no freeze, and is left
/// out of the 30-day percentage.
nonisolated struct HabitStats {
    /// The most freezes the pool holds.
    static let maxFreezes = 3


    let habits: [Habit]
    let pauses: [HabitPause]
    let date: Date
    let calendar: Calendar
    /// The day type of the day a date falls on.
    let dayType: (Date) -> DayType

    /// The live completions, for working out which habits are due on a day.
    private let completions: [Completion]
    /// The live completions by their `DayKey` string.
    private let completionsByDay: [String: [Completion]]
    /// For each habit, the `DayKey` strings of the days it was checked off.
    private let doneDays: [UUID: Set<String>]
    /// For each habit and `DayKey` string, the slot of that day's earliest
    /// check-off.
    private let doneSlots: [UUID: [String: CompletionSlot]]
    /// Streaks and the freeze pool after replaying every day up to `date`.
    private var replay = FreezeReplay()

    init(
        habits: [Habit],
        completions: [Completion],
        pauses: [HabitPause],
        date: Date,
        calendar: Calendar = .current,
        dayType: @escaping (Date) -> DayType
    ) {
        self.habits = habits
        self.pauses = pauses.filter { $0.deletedAt == nil }
        self.date = date
        self.calendar = calendar
        self.dayType = dayType

        let live = completions.filter { $0.deletedAt == nil }
        self.completions = live
        self.completionsByDay = Dictionary(grouping: live, by: \.day)
        var doneDays: [UUID: Set<String>] = [:]
        var doneSlots: [UUID: [String: CompletionSlot]] = [:]
        for completion in live.sorted(by: { $0.completedAt < $1.completedAt }) {
            guard let id = completion.habit?.id else { continue }
            doneDays[id, default: []].insert(completion.day)
            if doneSlots[id]?[completion.day] == nil {
                doneSlots[id, default: [:]][completion.day] = completion.slot
            }
        }
        self.doneDays = doneDays
        self.doneSlots = doneSlots
        self.replay = replayFreezes()
    }

    // MARK: Freezes

    /// The freezes banked as of `date`, from 0 to `maxFreezes`. Includes any
    /// earned by today's check-offs.
    var bankedFreezes: Int { replay.banked }

    // MARK: Streak

    /// How many due days in a row `habit` was checked off, back from `date`.
    ///
    /// Today still open does not break the streak. Days the habit is not
    /// scheduled, and free days for a habit that skips them, are passed over
    /// rather than counted as misses. A missed day covered by a freeze is
    /// passed over too. A habit not in `habits` has no streak.
    ///
    /// A times-per-week habit counts weeks instead: consecutive weeks that met
    /// the target, where the current week counts only once it is met and does
    /// not break the streak before then. A week with a paused day that misses
    /// its target neither counts toward the streak nor breaks it.
    func streak(for habit: Habit) -> Int {
        if case .timesPerWeek(let target) = habit.schedule {
            return weekStreak(for: habit, target: target)
        }
        return replay.streaks[habit.id] ?? 0
    }

    private func weekStreak(for habit: Habit, target: Int) -> Int {
        let start = startDay(of: habit)
        guard var week = calendar.dateInterval(of: .weekOfYear, for: date) else { return 0 }
        var streak = 0
        var isCurrentWeek = true
        while week.end > start {
            if daysDone(habit, in: week) >= target {
                streak += 1
            } else if hasPausedDay(habit, in: week) {
                // Passed over, like a day the habit is not scheduled.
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
    /// (target × days / 7), capped at 1. Paused days not checked off are
    /// left out of the span.
    func thirtyDayPercentage(for habit: Habit) -> Double? {
        let today = calendar.startOfDay(for: date)
        let start = startDay(of: habit)
        let days = (0..<30)
            .compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
            .filter { $0 >= start }

        if case .timesPerWeek(let target) = habit.schedule {
            let days = days.filter { isDone(habit, on: $0) || !isPaused(habit, on: $0) }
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
    ///
    /// Habits whose history starts after that day are left out. A
    /// times-per-week habit is due until its week's target was met on
    /// earlier days of that week, as in `lastFourWeeks(for:)`.
    func dailyScore(on day: Date? = nil) -> DailyScore {
        let day = day ?? date
        let start = calendar.startOfDay(for: day)
        let key = DayKey.string(for: day, calendar: calendar)
        // Only the days up to this one count toward its week's target, and
        // `DaySchedule` leaves this day's own out; it would also count later
        // days of a past week.
        let due = DaySchedule.dueHabits(
            habits.filter { startDay(of: $0) <= start },
            on: day,
            dayType: dayType(day),
            weekCompletions: completions.filter { $0.day <= key },
            pauses: pauses,
            calendar: calendar
        )
        return DailyScore(done: due.filter { isDone($0, on: day) }.count, due: due.count)
    }

    // MARK: Week

    /// The daily score of each of the seven days in the calendar week
    /// containing `day`, in the calendar's week order. Days after `date` have
    /// not happened yet and are nil. Today's score counts what is done so
    /// far. Defaults to the week containing `date`.
    func weekDailyScores(inWeekOf day: Date? = nil) -> [DailyScore?] {
        let today = calendar.startOfDay(for: date)
        return weekDays(of: day ?? date).map { $0 > today ? nil : dailyScore(on: $0) }
    }

    /// The share of due habits checked off across the calendar week
    /// containing `day`, up to and including `date`, from 0 to 1. Nil when
    /// nothing in that span was due. Defaults to the week containing `date`.
    ///
    /// As in `thirtyDayPercentage(for:)`, today counts only what is done, so
    /// an open today does not pull the percentage down.
    func weekPercentage(inWeekOf day: Date? = nil) -> Double? {
        let today = calendar.startOfDay(for: date)
        var done = 0
        var due = 0
        for weekDay in weekDays(of: day ?? date) where weekDay <= today {
            let score = dailyScore(on: weekDay)
            done += score.done
            due += weekDay == today ? score.done : score.due
        }
        return due == 0 ? nil : Double(done) / Double(due)
    }

    // MARK: Heatmap

    /// How each of the 28 days ending on `date` went for `habit`, oldest
    /// first, so the last mark is today's.
    ///
    /// A day checked off is `done`, whether or not it was due. A day the
    /// habit was due and not checked off is `missed`, including a day a
    /// freeze covered. Everything else is `notDue`: days the habit is not
    /// scheduled, free days for a habit that skips them, days before its
    /// history starts, and today until it is checked off.
    ///
    /// A times-per-week habit is due on a day until its week's target was met
    /// on earlier days of that week.
    func lastFourWeeks(for habit: Habit) -> [DayMark] {
        let today = calendar.startOfDay(for: date)
        let start = startDay(of: habit)
        return (0..<28).reversed().map { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { return .notDue }
            if isDone(habit, on: day) { return .done }
            if day < start || day == today { return .notDue }
            return isDueGivenEarlierDays(habit, on: day) ? .missed : .notDue
        }
    }

    // MARK: Weekday pattern

    /// `Calendar` weekday numbers (1 = Sunday ... 7 = Saturday) in the
    /// calendar's week order, the column order of `weekdayPattern(for:)`.
    var weekdayOrder: [Int] {
        (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
    }

    /// For each weekday in `weekdayOrder`, the share of `habit`'s due days
    /// falling on that weekday in the 8 weeks (56 days) ending on `date` that
    /// were checked off, from 0 to 1. Nil for a weekday the habit was never
    /// due on in that span.
    ///
    /// Due days follow `lastFourWeeks(for:)`: days before the habit's history
    /// starts are left out, today counts only once it is done, and a
    /// times-per-week habit is due on a day until its week's target was met
    /// on earlier days of that week. A check-off on a day that was not due
    /// is left out.
    func weekdayPattern(for habit: Habit) -> [Double?] {
        let today = calendar.startOfDay(for: date)
        let start = startDay(of: habit)
        var due: [Int: Int] = [:]
        var done: [Int: Int] = [:]
        for offset in 0..<56 {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today), day >= start else { continue }
            let isDone = isDone(habit, on: day)
            if day == today && !isDone { continue }
            guard isDueGivenEarlierDays(habit, on: day) else { continue }
            let weekday = calendar.component(.weekday, from: day)
            due[weekday, default: 0] += 1
            if isDone { done[weekday, default: 0] += 1 }
        }
        return weekdayOrder.map { weekday in
            due[weekday].map { Double(done[weekday] ?? 0) / Double($0) }
        }
    }

    // MARK: On time or rescued

    /// How `habit`'s due routine days in the 30 days ending on `date` went:
    /// checked off in the second-chance slot counts as rescued, checked off
    /// in any other slot as on time, and not checked off as missed. Nil when
    /// the habit has no second-chance time, or nothing was due in the span.
    ///
    /// Free days are left out, and so are days logged later from the
    /// yesterday card, which were neither on time, rescued nor missed.
    /// Otherwise due days follow `weekdayPattern(for:)`: days before the
    /// habit's history starts are left out, today counts only once it is
    /// done, and a check-off on a day that was not due is left out.
    func onTimeOrRescued(for habit: Habit) -> SlotSplit? {
        guard habit.secondChanceMinutes != nil else { return nil }
        let today = calendar.startOfDay(for: date)
        let start = startDay(of: habit)
        var onTime = 0
        var rescued = 0
        var missed = 0
        for offset in 0..<30 {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today),
                  day >= start,
                  dayType(day) == .routine else { continue }
            let slot = doneSlots[habit.id]?[DayKey.string(for: day, calendar: calendar)]
            if day == today && slot == nil { continue }
            guard isDueGivenEarlierDays(habit, on: day) else { continue }
            switch slot {
            case .loggedLater: continue
            case .secondChance: rescued += 1
            case nil: missed += 1
            default: onTime += 1
            }
        }
        let split = SlotSplit(onTime: onTime, rescued: rescued, missed: missed)
        return split.total == 0 ? nil : split
    }

    /// The distinct days in the week containing `date` that `habit` was
    /// checked off, today included.
    func daysDoneThisWeek(for habit: Habit) -> Int {
        guard let week = calendar.dateInterval(of: .weekOfYear, for: date) else { return 0 }
        return daysDone(habit, in: week)
    }

    // MARK: Replay

    private struct FreezeReplay {
        /// The day streak of each every-day and certain-days habit.
        var streaks: [UUID: Int] = [:]
        var banked = 0
    }

    /// Walks every day from the earliest habit start to `date`, counting
    /// day streaks and earning and spending freezes as described on the type.
    private func replayFreezes() -> FreezeReplay {
        var result = FreezeReplay()
        let tracked = habits.filter {
            if case .timesPerWeek = $0.schedule { return false }
            return true
        }
        let starts = Dictionary(tracked.map { ($0.id, startDay(of: $0)) }, uniquingKeysWith: min)
        let today = calendar.startOfDay(for: date)
        guard var day = starts.values.min() else { return result }

        while day <= today {
            let started = tracked.filter { starts[$0.id].map { $0 <= day } ?? false }
            let due = DaySchedule.dueHabits(
                started,
                on: day,
                dayType: dayType(day),
                weekCompletions: completionsByDay[DayKey.string(for: day, calendar: calendar)] ?? [],
                pauses: pauses,
                calendar: calendar
            )
            var missed: [Habit] = []
            for habit in due {
                if isDone(habit, on: day) {
                    let streak = result.streaks[habit.id, default: 0] + 1
                    result.streaks[habit.id] = streak
                    if streak % 7 == 0 {
                        result.banked = min(Self.maxFreezes, result.banked + 1)
                    }
                } else if day != today {
                    missed.append(habit)
                }
            }
            for habit in missed {
                if result.banked > 0 {
                    result.banked -= 1
                } else {
                    result.streaks[habit.id] = 0
                }
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return result
    }

    // MARK: Helpers

    /// Whether a daily or certain-days habit is due on `day`.
    private func isDue(_ habit: Habit, on day: Date) -> Bool {
        !DaySchedule.dueHabits(
            [habit],
            on: day,
            dayType: dayType(day),
            weekCompletions: completionsByDay[DayKey.string(for: day, calendar: calendar)] ?? [],
            pauses: pauses,
            calendar: calendar
        ).isEmpty
    }

    /// Whether `habit` is due on `day`, counting only the days before it
    /// toward a times-per-week target; `DaySchedule` alone would also count
    /// later days of a past week. `day`'s own completions are passed so a
    /// paused day that was checked off stays due.
    private func isDueGivenEarlierDays(_ habit: Habit, on day: Date) -> Bool {
        let key = DayKey.string(for: day, calendar: calendar)
        return !DaySchedule.dueHabits(
            [habit],
            on: day,
            dayType: dayType(day),
            weekCompletions: completions.filter { $0.day <= key },
            pauses: pauses,
            calendar: calendar
        ).isEmpty
    }

    /// Whether a pause covers `habit` on `day`.
    private func isPaused(_ habit: Habit, on day: Date) -> Bool {
        let key = DayKey.string(for: day, calendar: calendar)
        return pauses.contains { $0.covers(habit.id, on: key) }
    }

    /// Whether a pause covers `habit` on any day of `week`.
    private func hasPausedDay(_ habit: Habit, in week: DateInterval) -> Bool {
        (0..<7)
            .compactMap { calendar.date(byAdding: .day, value: $0, to: week.start) }
            .contains { isPaused(habit, on: $0) }
    }

    private func isDone(_ habit: Habit, on day: Date) -> Bool {
        doneDays[habit.id]?.contains(DayKey.string(for: day, calendar: calendar)) ?? false
    }

    /// The start of each of the seven days in the calendar week containing
    /// `day`, first day first.
    private func weekDays(of day: Date) -> [Date] {
        guard let week = calendar.dateInterval(of: .weekOfYear, for: day) else {
            return [calendar.startOfDay(for: day)]
        }
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: week.start) }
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
