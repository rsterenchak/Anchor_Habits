//
//  HabitEditorViewTests.swift
//  AnchorTests
//

import Foundation
import Testing
@testable import Anchor

@MainActor
struct HabitEditorViewTests {
    func calendar(firstWeekday: Int) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = firstWeekday
        return calendar
    }

    @Test func chipsStartOnSundayWhenTheCalendarDoes() {
        let calendar = calendar(firstWeekday: 1)
        let chips = HabitEditorView.weekdayChips(calendar: calendar)
        #expect(chips.map(\.number) == WorkDays.weekOrder(calendar: calendar))
        #expect(chips.map(\.number) == [1, 2, 3, 4, 5, 6, 7])
    }

    @Test func chipsStartOnMondayWhenTheCalendarDoes() {
        let calendar = calendar(firstWeekday: 2)
        let chips = HabitEditorView.weekdayChips(calendar: calendar)
        #expect(chips.map(\.number) == WorkDays.weekOrder(calendar: calendar))
        #expect(chips.map(\.number) == [2, 3, 4, 5, 6, 7, 1])
    }

    @Test(arguments: [1, 2, 7])
    func eachChipKeepsItsLetterAndName(firstWeekday: Int) {
        let chips = HabitEditorView.weekdayChips(calendar: calendar(firstWeekday: firstWeekday))
        let expected: [Int: (letter: String, name: String)] = [
            1: ("S", "Sunday"), 2: ("M", "Monday"), 3: ("T", "Tuesday"), 4: ("W", "Wednesday"),
            5: ("T", "Thursday"), 6: ("F", "Friday"), 7: ("S", "Saturday"),
        ]
        #expect(chips.count == 7)
        for chip in chips {
            #expect(chip.letter == expected[chip.number]?.letter)
            #expect(chip.name == expected[chip.number]?.name)
        }
    }

    // MARK: Times within the day

    let midnight = DayClock(dayStartMinutes: 0)
    /// Days that start at 7:30 PM.
    let night = DayClock(dayStartMinutes: 19 * 60 + 30)

    func draft(remindAt reminder: Int?, openUntil windowEnd: Int? = nil, secondChance: Int? = nil) -> HabitDraft {
        var draft = HabitDraft()
        draft.reminderMinutes = reminder
        draft.windowEndMinutes = windowEnd
        draft.hasSecondChance = secondChance != nil
        if let secondChance { draft.secondChanceMinutes = secondChance }
        return draft
    }

    @Test(arguments: [8 * 60, 18 * 60, nil] as [Int?])
    func secondChanceIsSuggestedAtTenWhenDaysStartAtMidnight(reminder: Int?) {
        #expect(draft(remindAt: reminder).suggestedSecondChanceMinutes(clock: midnight) == 22 * 60)
    }

    @Test func secondChanceIsSuggestedAfterTheReminderWhenDaysStartInTheEvening() {
        #expect(draft(remindAt: 8 * 60).suggestedSecondChanceMinutes(clock: night) == 12 * 60)
        // Four hours later is past the day's end at 7:30 PM, so halfway to it.
        #expect(draft(remindAt: 18 * 60).suggestedSecondChanceMinutes(clock: night) == 18 * 60 + 45)
        #expect(draft(remindAt: nil).suggestedSecondChanceMinutes(clock: night) == 22 * 60)
        // 8:00 PM is early in that day, and 10:00 PM comes after it.
        #expect(draft(remindAt: 20 * 60).suggestedSecondChanceMinutes(clock: night) == 22 * 60)
    }

    @Test func secondChanceIsSuggestedAfterALateReminderWhenDaysStartAtMidnight() {
        #expect(draft(remindAt: 22 * 60).suggestedSecondChanceMinutes(clock: midnight) == 23 * 60)
    }

    @Test func switchingSecondChanceOnTakesTheSuggestion() {
        var draft = draft(remindAt: 8 * 60)
        draft.setSecondChance(true, clock: night)
        #expect(draft.hasSecondChance)
        #expect(draft.secondChanceMinutes == 12 * 60)

        // Not picked by hand, so it follows a reminder changed meanwhile.
        draft.setSecondChance(false, clock: night)
        #expect(!draft.hasSecondChance)
        draft.reminderMinutes = 9 * 60
        draft.setSecondChance(true, clock: night)
        #expect(draft.secondChanceMinutes == 13 * 60)
    }

    @Test func switchingSecondChanceOffAndOnKeepsAPickedTime() {
        var draft = draft(remindAt: 8 * 60)
        draft.setSecondChance(true, clock: night)
        draft.secondChanceMinutes = 15 * 60
        draft.setSecondChance(false, clock: night)
        draft.setSecondChance(true, clock: night)
        #expect(draft.secondChanceMinutes == 15 * 60)
    }

    @Test func switchingSecondChanceOffAndOnKeepsASavedTime() {
        let habit = Habit(name: "Vitamins", reminderMinutes: 8 * 60, secondChanceMinutes: 22 * 60, ownerID: UUID())
        var draft = HabitDraft(habit: habit)
        draft.setSecondChance(false, clock: night)
        draft.setSecondChance(true, clock: night)
        #expect(draft.secondChanceMinutes == 22 * 60)
    }

    @Test func switchingSecondChanceOnForASavedHabitWithNoneTakesTheSuggestion() {
        var draft = HabitDraft(habit: Habit(name: "Vitamins", reminderMinutes: 8 * 60, ownerID: UUID()))
        draft.setSecondChance(true, clock: night)
        #expect(draft.secondChanceMinutes == 12 * 60)
    }

    @Test func secondChanceNoteShowsWhenItComesFirst() {
        #expect(draft(remindAt: 8 * 60, secondChance: 22 * 60).secondChanceNote(clock: night)
            == "10:00 PM comes before 8:00 AM in your day, which starts at 7:30 PM.")
        #expect(draft(remindAt: 8 * 60, secondChance: 7 * 60).secondChanceNote(clock: midnight)
            == "7:00 AM comes before 8:00 AM in your day.")
        #expect(draft(remindAt: 8 * 60, secondChance: 8 * 60).secondChanceNote(clock: night)
            == "This is the same time as \u{201C}Remind at\u{201D}.")
    }

    @Test func secondChanceNoteIsHiddenWhenThereIsNothingToSay() {
        #expect(draft(remindAt: 8 * 60, secondChance: 12 * 60).secondChanceNote(clock: night) == nil)
        #expect(draft(remindAt: 8 * 60, secondChance: 22 * 60).secondChanceNote(clock: midnight) == nil)
        for clock in [midnight, night] {
            #expect(draft(remindAt: nil, secondChance: 22 * 60).secondChanceNote(clock: clock) == nil)
            #expect(draft(remindAt: 23 * 60, secondChance: nil).secondChanceNote(clock: clock) == nil)
        }
    }

    @Test func windowNoteShowsWhenItEndsBeforeTheReminder() {
        #expect(draft(remindAt: 18 * 60, openUntil: 21 * 60).windowNote(clock: night)
            == "9:00 PM comes before 6:00 PM in your day, which starts at 7:30 PM, so this habit gets no timed reminder.")
        #expect(draft(remindAt: 18 * 60, openUntil: 17 * 60).windowNote(clock: midnight)
            == "5:00 PM comes before 6:00 PM in your day, so this habit gets no timed reminder.")
        #expect(draft(remindAt: 18 * 60, openUntil: 18 * 60).windowNote(clock: midnight)
            == "This is the same time as \u{201C}Remind at\u{201D}, so this habit gets no timed reminder.")
    }

    @Test func windowNoteIsHiddenWhenThereIsNothingToSay() {
        #expect(draft(remindAt: 18 * 60, openUntil: 21 * 60).windowNote(clock: midnight) == nil)
        #expect(draft(remindAt: 21 * 60, openUntil: 18 * 60).windowNote(clock: night) == nil)
        for clock in [midnight, night] {
            #expect(draft(remindAt: nil, openUntil: 21 * 60).windowNote(clock: clock) == nil)
            #expect(draft(remindAt: 18 * 60).windowNote(clock: clock) == nil)
        }
    }

    @Test func aWindowOpenUntilTheDayStartsRunsToTheDaysEnd() {
        #expect(draft(remindAt: 18 * 60, openUntil: 19 * 60 + 30).windowNote(clock: night) == nil)
        #expect(draft(remindAt: 18 * 60, openUntil: 0).windowNote(clock: midnight) == nil)
        // The day's first minute is no reason to call the window empty.
        #expect(draft(remindAt: 19 * 60 + 30, openUntil: 19 * 60 + 30).windowNote(clock: night) == nil)
    }
}
