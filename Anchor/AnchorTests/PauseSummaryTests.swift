//
//  PauseSummaryTests.swift
//  AnchorTests
//

import Foundation
import Testing
@testable import Anchor

struct PauseSummaryTests {
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    /// Friday, December 11, 2026, the mockups' sample day.
    let friday = "2026-12-11"

    // MARK: Day arithmetic

    @Test func lengthCountsTheFirstDay() {
        #expect(PauseSummary.lastDay(from: friday, days: 1, calendar: calendar) == "2026-12-11")
        #expect(PauseSummary.lastDay(from: friday, days: 3, calendar: calendar) == "2026-12-13")
        #expect(PauseSummary.lastDay(from: friday, days: 7, calendar: calendar) == "2026-12-17")
    }

    @Test func lastDayStaysWithinThirtyDaysOfTheFirst() {
        #expect(PauseSummary.lastDay(from: friday, days: 31, calendar: calendar) == "2027-01-10")
        #expect(PauseSummary.lastDay(from: friday, days: 45, calendar: calendar) == "2027-01-10")
        #expect(PauseSummary.lastDay(from: friday, days: 0, calendar: calendar) == friday)
    }

    @Test func anEditCanChooseOnlyLengthsThatEndTodayOrLater() {
        func choosable(from firstDay: String, today: String) -> [Int] {
            PauseSummary.presetLengths.filter {
                PauseSummary.canChoose(days: $0, from: firstDay, today: today, calendar: calendar)
            }
        }
        // 1 day ends on Dec 18, 3 days on Dec 20 and 1 week on Dec 24.
        #expect(choosable(from: "2026-12-18", today: "2026-12-23") == [7])
        #expect(choosable(from: "2026-12-18", today: "2026-12-20") == [3, 7])
        #expect(choosable(from: "2026-12-18", today: "2026-12-18") == [1, 3, 7])
        #expect(choosable(from: "2026-12-18", today: "2026-12-25").isEmpty)
    }

    @Test func returnDayIsTheDayAfterTheLastAcrossAMonthAndYear() {
        #expect(PauseSummary.returnDay(lastDay: "2026-12-13", calendar: calendar) == "2026-12-14")
        #expect(PauseSummary.returnDay(lastDay: "2026-12-31", calendar: calendar) == "2027-01-01")
    }

    @Test func daysBetween() {
        #expect(PauseSummary.days(from: friday, to: "2026-12-14", calendar: calendar) == 3)
        #expect(PauseSummary.days(from: friday, to: "2026-12-10", calendar: calendar) == -1)
        #expect(PauseSummary.days(from: friday, to: "not a day", calendar: calendar) == nil)
    }

    @Test func addADayStopsAtThirtyDaysAfterTheFirst() {
        #expect(PauseSummary.canExtend(firstDay: friday, lastDay: "2027-01-09", calendar: calendar))
        #expect(!PauseSummary.canExtend(firstDay: friday, lastDay: "2027-01-10", calendar: calendar))
    }

    // MARK: The return day

    @Test func returnDayTomorrow() {
        #expect(PauseSummary.returnPhrase(lastDay: friday, today: friday, calendar: calendar) == "tomorrow")
    }

    @Test func returnDayTodayWhenThePauseEndedYesterday() {
        #expect(PauseSummary.returnPhrase(lastDay: "2026-12-10", today: friday, calendar: calendar) == "today")
    }

    @Test func returnDayWithinSixDaysIsAWeekday() {
        #expect(PauseSummary.returnPhrase(lastDay: "2026-12-13", today: friday, calendar: calendar) == "Monday")
        #expect(PauseSummary.returnPhrase(lastDay: "2026-12-16", today: friday, calendar: calendar) == "Thursday")
    }

    @Test func returnDayBeyondSixDaysIsADate() {
        #expect(PauseSummary.returnPhrase(lastDay: "2026-12-17", today: friday, calendar: calendar) == "Dec 18")
        #expect(PauseSummary.returnPhrase(lastDay: "2026-12-20", today: friday, calendar: calendar) == "Dec 21")
    }

    // MARK: The sheet

    @Test func buttonTitleNamesAllHabitsOrACount() {
        #expect(PauseSummary.buttonTitle(habitCount: 5, coversAllHabits: true, lastDay: "2026-12-13", today: friday, calendar: calendar)
            == "Pause all habits until Monday")
        #expect(PauseSummary.buttonTitle(habitCount: 2, coversAllHabits: false, lastDay: "2026-12-13", today: friday, calendar: calendar)
            == "Pause 2 habits until Monday")
        #expect(PauseSummary.buttonTitle(habitCount: 1, coversAllHabits: false, lastDay: "2026-12-20", today: friday, calendar: calendar)
            == "Pause 1 habit until Dec 21")
        #expect(PauseSummary.buttonTitle(habitCount: 1, coversAllHabits: false, lastDay: friday, today: friday, calendar: calendar)
            == "Pause 1 habit until tomorrow")
    }

    @Test func noteNamesTheReturnDay() {
        #expect(PauseSummary.note(lastDay: "2026-12-13", today: friday, calendar: calendar)
            == "They come back on their own on Monday. Paused days do not count for or against a streak.")
        #expect(PauseSummary.note(lastDay: friday, today: friday, calendar: calendar)
            == "They come back on their own tomorrow. Paused days do not count for or against a streak.")
    }

    @Test func lengthTitles() {
        #expect(PauseSummary.presetLengths.map(PauseSummary.lengthTitle) == ["1 day", "3 days", "1 week"])
    }

    @Test func reasonTitles() {
        #expect(PauseReason.allCases.map(\.title) == ["Sick", "Injured", "Travelling", "Other"])
    }

    // MARK: The banner

    @Test func bannerTitle() {
        #expect(PauseSummary.bannerTitle(habitCount: 2, coversAllHabits: false, reason: .sick) == "2 habits paused · Sick")
        #expect(PauseSummary.bannerTitle(habitCount: 5, coversAllHabits: true, reason: .sick) == "All habits paused · Sick")
        #expect(PauseSummary.bannerTitle(habitCount: 2, coversAllHabits: false, reason: nil) == "2 habits paused")
        #expect(PauseSummary.bannerTitle(habitCount: 1, coversAllHabits: false, reason: nil) == "1 habit paused")
    }

    @Test func bannerDetailListsUpToThreeNames() {
        #expect(PauseSummary.bannerDetail(
            names: ["LeetCode or debugging drill", "Workout"],
            coversAllHabits: false,
            lastDay: "2026-12-13",
            today: friday,
            calendar: calendar
        ) == "LeetCode or debugging drill, Workout. Back Monday.")
        #expect(PauseSummary.bannerDetail(
            names: ["Fiber", "Vitamins", "Workout"],
            coversAllHabits: true,
            lastDay: "2026-12-20",
            today: friday,
            calendar: calendar
        ) == "Fiber, Vitamins, Workout. Back Dec 21.")
    }

    @Test func bannerDetailCountsMoreThanThreeHabits() {
        let names = ["A", "B", "C", "D", "E"]
        #expect(PauseSummary.bannerDetail(names: names, coversAllHabits: true, lastDay: "2026-12-13", today: friday, calendar: calendar)
            == "All 5 habits. Back Monday.")
        #expect(PauseSummary.bannerDetail(names: Array(names.prefix(4)), coversAllHabits: false, lastDay: "2026-12-13", today: friday, calendar: calendar)
            == "4 habits. Back Monday.")
        #expect(PauseSummary.bannerDetail(names: [], coversAllHabits: false, lastDay: friday, today: friday, calendar: calendar)
            == "Back tomorrow.")
    }

    // MARK: Widget

    @Test func widgetHeadlineNamesTheReturnDay() {
        #expect(PauseSummary.widgetHeadline(lastDay: "2026-12-13", today: friday, calendar: calendar) == "Back Monday")
        #expect(PauseSummary.widgetHeadline(lastDay: friday, today: friday, calendar: calendar) == "Back tomorrow")
        #expect(PauseSummary.widgetHeadline(lastDay: "2026-12-20", today: friday, calendar: calendar) == "Back Dec 21")
    }

    @Test func widgetLabelAddsTheReason() {
        #expect(PauseSummary.widgetLabel(reason: .sick) == "Paused · Sick")
        #expect(PauseSummary.widgetLabel(reason: nil) == "Paused")
    }

    @Test func widgetDetailCountsThePausedHabits() {
        #expect(PauseSummary.widgetDetail(habitCount: 5, coversAllHabits: true) == "All 5 habits paused. Streaks are held.")
        #expect(PauseSummary.widgetDetail(habitCount: 2, coversAllHabits: false) == "2 habits paused. Streaks are held.")
        #expect(PauseSummary.widgetDetail(habitCount: 1, coversAllHabits: false) == "1 habit paused. Streaks are held.")
    }

    @Test func comeBackTomorrowCountsTheHabits() {
        #expect(PauseSummary.comeBackTomorrow(habitCount: 5, coversAllHabits: true) == "All 5 habits come back tomorrow.")
        #expect(PauseSummary.comeBackTomorrow(habitCount: 2, coversAllHabits: false) == "2 habits come back tomorrow.")
        #expect(PauseSummary.comeBackTomorrow(habitCount: 1, coversAllHabits: false) == "1 habit comes back tomorrow.")
    }
}
