//
//  HabitCardTests.swift
//  AnchorTests
//

import Foundation
import Testing
@testable import Anchor

@MainActor
struct HabitCardTests {
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    func makeStore() throws -> AnchorStore {
        AnchorStore(
            container: try AnchorPersistence.makeContainer(inMemory: true),
            ownerID: UUID(),
            calendar: calendar
        )
    }

    /// A time on a day of December 2026. Dec 11 is a Friday.
    func date(_ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    /// The `DayKey` of a day of December 2026.
    func key(_ day: Int) -> String {
        String(format: "2026-12-%02d", day)
    }

    /// The paused line of `habit` at noon on `day`, read from the store the
    /// way the Habits screen reads it.
    func pausedLine(_ store: AnchorStore, _ habit: Habit, on day: Int) throws -> String? {
        let today = store.dayKey(for: date(day))
        return HabitCard.pausedLine(
            for: habit,
            pause: try store.livePause(at: date(day)),
            isDoneToday: try store.completions(on: today).contains { $0.habit?.id == habit.id },
            today: today,
            calendar: calendar
        )
    }

    func card(_ name: String = "Fiber", pausedLine: String? = nil) -> HabitCard {
        HabitCard(
            id: UUID(),
            name: name,
            scheduleLine: "Daily · with coffee",
            streakLine: "3d streak · 57%",
            marks: [],
            isDueToday: pausedLine == nil,
            isDoneToday: false,
            pausedLine: pausedLine
        )
    }

    // MARK: Which habits are paused

    @Test func aPauseOfSomeHabitsMarksOnlyThose() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(1))
        let vitamins = try store.createHabit(name: "Vitamins", now: date(1))
        try store.setPause(
            firstDay: key(11), lastDay: key(13), coversAllHabits: false, habitIDs: [fiber.id], now: date(11)
        )

        #expect(try pausedLine(store, fiber, on: 11) == "Paused · back Monday")
        #expect(try pausedLine(store, vitamins, on: 11) == nil)
    }

    @Test func aPauseOfAllHabitsMarksEveryHabit() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(1))
        let workout = try store.createHabit(name: "Workout", schedule: .timesPerWeek(4), now: date(1))
        try store.setPause(firstDay: key(11), lastDay: key(13), coversAllHabits: true, now: date(11))

        #expect(try pausedLine(store, fiber, on: 11) == "Paused · back Monday")
        #expect(try pausedLine(store, workout, on: 11) == "Paused · back Monday")
    }

    @Test func noPauseMeansNoPausedLine() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(1))

        #expect(try pausedLine(store, fiber, on: 11) == nil)
    }

    @Test func aPauseThatHasNotStartedMarksNothing() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(1))
        try store.setPause(firstDay: key(12), lastDay: key(13), coversAllHabits: true, now: date(11))

        #expect(try store.livePause(at: date(11)) != nil)
        #expect(try pausedLine(store, fiber, on: 11) == nil)
    }

    @Test func aCheckOffTodayBeatsThePause() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(1))
        let vitamins = try store.createHabit(name: "Vitamins", now: date(1))
        try store.setPause(firstDay: key(11), lastDay: key(13), coversAllHabits: true, now: date(11))
        try store.recordCompletion(of: fiber, slot: .primary, at: date(11, hour: 9))

        #expect(try pausedLine(store, fiber, on: 11) == nil)
        #expect(try pausedLine(store, vitamins, on: 11) == "Paused · back Monday")
        // The next day has no check-off, so the pause shows again.
        #expect(try pausedLine(store, fiber, on: 12) == "Paused · back Monday")
    }

    @Test func aPauseThatHasEndedMarksNothing() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(1))
        let pause = try store.setPause(firstDay: key(9), lastDay: key(10), coversAllHabits: true, now: date(9))

        #expect(try pausedLine(store, fiber, on: 10) == "Paused · back tomorrow")
        #expect(try pausedLine(store, fiber, on: 11) == nil)
        // Even when handed the ended pause itself.
        #expect(HabitCard.pausedLine(
            for: fiber, pause: pause, isDoneToday: false, today: key(11), calendar: calendar
        ) == nil)
    }

    // MARK: Wording

    @Test func theReturnDayReadsAsTomorrowAWeekdayOrADate() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(1))
        try store.setPause(firstDay: key(11), lastDay: key(27), coversAllHabits: true, now: date(11))

        #expect(try pausedLine(store, fiber, on: 11) == "Paused · back Dec 28")
        #expect(try pausedLine(store, fiber, on: 22) == "Paused · back Monday")
        #expect(try pausedLine(store, fiber, on: 27) == "Paused · back tomorrow")
    }

    @Test func aPausedCardsAccessibilityLabelSaysWhenItReturns() {
        #expect(card(pausedLine: "Paused · back Monday").pausedAccessibilityLabel
            == "Fiber, Daily · with coffee, Paused, back Monday")
        #expect(card().pausedAccessibilityLabel == nil)
    }

    // MARK: The header's subtitle

    @Test func theSubtitleIsOneLineWithNothingPaused() {
        let cards = [card("Fiber"), card("Vitamins"), card("Workout")]
        #expect(HabitCard.headerSubtitle(for: cards, bankedFreezes: 2) == "3 active · 2 freezes banked")
        #expect(HabitCard.headerSubtitle(for: cards, bankedFreezes: 1) == "3 active · 1 freeze banked")
        #expect(HabitCard.headerSubtitle(for: [], bankedFreezes: 0) == "0 active · 0 freezes banked")
    }

    @Test func theSubtitleCountsPausedHabitsApartFromActiveOnes() {
        let paused = "Paused · back Monday"
        let cards = [card("Fiber"), card("Drill", pausedLine: paused), card("Vitamins"), card("Workout", pausedLine: paused), card("Walk")]
        #expect(HabitCard.headerSubtitle(for: cards, bankedFreezes: 2) == "3 active · 2 paused\n2 freezes banked")
        #expect(HabitCard.headerSubtitle(for: Array(cards.prefix(2)), bankedFreezes: 1) == "1 active · 1 paused\n1 freeze banked")
        #expect(HabitCard.headerSubtitle(for: [cards[1]], bankedFreezes: 0) == "0 active · 1 paused\n0 freezes banked")
    }
}
