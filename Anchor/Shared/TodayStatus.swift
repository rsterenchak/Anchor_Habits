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
    /// The second-chance slot's anchor name, or nil when it has none.
    var secondChanceAnchorName: String? = nil
    /// When the habit's window closes, as minutes after local midnight, or
    /// nil when it has no window.
    var windowEndMinutes: Int? = nil
    /// Whether the habit was skipped today and is not done. Always false on
    /// a free day, which ignores skips.
    var isSkipped = false

    /// The streak and 30-day percentage under the habit's name on the routine
    /// medium face: "3-day streak · 60%", "3-week streak" for a
    /// times-per-week habit, or "No streak yet". The percentage is left off
    /// when there is no history.
    var streakLine: String { streakLine(percentageSuffix: "") }

    /// `streakLine` as VoiceOver reads it, saying what the percentage is of:
    /// "3-day streak · 60% of last 30 days".
    var spokenStreakLine: String { streakLine(percentageSuffix: " of last 30 days") }

    private func streakLine(percentageSuffix: String) -> String {
        let streakText: String
        if streak == 0 {
            streakText = "No streak yet"
        } else {
            streakText = "\(streak)-\(week == nil ? "day" : "week") streak"
        }
        guard let thirtyDayPercentage else { return streakText }
        return "\(streakText) · \(Int((thirtyDayPercentage * 100).rounded()))%\(percentageSuffix)"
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

    /// The line under the name on a Today screen row: "Skipped" for a
    /// skipped habit, the anchor, then "again <second-chance anchor>" and
    /// "Open until <time>" where they apply, joined by " · ". `formatTime`
    /// turns minutes after midnight into a clock time. Nil when there is
    /// nothing to show.
    func anchorLine(formatTime: (Int) -> String = TodayHabit.clockTime) -> String? {
        var parts: [String] = []
        if isSkipped { parts.append("Skipped") }
        if let anchorName { parts.append(anchorName) }
        if let secondChanceAnchorName {
            parts.append("again \(secondChanceAnchorName.prefix(1).lowercased())\(secondChanceAnchorName.dropFirst())")
        }
        if let windowEndMinutes { parts.append("Open until \(formatTime(windowEndMinutes))") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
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

/// One bar of the row that shows the day's progress, one per due habit.
nonisolated enum ProgressBar: Equatable, Sendable {
    case done
    case skipped
    case open
}

/// What the widget shows for today.
nonisolated struct TodayStatus: Equatable, Sendable {
    let dayType: DayType
    /// The habits due today, in routine order, as `DaySchedule.dueHabits`
    /// returns them. The Today screen lists them in this order.
    let habits: [TodayHabit]
    /// The habit name of today's most recent check-off or skip, which undo
    /// would take back. Nil when there is nothing to undo.
    let undoName: String?
    /// Whether what undo would take back is a skip. Never on a free day.
    var undoesSkip = false
    /// The id of the check-off or skip that `undoName` names, which the chip
    /// hands to its intent. Nil when there is nothing to undo.
    var undoID: UUID? = nil
    /// Freezes banked in the shared pool, from `HabitStats.bankedFreezes`.
    var bankedFreezes: Int = 0
    /// The pause that covers today, or nil when no pause does or every habit
    /// it covers was deleted.
    var pause: TodayPause? = nil

    /// Whether the widget shows its paused face: no habit is due today and
    /// a pause covers today.
    var showsPausedFace: Bool { habits.isEmpty && pause != nil }

    var doneCount: Int { habits.filter(\.isDone).count }

    /// How many due habits were skipped and are not done. `doneCount` does
    /// not count them.
    var skippedCount: Int { habits.filter(\.isSkipped).count }

    /// The words of the routine face's Undo chip: "Undo Fiber" for a
    /// check-off or "Unskip Vitamins" for a skip. Nil when there is nothing
    /// to undo.
    var undoLabel: String? {
        undoName.map { undoesSkip ? "Unskip \($0)" : "Undo \($0)" }
    }

    /// The progress bars: the done habits first, then the skipped ones, then
    /// the open ones.
    var progressBars: [ProgressBar] {
        let open = habits.count - doneCount - skippedCount
        return Array(repeating: .done, count: doneCount)
            + Array(repeating: .skipped, count: skippedCount)
            + Array(repeating: .open, count: open)
    }

    /// What the routine faces say when no habit is next: "Nothing due
    /// today", "All done", or "Nothing left today" when some of the habits
    /// were skipped.
    var nothingNextTitle: String {
        if habits.isEmpty { return "Nothing due today" }
        return skippedCount > 0 ? "Nothing left today" : "All done"
    }

    /// The freeze count on the Today screen's score card, such as
    /// "2 freezes banked".
    var freezeLine: String {
        "\(bankedFreezes) \(bankedFreezes == 1 ? "freeze" : "freezes") banked"
    }

    /// The first due habit that is neither checked off nor skipped.
    var next: TodayHabit? { habits.first { !$0.isDone && !$0.isSkipped } }
}

/// One cell of the medium free-day face's 2×3 grid.
nonisolated enum FreeDayCell: Equatable, Sendable {
    /// An open habit; tapping it checks it off.
    case habit(TodayHabit)
    /// The Undo button, labelled with the habit it would uncheck.
    case undo(String)
    /// The day-type switch.
    case daySwitch
    /// Nothing.
    case empty
}

/// What the medium free-day face shows: the habits not done yet, in routine
/// order, filling the grid from the top left, and a fixed bottom row of Undo
/// and the day switch.
nonisolated struct FreeDayGrid: Equatable, Sendable {
    static let columns = 2
    static let rows = 3

    /// Shown in place of the habit rows: "All done today" or "Nothing due
    /// today". Nil while a habit is open; the top rows are then all `.empty`.
    let message: String?
    /// `columns × rows` cells in reading order. The last is always the day
    /// switch; the one before it is Undo when anything was checked off today.
    let cells: [FreeDayCell]

    init(status: TodayStatus) {
        let cellCount = Self.columns * Self.rows
        let open = status.habits.filter { !$0.isDone }
        let undoCell: FreeDayCell? = status.habits.isEmpty ? nil : status.undoName.map { .undo($0) }

        var cells: [FreeDayCell]
        if undoCell == nil {
            cells = open.prefix(cellCount - 1).map { .habit($0) }
        } else {
            cells = open.prefix(cellCount - 2).map { .habit($0) }
        }
        while cells.count < cellCount - 2 { cells.append(.empty) }
        if cells.count < cellCount - 1 { cells.append(undoCell ?? .empty) }
        cells.append(.daySwitch)
        self.cells = cells

        if status.habits.isEmpty {
            message = "Nothing due today"
        } else if open.isEmpty {
            message = "All done today"
        } else {
            message = nil
        }
    }
}

extension HabitPause {
    /// Whether the pause covers at least one of `habits`, the live ones. The
    /// Today screen and the widget show no pause that covers none, such as
    /// one whose habits were all deleted. It stays in the store, where
    /// `AnchorStore.setPause` takes it over for the next pause.
    nonisolated func coversAny(of habits: [Habit]) -> Bool {
        habits.contains { coversAllHabits || habitIDs.contains($0.id) }
    }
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
        let skippedToday = dayType == .routine ? Set(try skips(on: today).map(\.habitID)) : []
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
                secondChanceAnchorName: habit.secondChanceAnchor?.name,
                windowEndMinutes: habit.windowEndMinutes,
                isSkipped: skippedToday.contains(habit.id) && !doneToday.contains(habit.id)
            )
        }

        var todayPause: TodayPause?
        if let pause = allPauses.first(where: { $0.contains(today) }), pause.coversAny(of: allHabits) {
            todayPause = TodayPause(
                habitCount: allHabits.filter { pause.covers($0.id, on: today) }.count,
                coversAllHabits: pause.coversAllHabits,
                reason: pause.reason,
                lastDay: pause.lastDay
            )
        }

        var undoName: String?
        var undoesSkip = false
        let undoable = try latestAct(at: date, workDays: workDays)
        switch undoable {
        case .checkOff(let completion):
            undoName = completion.habit?.name
        case .skip(_, let habitName):
            undoName = habitName
            undoesSkip = true
        case nil:
            break
        }

        return TodayStatus(
            dayType: dayType,
            habits: habits,
            undoName: undoName,
            undoesSkip: undoesSkip,
            undoID: undoName == nil ? nil : undoable?.id,
            bankedFreezes: stats.bankedFreezes,
            pause: todayPause
        )
    }

    /// Streaks, freezes, percentages and heatmaps as of `date`, over every
    /// live habit, not only today's, since they share one freeze pool. The
    /// deleted habits count in that pool up to the day they were deleted.
    func habitStats(at date: Date = .now, workDays: Set<Int> = WorkDays.current()) throws -> HabitStats {
        HabitStats(
            habits: try habits(),
            deletedHabits: try deletedHabits(),
            completions: try liveCompletions(),
            pauses: try pauses(),
            date: date,
            clock: dayClock,
            dayType: try dayTypeLookup(workDays: workDays)
        )
    }

    /// Every live completion, those of deleted habits included, for the
    /// streaks and percentages.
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
