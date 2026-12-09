//
//  DayTypeResolverTests.swift
//  AnchorTests
//

import Foundation
import Testing
@testable import Anchor

@MainActor
struct DayTypeResolverTests {
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        calendar.firstWeekday = 1
        return calendar
    }()

    func makeStore() throws -> AnchorStore {
        AnchorStore(
            container: try AnchorPersistence.makeContainer(inMemory: true),
            ownerID: UUID(),
            calendar: calendar
        )
    }

    /// UserDefaults of its own, so a test never touches the App Group's setting.
    func makeDefaults() -> UserDefaults {
        let name = "DayTypeResolverTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    /// A time on a day of December 2026. Dec 6 is a Sunday, Dec 7 a Monday
    /// and Dec 12 a Saturday.
    func date(_ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    func dayTypes(_ store: AnchorStore, workDays: Set<Int>) throws -> [DayType] {
        try (6...12).map { try store.dayType(on: date($0), workDays: workDays) }
    }

    @Test func workDaysDefaultToMondayThroughFriday() {
        let defaults = makeDefaults()
        #expect(WorkDays.current(defaults: defaults) == [2, 3, 4, 5, 6])
    }

    @Test func savedWorkDaysReplaceTheDefault() {
        let defaults = makeDefaults()
        WorkDays.save([1, 3, 5], defaults: defaults)
        #expect(WorkDays.current(defaults: defaults) == [1, 3, 5])

        // No work days at all is a valid setting, not a missing one.
        WorkDays.save([], defaults: defaults)
        #expect(WorkDays.current(defaults: defaults) == [])
    }

    @Test func byDefaultWeekdaysAreRoutineAndTheWeekendIsFree() throws {
        let store = try makeStore()
        #expect(try dayTypes(store, workDays: WorkDays.standard) == [
            .free, .routine, .routine, .routine, .routine, .routine, .free,
        ])
    }

    @Test func anOverrideMakesAWorkDayFree() throws {
        let store = try makeStore()
        try store.setDayType(.free, for: "2026-12-07")
        #expect(try store.dayType(on: date(7), workDays: WorkDays.standard) == .free)
        // The override covers that day only.
        #expect(try store.dayType(on: date(8), workDays: WorkDays.standard) == .routine)

        try store.clearDayOverride(for: "2026-12-07")
        #expect(try store.dayType(on: date(7), workDays: WorkDays.standard) == .routine)
    }

    @Test func anOverrideMakesAFreeDayRoutine() throws {
        let store = try makeStore()
        try store.setDayType(.routine, for: "2026-12-12")
        #expect(try store.dayType(on: date(12), workDays: WorkDays.standard) == .routine)
        #expect(try store.dayType(on: date(6), workDays: WorkDays.standard) == .free)
    }

    @Test func aChangedWorkDaySetChangesTheDefault() throws {
        let store = try makeStore()
        let defaults = makeDefaults()
        // Sunday through Thursday.
        WorkDays.save([1, 2, 3, 4, 5], defaults: defaults)
        let workDays = WorkDays.current(defaults: defaults)

        #expect(try dayTypes(store, workDays: workDays) == [
            .routine, .routine, .routine, .routine, .routine, .free, .free,
        ])

        // An override still wins over the changed set.
        try store.setDayType(.routine, for: "2026-12-11")
        #expect(try store.dayType(on: date(11), workDays: workDays) == .routine)
    }

    @Test func todayStatusUsesTheResolvedDayType() throws {
        let store = try makeStore()
        try store.createHabit(name: "Vitamins", skipOnFreeDays: true)
        try store.createHabit(name: "Fiber")

        // Saturday with no override is a free day.
        let saturday = try store.todayStatus(at: date(12), workDays: WorkDays.standard)
        #expect(saturday.dayType == .free)
        #expect(saturday.habits.map(\.name) == ["Fiber"])

        // Monday is a routine day, unless it is not a work day.
        #expect(try store.todayStatus(at: date(7), workDays: WorkDays.standard).dayType == .routine)
        #expect(try store.todayStatus(at: date(7), workDays: [3, 4]).dayType == .free)

        try store.setDayType(.routine, for: "2026-12-12")
        let overridden = try store.todayStatus(at: date(12), workDays: WorkDays.standard)
        #expect(overridden.dayType == .routine)
        #expect(overridden.habits.map(\.name) == ["Vitamins", "Fiber"])
    }

    /// An English calendar whose week starts on `firstWeekday`.
    func labelCalendar(firstWeekday: Int) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.firstWeekday = firstWeekday
        return calendar
    }

    @Test func theShortLabelJoinsNeighbouringDaysIntoARange() {
        let mondayFirst = labelCalendar(firstWeekday: 2)
        #expect(WorkDays.shortLabel(for: WorkDays.standard, calendar: mondayFirst) == "Mon–Fri")
        #expect(WorkDays.shortLabel(for: [1, 2, 3, 4, 5], calendar: labelCalendar(firstWeekday: 1)) == "Sun–Thu")
        #expect(WorkDays.shortLabel(for: [2, 3, 4, 6, 7, 1], calendar: mondayFirst) == "Mon–Wed, Fri–Sun")
    }

    @Test func theShortLabelListsNonAdjacentDays() {
        let mondayFirst = labelCalendar(firstWeekday: 2)
        #expect(WorkDays.shortLabel(for: [2, 4, 6], calendar: mondayFirst) == "Mon, Wed, Fri")
        // Two neighbouring days are listed, not a range.
        #expect(WorkDays.shortLabel(for: [7, 1], calendar: mondayFirst) == "Sat, Sun")
        #expect(WorkDays.shortLabel(for: [3], calendar: mondayFirst) == "Tue")
        #expect(WorkDays.shortLabel(for: [2, 3, 4, 6], calendar: mondayFirst) == "Mon–Wed, Fri")
    }

    @Test func theShortLabelFollowsTheCalendarsWeekOrder() {
        // Sunday ends a Monday-first week and starts a Sunday-first one.
        #expect(WorkDays.shortLabel(for: [1, 2, 3], calendar: labelCalendar(firstWeekday: 2)) == "Mon, Tue, Sun")
        #expect(WorkDays.shortLabel(for: [1, 2, 3], calendar: labelCalendar(firstWeekday: 1)) == "Sun–Tue")
    }

    @Test func theShortLabelCoversNoDaysAndEveryDay() {
        let mondayFirst = labelCalendar(firstWeekday: 2)
        #expect(WorkDays.shortLabel(for: [], calendar: mondayFirst) == "None")
        #expect(WorkDays.shortLabel(for: Set(1...7), calendar: mondayFirst) == "Every day")
    }
}
