//
//  DayClockTests.swift
//  AnchorTests
//

import Foundation
import Testing
@testable import Anchor

@MainActor
struct DayClockTests {
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        // Weeks run Sunday to Saturday: Dec 6 to Dec 12, 2026.
        calendar.firstWeekday = 1
        return calendar
    }()

    /// 7:30 PM.
    let nightStart = 19 * 60 + 30
    /// 3:00 AM.
    let earlyStart = 3 * 60

    var night: DayClock { DayClock(calendar: calendar, dayStartMinutes: nightStart) }

    /// Every day a work day, so no test reads the stored work days.
    let everyDay: Set<Int> = Set(1...7)

    func makeStore(dayStart: Int) throws -> AnchorStore {
        AnchorStore(
            container: try AnchorPersistence.makeContainer(inMemory: true),
            ownerID: UUID(),
            calendar: calendar,
            dayStartMinutes: dayStart
        )
    }

    /// A time on a day of 2026, in New York. Dec 9 is a Wednesday and Dec 10
    /// a Thursday.
    func date(_ day: Int, _ hour: Int = 0, _ minute: Int = 0, month: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    /// A moment given in UTC, for clock times that happen twice.
    func utc(_ text: String) -> Date {
        ISO8601DateFormatter().date(from: text)!
    }

    // MARK: Naming a day

    @Test func withAnEveningStartTheDayIsNamedForTheNextDate() {
        #expect(night.dayKey(for: date(9, 19, 29)) == "2026-12-09")
        #expect(night.dayKey(for: date(9, 19, 30)) == "2026-12-10")
        #expect(night.dayKey(for: date(9, 23, 59)) == "2026-12-10")
        #expect(night.dayKey(for: date(10, 7)) == "2026-12-10")
        #expect(night.dayKey(for: date(10, 19, 29)) == "2026-12-10")
        #expect(night.dayKey(for: date(10, 19, 30)) == "2026-12-11")
    }

    @Test func withAMorningStartTheDayIsNamedForTheSameDate() {
        let clock = DayClock(calendar: calendar, dayStartMinutes: earlyStart)
        #expect(clock.dayKey(for: date(10, 2, 59)) == "2026-12-09")
        #expect(clock.dayKey(for: date(10, 3)) == "2026-12-10")
        #expect(clock.dayKey(for: date(10, 23)) == "2026-12-10")
        #expect(clock.dayKey(for: date(11, 2)) == "2026-12-10")
        #expect(clock.start(ofDay: "2026-12-10") == date(10, 3))
        #expect(clock.end(ofDay: "2026-12-10") == date(11, 3))
        #expect(clock.weekday(of: date(11, 2)) == 5)
        // 1:00 AM in Thursday's day is Friday morning.
        #expect(clock.date(ofClockTime: 60, inDayOf: date(10, 12)) == date(11, 1))
        #expect(clock.date(ofClockTime: 8 * 60, inDayOf: date(10, 12)) == date(10, 8))
    }

    @Test func theWeekdayIsTheNamedDatesWeekday() {
        // Wednesday 9:00 PM is in Thursday's day.
        #expect(night.weekday(of: date(9, 21)) == 5)
        #expect(night.weekday(of: date(9, 12)) == 4)
        #expect(calendar.component(.weekday, from: night.namedDate(for: date(9, 21))) == 5)
        #expect(night.namedDate(for: date(9, 21)) == date(10))
    }

    // MARK: Start and end

    @Test func aDayRunsFromItsStartTimeToTheSameTimeTheNextDay() {
        #expect(night.start(ofDay: "2026-12-10") == date(9, 19, 30))
        #expect(night.end(ofDay: "2026-12-10") == date(10, 19, 30))
        #expect(night.startOfDay(for: date(10, 3)) == date(9, 19, 30))
        #expect(night.startOfDay(for: date(9, 19, 30)) == date(9, 19, 30))
        #expect(night.endOfDay(for: date(9, 21)) == date(10, 19, 30))
        #expect(night.start(ofDay: "not a day") == nil)
    }

    // MARK: Clock times

    @Test func aClockTimeFallsOnTheRealDateWithinTheDay() {
        // In Thursday's day, 9:00 PM is Wednesday evening and 7:00 AM is
        // Thursday morning.
        #expect(night.date(ofClockTime: 21 * 60, inDayOf: date(10, 12)) == date(9, 21))
        #expect(night.date(ofClockTime: 7 * 60, inDayOf: date(10, 12)) == date(10, 7))
        #expect(night.date(ofClockTime: 19 * 60 + 30, inDayOf: date(10, 12)) == date(9, 19, 30))
        #expect(night.date(ofClockTime: 19 * 60, inDayOf: date(10, 12)) == date(10, 19))
        // Past the day's end falls on the next date.
        #expect(night.date(minutesAfterStart: 24 * 60 + 30, inDayOf: date(10, 12)) == date(10, 20))
        #expect(night.date(minutesAfterStart: -1, inDayOf: date(10, 12)) == nil)
    }

    @Test func clockTimesAreOrderedFromTheDaysStart() {
        #expect(night.minutesSinceStart(ofClockTime: 19 * 60 + 30) == 0)
        #expect(night.minutesSinceStart(ofClockTime: 21 * 60) == 90)
        #expect(night.minutesSinceStart(ofClockTime: 7 * 60) == 690)
        #expect(night.minutesSinceStart(ofClockTime: 19 * 60) == 1410)
        #expect(night.minutesSinceStart(of: date(10, 7)) == 690)
        #expect(night.minutesSinceStart(of: date(9, 21)) == 90)
    }

    // MARK: Days before and after

    @Test func daysBeforeAndAfter() {
        #expect(night.day("2026-12-10", plus: 1) == "2026-12-11")
        #expect(night.day("2026-12-01", plus: -1) == "2026-11-30")
        #expect(night.dayKey(before: date(9, 21)) == "2026-12-09")
        #expect(night.startOfDay(date(9, 21), plus: 1) == date(10, 19, 30))
        #expect(night.startOfDay(date(9, 21), plus: -1) == date(8, 19, 30))
    }

    @Test func theWeekIsTheNamedDatesCalendarWeek() {
        // Saturday 8:00 PM is in Sunday's day, the first of the next week.
        #expect(night.weekDayKeys(of: date(12, 20)).first == "2026-12-13")
        #expect(night.weekDayKeys(of: date(12, 19)) == (6...12).map { String(format: "2026-12-%02d", $0) })
        #expect(night.weekDays(of: date(12, 19)).first == date(5, 19, 30))
    }

    // MARK: Midnight

    @Test func theDefaultStartIsTheCalendarDay() {
        let clock = DayClock(calendar: calendar)
        for moment in [date(10, 0), date(10, 23, 59), date(8, 1, month: 3), date(8, 12, month: 3), date(1, 1, 30, month: 11)] {
            #expect(clock.dayKey(for: moment) == DayKey.string(for: moment, calendar: calendar))
            #expect(clock.startOfDay(for: moment) == calendar.startOfDay(for: moment))
            #expect(clock.endOfDay(for: moment) == calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: moment)))
            #expect(clock.weekday(of: moment) == calendar.component(.weekday, from: moment))
        }
        #expect(clock.minutesSinceStart(ofClockTime: 7 * 60) == 7 * 60)
    }

    // MARK: Daylight saving

    @Test func theSpringForwardDayIsAnHourShort() {
        // Clocks go from 2:00 to 3:00 AM on Sunday, March 8, 2026.
        let start = night.start(ofDay: "2026-03-08")!
        let end = night.end(ofDay: "2026-03-08")!
        #expect(start == date(7, 19, 30, month: 3))
        #expect(end == date(8, 19, 30, month: 3))
        #expect(end.timeIntervalSince(start) == 23 * 3600)
        #expect(night.dayKey(for: date(8, 3, 30, month: 3)) == "2026-03-08")
        #expect(night.dayKey(for: date(8, 19, 30, month: 3)) == "2026-03-09")
        #expect(night.date(ofClockTime: 7 * 60, inDayOf: start) == date(8, 7, month: 3))
        #expect(night.startOfDay(start, plus: 1) == date(8, 19, 30, month: 3))
    }

    @Test func aStartInTheSkippedHourStillSplitsTheDays() {
        let clock = DayClock(calendar: calendar, dayStartMinutes: 2 * 60 + 30)
        // 1:59 AM EST is before the skipped hour, 3:45 AM EDT after it.
        #expect(clock.dayKey(for: utc("2026-03-08T06:59:00Z")) == "2026-03-07")
        #expect(clock.dayKey(for: utc("2026-03-08T07:45:00Z")) == "2026-03-08")
        let start = clock.start(ofDay: "2026-03-08")!
        #expect(start > utc("2026-03-08T06:59:00Z"))
        #expect(start <= utc("2026-03-08T07:45:00Z"))
    }

    @Test func theFallBackDayIsAnHourLong() {
        // Clocks go from 2:00 back to 1:00 AM on Sunday, November 1, 2026.
        let start = night.start(ofDay: "2026-11-01")!
        let end = night.end(ofDay: "2026-11-01")!
        #expect(start == date(31, 19, 30, month: 10))
        #expect(end == date(1, 19, 30, month: 11))
        #expect(end.timeIntervalSince(start) == 25 * 3600)
        // 1:30 AM happens twice; both are in Sunday's day.
        #expect(night.dayKey(for: utc("2026-11-01T05:30:00Z")) == "2026-11-01")
        #expect(night.dayKey(for: utc("2026-11-01T06:30:00Z")) == "2026-11-01")
    }

    @Test func aStartInTheRepeatedHourBeginsAtItsFirstOccurrence() {
        let clock = DayClock(calendar: calendar, dayStartMinutes: 90)
        // 1:30 AM EDT is 5:30 UTC; the repeated 1:15 AM EST is 6:15 UTC.
        #expect(clock.start(ofDay: "2026-11-01") == utc("2026-11-01T05:30:00Z"))
        #expect(clock.dayKey(for: utc("2026-11-01T05:15:00Z")) == "2026-10-31")
        #expect(clock.dayKey(for: utc("2026-11-01T06:15:00Z")) == "2026-11-01")
    }

    // MARK: Clocks that go forward at midnight

    /// A week in which the clocks go forward, Sunday first. The moments are
    /// written in UTC.
    struct ClockChange: Sendable {
        let timeZone: String
        /// The week's days, by their `DayKey`.
        let week: [String]
        /// When each of them starts with a day start of midnight, and when
        /// the last one ends.
        let midnights: [String]

        var calendar: Calendar {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: timeZone)!
            calendar.firstWeekday = 1
            return calendar
        }
    }

    /// On Sunday, September 5, 2027 the clocks in Santiago go from midnight
    /// to 1:00 AM, as they do in Havana on Sunday, March 10, 2024.
    nonisolated static let midnightChanges = [
        ClockChange(
            timeZone: "America/Santiago",
            week: (5...11).map { String(format: "2027-09-%02d", $0) },
            midnights: ["2027-09-05T04:00:00Z"] + (6...12).map { String(format: "2027-09-%02dT03:00:00Z", $0) }
        ),
        ClockChange(
            timeZone: "America/Havana",
            week: (10...16).map { String(format: "2024-03-%02d", $0) },
            midnights: ["2024-03-10T05:00:00Z"] + (11...17).map { String(format: "2024-03-%02dT04:00:00Z", $0) }
        ),
    ]

    /// In New York they go from 2:00 to 3:00 AM on Sunday, March 14, 2027.
    nonisolated static let changeAtTwo = ClockChange(
        timeZone: "America/New_York",
        week: (14...20).map { String(format: "2027-03-%02d", $0) },
        midnights: ["2027-03-14T05:00:00Z"] + (15...21).map { String(format: "2027-03-%02dT04:00:00Z", $0) }
    )

    @Test(arguments: midnightChanges + [changeAtTwo])
    func countingFromTheDayTheClocksChangeGivesEachDatesRealStart(change: ClockChange) throws {
        let clock = DayClock(calendar: change.calendar)
        let midnights = change.midnights.map(utc)

        for (index, day) in change.week.enumerated() {
            #expect(clock.start(ofDay: day) == midnights[index])
            #expect(clock.end(ofDay: day) == midnights[index + 1])
            #expect(clock.endOfDay(for: midnights[index]) == midnights[index + 1])
            // On from the day of the change, and back from the week's end.
            #expect(clock.startOfDay(midnights[0], plus: index) == midnights[index])
            #expect(clock.startOfDay(midnights[7], plus: index - 7) == midnights[index])
            #expect(clock.weekDayKeys(of: midnights[index]) == change.week)
            #expect(clock.weekDays(of: midnights[index]) == Array(midnights.prefix(7)))
        }
    }

    @Test(arguments: midnightChanges + [changeAtTwo], [0, 3 * 60, 20 * 60])
    func everyMomentIsInOneDayAroundAClockChange(change: ClockChange, dayStart: Int) throws {
        let clock = DayClock(calendar: change.calendar, dayStartMinutes: dayStart)
        let firstDay = try #require(change.week.first)

        // Three days before the change to three days after it.
        for offset in -3...3 {
            let day = try #require(clock.day(firstDay, plus: offset))
            let next = try #require(clock.day(firstDay, plus: offset + 1))
            let start = try #require(clock.start(ofDay: day))
            let end = try #require(clock.end(ofDay: day))
            #expect(day < next)
            #expect(end == clock.start(ofDay: next))

            var moment = start
            while moment < end {
                #expect(clock.dayKey(for: moment) == day)
                #expect(clock.startOfDay(for: moment) == start)
                #expect(clock.endOfDay(for: moment) == end)
                moment += 30 * 60
            }
            #expect(clock.dayKey(for: end) == next)
        }

        let week = clock.weekDayKeys(of: try #require(clock.start(ofDay: firstDay)))
        #expect(week == change.week)
        #expect(Set(week).count == 7)
    }

    @Test(arguments: midnightChanges)
    func halfPastMidnightOnTheDayAfterIsInThatDay(change: ClockChange) {
        let moment = utc(change.midnights[1]) + 30 * 60

        let midnight = DayClock(calendar: change.calendar)
        #expect(midnight.dayKey(for: moment) == change.week[1])
        #expect(midnight.startOfDay(for: moment) <= moment)
        // The day of the change is over by then.
        #expect(midnight.endOfDay(for: utc(change.midnights[0])) <= moment)

        // With a 3:00 AM start it is still the night of the day before, and
        // with an 8:00 PM start the day began the evening before.
        #expect(DayClock(calendar: change.calendar, dayStartMinutes: 3 * 60).dayKey(for: moment) == change.week[0])
        #expect(DayClock(calendar: change.calendar, dayStartMinutes: 20 * 60).dayKey(for: moment) == change.week[1])
    }

    // MARK: Stored day-start time

    @Test func theStoredDayStartDefaultsToMidnight() throws {
        let suite = "DayClockTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(DayClock.storedDayStart(defaults: defaults) == 0)
        DayClock.saveDayStart(nightStart, defaults: defaults)
        #expect(DayClock.storedDayStart(defaults: defaults) == nightStart)
        #expect(DayClock.current(calendar: calendar, defaults: defaults).dayKey(for: date(9, 21)) == "2026-12-10")
        defaults.set(5000, forKey: "dayStartMinutes")
        #expect(DayClock.storedDayStart(defaults: defaults) == 0)
    }

    // MARK: Due habits

    @Test func aCertainDaysHabitIsDueFromTheEveningBefore() throws {
        let store = try makeStore(dayStart: nightStart)
        let thursdays = try store.createHabit(name: "Run", schedule: .weekdays([5]), now: date(1))

        let wednesdayNight = try store.todayStatus(at: date(9, 21), workDays: everyDay)
        #expect(wednesdayNight.habits.map(\.id) == [thursdays.id])
        let wednesdayNoon = try store.todayStatus(at: date(9, 12), workDays: everyDay)
        #expect(wednesdayNoon.habits.isEmpty)
        let thursdayNight = try store.todayStatus(at: date(10, 20), workDays: everyDay)
        #expect(thursdayNight.habits.isEmpty)
    }

    @Test func theDayTypeFollowsTheNamedWeekday() throws {
        let store = try makeStore(dayStart: nightStart)
        // Thursday is a work day, Wednesday is not.
        #expect(try store.dayType(on: date(9, 21), workDays: [5]) == .routine)
        #expect(try store.dayType(on: date(9, 12), workDays: [5]) == .free)
    }

    // MARK: Slots

    @Test func theSlotRuleComparesTimesFromTheDaysStart() throws {
        let store = try makeStore(dayStart: nightStart)
        // 9:00 PM, again at 7:00 AM: halfway is 2:00 AM.
        let habit = try store.createHabit(
            name: "Stretch", reminderMinutes: 21 * 60, secondChanceMinutes: 7 * 60, now: date(1)
        )
        #expect(store.slot(for: habit, at: date(10, 1), dayType: .routine) == .primary)
        #expect(store.slot(for: habit, at: date(10, 3), dayType: .routine) == .secondChance)
        #expect(store.slot(for: habit, at: date(9, 21, 30), dayType: .routine) == .primary)
    }

    // MARK: Today

    @Test func aCheckOffAfterTheStartCountsForTheNextDate() throws {
        let store = try makeStore(dayStart: nightStart)
        let habit = try store.createHabit(name: "Read", now: date(1))

        let completion = try #require(try store.checkOff(habitID: habit.id, at: date(9, 21), workDays: everyDay))
        #expect(completion.day == "2026-12-10")
        #expect(try store.todayStatus(at: date(10, 7), workDays: everyDay).habits.first?.isDone == true)
        #expect(try store.todayStatus(at: date(10, 20), workDays: everyDay).habits.first?.isDone == false)
        #expect(try store.todayStatus(at: date(10, 7), workDays: everyDay).undoName == "Read")
    }

    @Test func undoStepsBackThroughTheDayNotTheCalendarDate() throws {
        let store = try makeStore(dayStart: nightStart)
        let habit = try store.createHabit(name: "Read", now: date(1))
        let wednesdayNight = try store.recordCompletion(of: habit, slot: .primary, at: date(9, 21))

        // At 3:00 AM Thursday the undo history is still the night's day.
        let undone = try store.undoMostRecent(on: store.dayKey(for: date(10, 3)))
        #expect(undone?.id == wednesdayNight.id)
    }

    // MARK: Stats

    @Test func streaksAndHeatmapsCountNightDays() throws {
        let store = try makeStore(dayStart: nightStart)
        let habit = try store.createHabit(name: "Read", now: date(7, 20))
        // 10:00 PM on Dec 7, 8 and 9 are the days of Dec 8, 9 and 10.
        for day in 7...9 {
            try store.recordCompletion(of: habit, slot: .primary, at: date(day, 22))
        }

        let stats = try store.habitStats(at: date(10, 7), workDays: everyDay)
        #expect(stats.streak(for: habit) == 3)
        #expect(stats.lastFourWeeks(for: habit).suffix(3) == [.done, .done, .done])
        #expect(stats.thirtyDayPercentage(for: habit) == 1)
        #expect(stats.dailyScore() == DailyScore(done: 1, due: 1))
    }

    @Test func theWeekRollsOverWithTheDay() throws {
        let store = try makeStore(dayStart: nightStart)
        let habit = try store.createHabit(name: "Run", schedule: .timesPerWeek(2), now: date(1))
        // Saturday Dec 12 at 9:00 PM is Sunday's day, in the next week.
        try store.recordCompletion(of: habit, slot: .primary, at: date(12, 21))

        let sunday = try store.habitStats(at: date(12, 22), workDays: everyDay)
        #expect(sunday.daysDoneThisWeek(for: habit) == 1)
        #expect(sunday.weekDailyScores().compactMap { $0 }.count == 1)
        let saturday = try store.habitStats(at: date(12, 12), workDays: everyDay)
        #expect(saturday.daysDoneThisWeek(for: habit) == 0)
    }

    // MARK: Yesterday card

    @Test func yesterdayIsTheDayBeforeTheCurrentDay() throws {
        let store = try makeStore(dayStart: nightStart)
        let done = try store.createHabit(name: "Read", now: date(1))
        let open = try store.createHabit(name: "Floss", now: date(1))
        try store.recordCompletion(of: done, slot: .primary, at: date(9, 21))

        // Thursday 8:00 PM is Friday's day, so yesterday is Thursday's day.
        let review = try store.yesterdayReview(at: date(10, 20), workDays: everyDay)
        #expect(review.day == "2026-12-10")
        #expect(review.rows.map(\.id) == [open.id])

        let logged = try #require(try store.logLater(habitID: open.id, at: date(10, 20)))
        #expect(logged.day == "2026-12-10")
    }

    // MARK: Pauses

    @Test func aPauseEndsWhenItsLastDayDoes() throws {
        let store = try makeStore(dayStart: nightStart)
        _ = try store.createHabit(name: "Run", now: date(1))
        try store.setPause(firstDay: "2026-12-08", lastDay: "2026-12-10", coversAllHabits: true, now: date(8, 12))

        #expect(try store.livePause(at: date(10, 19)) != nil)
        #expect(try store.livePause(at: date(10, 19, 30)) == nil)
        #expect(try store.todayStatus(at: date(10, 19), workDays: everyDay).showsPausedFace)
        #expect(try store.todayStatus(at: date(10, 19, 30), workDays: everyDay).showsPausedFace == false)

        // Ended at Wednesday 9:00 PM, Thursday's day is the first day back.
        try store.endPause(now: date(9, 21))
        #expect(try store.pauses().first?.lastDay == "2026-12-09")
    }

    // MARK: Reminders

    @Test func remindersFallOnTheRealDatesOfTheDay() throws {
        let store = try makeStore(dayStart: nightStart)
        let evening = try store.createHabit(name: "Read", reminderMinutes: 21 * 60, now: date(1))
        let morning = try store.createHabit(name: "Stretch", reminderMinutes: 7 * 60, now: date(1))

        let reminders = ReminderPlan.reminders(
            habits: try store.habits(),
            completions: [],
            pauses: [],
            dayType: { _ in .routine },
            now: date(9, 19, 45),
            days: 1,
            clock: store.dayClock
        )
        #expect(reminders.map(\.habitID) == [evening.id, morning.id])
        #expect(reminders.map(\.date) == [date(9, 21), date(10, 7)])
        #expect(reminders.map(\.day) == ["2026-12-10", "2026-12-10"])
    }

    @Test func aWindowThatClosesAfterMidnightKeepsItsReminders() throws {
        let store = try makeStore(dayStart: nightStart)
        // 10:00 PM, open until 2:00 AM.
        _ = try store.createHabit(
            name: "LeetCode", reminderMinutes: 22 * 60, windowEndMinutes: 2 * 60,
            reminderLevel: .persistent, now: date(1)
        )

        let reminders = ReminderPlan.reminders(
            habits: try store.habits(),
            completions: [],
            pauses: [],
            dayType: { _ in .routine },
            now: date(9, 19, 45),
            days: 1,
            clock: store.dayClock
        )
        #expect(reminders.map(\.kind) == [.nudge, .followUp, .lastCall])
        #expect(reminders.map(\.date) == [date(9, 22), date(9, 23), date(10, 1, 30)])
    }

    @Test func aWindowThatClosesWhenTheDayEndsKeepsItsReminders() throws {
        // 8:00 AM, open until 7:30 PM, when Thursday's day ends.
        let expected: [(level: ReminderLevel, kinds: [PlannedReminder.Kind], dates: [Date])] = [
            (.persistent, [.nudge, .followUp, .lastCall], [date(10, 8), date(10, 9), date(10, 19)]),
            (.gentle, [.nudge], [date(10, 8)]),
        ]
        for (level, kinds, dates) in expected {
            let store = try makeStore(dayStart: nightStart)
            _ = try store.createHabit(
                name: "Stretch", reminderMinutes: 8 * 60, windowEndMinutes: nightStart,
                reminderLevel: level, now: date(1)
            )

            let reminders = ReminderPlan.reminders(
                habits: try store.habits(),
                completions: [],
                pauses: [],
                dayType: { _ in .routine },
                now: date(9, 19, 45),
                days: 1,
                clock: store.dayClock
            )
            #expect(reminders.map(\.kind) == kinds)
            #expect(reminders.map(\.date) == dates)
            #expect(reminders.allSatisfy { $0.day == "2026-12-10" })
        }
    }

    @Test func aLastCallComesBeforeAnEveningDayEnd() throws {
        // Thursday's day ends on Thursday at 7:30 PM.
        let expected: [(reminder: Int, kinds: [PlannedReminder.Kind], dates: [Date])] = [
            (17 * 60, [.nudge, .followUp, .lastCall], [date(10, 17), date(10, 18), date(10, 19)]),
            (18 * 60, [.nudge, .lastCall], [date(10, 18), date(10, 19)]),
            (19 * 60, [.nudge], [date(10, 19)]),
        ]
        for (reminder, kinds, dates) in expected {
            let store = try makeStore(dayStart: nightStart)
            _ = try store.createHabit(
                name: "Stretch", reminderMinutes: reminder, reminderLevel: .persistent, now: date(1)
            )

            let reminders = ReminderPlan.reminders(
                habits: try store.habits(),
                completions: [],
                pauses: [],
                dayType: { _ in .routine },
                now: date(9, 19, 45),
                days: 1,
                clock: store.dayClock
            )
            #expect(reminders.map(\.kind) == kinds)
            #expect(reminders.map(\.date) == dates)
            #expect(reminders.allSatisfy { $0.day == "2026-12-10" })
        }
    }

    @Test func aDoneButtonChecksOffOnlyWithinTheRemindersDay() {
        let info = [ReminderRequest.habitIDKey: UUID().uuidString, ReminderRequest.dayKey: "2026-12-10"]
        let late = ReminderActions.response(
            actionIdentifier: ReminderActions.doneIdentifier, userInfo: info, now: date(10, 3), clock: night
        )
        guard case .done(_, _, let checkOff) = late else {
            Issue.record("Expected done")
            return
        }
        #expect(checkOff)
        #expect(ReminderActions.snoozeTime(day: "2026-12-10", now: date(10, 19, 15), clock: night) == date(10, 19, 25))
        #expect(ReminderActions.snoozeTime(day: "2026-12-10", now: date(10, 19, 21), clock: night) == nil)
        #expect(ReminderActions.snoozeTime(day: "2026-12-10", now: date(10, 18), clock: night) == date(10, 18, 30))
    }

    // MARK: Day starts at

    @Test func theSavedDayStartIsWhatTheStoresClockUsesAfterAReload() throws {
        let suite = "DayClockTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let container = try AnchorPersistence.makeContainer(inMemory: true)
        let ownerID = UUID()

        let before = AnchorStore(
            container: container, ownerID: ownerID, calendar: calendar,
            dayStartMinutes: DayClock.storedDayStart(defaults: defaults)
        )
        let habit = try before.createHabit(name: "Read", now: date(1))
        let completion = try before.recordCompletion(of: habit, slot: .primary, at: date(9, 21))
        #expect(completion.day == "2026-12-09")

        DayClock.saveDayStart(nightStart, defaults: defaults)
        // The store is opened again the way a return to the foreground does.
        let after = AnchorStore(
            container: container, ownerID: ownerID, calendar: calendar,
            dayStartMinutes: DayClock.storedDayStart(defaults: defaults)
        )
        #expect(after.dayClock.dayStartMinutes == nightStart)
        #expect(after.dayKey(for: date(9, 21)) == "2026-12-10")
        // A past check-off keeps the day it was recorded under.
        #expect(try after.liveCompletions().map(\.day) == ["2026-12-09"])
    }

    @Test func theDayStartIsWrittenAsAClockTime() {
        #expect(DayClock.clockText(0) == "12:00 AM")
        #expect(DayClock.clockText(nightStart) == "7:30 PM")
        #expect(DayClock.clockText(earlyStart) == "3:00 AM")
        #expect(DayClock.clockText(12 * 60 + 5) == "12:05 PM")
        #expect(DayStartSheet.example(dayStartMinutes: nightStart) == "With 7:30 PM, Thursday starts on Wednesday at 7:30 PM.")
        #expect(DayStartSheet.example(dayStartMinutes: earlyStart) == "With 3:00 AM, Thursday starts on Thursday at 3:00 AM.")
        #expect(DayStartSheet.example(dayStartMinutes: 0) == "With 12:00 AM, Thursday starts on Thursday at 12:00 AM.")
    }

    // MARK: Fixed reminder times

    @Test func theFreeDaySweepIsAt5PM() throws {
        for dayStart in [0, nightStart] {
            let store = try makeStore(dayStart: dayStart)
            _ = try store.createHabit(name: "Fiber", now: date(1))
            // Thursday's day, from its start.
            let now = dayStart == 0 ? date(10) : date(9, 19, 45)
            let reminders = ReminderPlan.reminders(
                habits: try store.habits(),
                completions: [],
                pauses: [],
                dayType: { _ in .free },
                now: now,
                days: 1,
                clock: store.dayClock
            )
            #expect(reminders.map(\.kind) == [.freeDayNudge, .freeDaySweep])
            #expect(reminders.map(\.date) == [date(10, 12), date(10, 17)])
            #expect(reminders.map(\.day) == ["2026-12-10", "2026-12-10"])
        }
        let sweep = ReminderText.content(for: .freeDaySweep, habitName: nil, anchorName: nil)
        #expect(sweep.body == "Last check: some habits are still open.")
    }

    @Test func thePauseEndingIsAt1PMOnTheLastDay() throws {
        for dayStart in [0, nightStart] {
            let store = try makeStore(dayStart: dayStart)
            _ = try store.createHabit(name: "Fiber", now: date(1))
            try store.setPause(firstDay: "2026-12-10", lastDay: "2026-12-12", coversAllHabits: true, now: date(10, 8))

            let endings = ReminderPlan.reminders(
                habits: try store.habits(),
                completions: [],
                pauses: try store.pauses(),
                dayType: { _ in .routine },
                now: date(10, 9),
                days: 7,
                clock: store.dayClock
            ).filter { $0.kind == .pauseEnding }
            #expect(endings.map(\.date) == [date(12, 13)])
            #expect(endings.map(\.day) == ["2026-12-12"])
        }
    }

    @Test func thePauseEndingNamesTheDayStartWhenItIsNotMidnight() throws {
        let midnight = ReminderText.pauseEnding(habitCount: 5, coversAllHabits: true, dayStartMinutes: 0)
        #expect(midnight.title == "Habits resume tomorrow")
        #expect(midnight.body == "All 5 habits come back tomorrow.")

        let night = ReminderText.pauseEnding(habitCount: 5, coversAllHabits: true, dayStartMinutes: nightStart)
        #expect(night.title == "Habits resume at 7:30 PM")
        #expect(night.subtitle == "")
        #expect(night.body == "All 5 habits come back then.")
        #expect(ReminderText.pauseEnding(habitCount: 2, coversAllHabits: false, dayStartMinutes: nightStart).body == "2 habits come back then.")
        #expect(ReminderText.pauseEnding(habitCount: 1, coversAllHabits: false, dayStartMinutes: nightStart).body == "1 habit comes back then.")

        // The scheduled request takes the store's day start.
        let store = try makeStore(dayStart: nightStart)
        _ = try store.createHabit(name: "Fiber", now: date(1))
        _ = try store.createHabit(name: "Workout", now: date(1))
        try store.setPause(firstDay: "2026-12-10", lastDay: "2026-12-12", coversAllHabits: true, now: date(10, 8))
        let requests = try ReminderScheduler.requests(store: store, now: date(10, 9), workDays: everyDay)
        let ending = try #require(requests.first { $0.kind == .pauseEnding })
        #expect(ending.title == "Habits resume at 7:30 PM")
        #expect(ending.body == "All 2 habits come back then.")
        #expect(ending.fireAt == DateComponents(year: 2026, month: 12, day: 12, hour: 13, minute: 0))
    }

    // MARK: Routine order

    @Test func dueHabitsAndTodaysStatusFollowTheRoutineOrderAtAnEveningStart() throws {
        let store = try makeStore(dayStart: nightStart)
        let breakfast = try store.createHabit(name: "Breakfast", reminderMinutes: 7 * 60, now: date(1, 1))
        let late = try store.createHabit(name: "Late evening", reminderMinutes: 21 * 60, now: date(1, 2))
        let free = try store.createHabit(name: "Free", now: date(1, 3))
        let small = try store.createHabit(name: "Small hours", reminderMinutes: 1 * 60, now: date(1, 4))
        try store.setRoutineOrder([free.id, small.id, late.id, breakfast.id])

        // Wednesday 8 PM is in Thursday, which started at 7:30 PM.
        let order = ["Free", "Small hours", "Late evening", "Breakfast"]
        #expect(try store.todayStatus(at: date(9, 20), workDays: everyDay).habits.map(\.name) == order)
        let due = DaySchedule.dueHabits(
            Array(try store.habits().reversed()),
            on: date(9, 20),
            dayType: .routine,
            weekCompletions: [],
            pauses: [],
            clock: store.dayClock
        )
        #expect(due.map(\.name) == order)
    }
}
