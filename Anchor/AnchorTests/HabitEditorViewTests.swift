//
//  HabitEditorViewTests.swift
//  AnchorTests
//

import Foundation
import SwiftData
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

    // MARK: Anchors

    /// The app opens a new container while the editor is open, so Save has to
    /// use the new one's anchors, not those the editor opened on.
    @Test func chosenAnchorsComeFromTheStoreOpenedAgain() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "HabitEditorViewTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func open() throws -> AnchorStore {
            AnchorStore(
                container: try AnchorPersistence.makeContainer(storeURL: folder.appending(path: "Anchor.store")),
                ownerID: UUID(),
                dayStartMinutes: 0
            )
        }

        let first = try open()
        var draft = HabitDraft()
        draft.anchorID = try first.appendAnchor(name: "Before shower").id
        draft.secondChanceAnchorID = try first.appendAnchor(name: "Before sleep").id
        draft.hasSecondChance = true

        let second = try open()
        let chosen = try draft.chosenAnchors(in: second)
        #expect(chosen.primary?.name == "Before shower")
        #expect(chosen.secondChance?.name == "Before sleep")
        #expect(chosen.primary?.modelContext === second.context)
        #expect(chosen.secondChance?.modelContext === second.context)

        let habit = try second.createHabit(
            name: "Stretch",
            anchor: chosen.primary,
            secondChanceAnchor: chosen.secondChance
        )
        #expect(habit.anchor?.id == draft.anchorID)
        #expect(habit.secondChanceAnchor?.id == draft.secondChanceAnchorID)
        #expect(try second.anchors().count == 2)
    }

    @Test func chosenAnchorsLeaveOutWhatIsNotChosenOrGone() throws {
        let store = AnchorStore(
            container: try AnchorPersistence.makeContainer(inMemory: true),
            ownerID: UUID(),
            dayStartMinutes: 0
        )
        let shower = try store.appendAnchor(name: "Before shower")
        let sleep = try store.appendAnchor(name: "Before sleep")

        var draft = HabitDraft()
        #expect(try draft.chosenAnchors(in: store).primary == nil)

        draft.anchorID = shower.id
        draft.secondChanceAnchorID = sleep.id
        #expect(try draft.chosenAnchors(in: store).primary?.id == shower.id)
        // The second chance is off.
        #expect(try draft.chosenAnchors(in: store).secondChance == nil)

        draft.hasSecondChance = true
        #expect(try draft.chosenAnchors(in: store).secondChance?.id == sleep.id)

        shower.deletedAt = .now
        try store.context.save()
        #expect(try draft.chosenAnchors(in: store).primary == nil)
    }

    // MARK: A reminder tapped over the editor

    let savedHabit = Habit(
        name: "Vitamins",
        why: "So I sleep better",
        schedule: .weekdays([2, 4]),
        reminderMinutes: 8 * 60,
        secondChanceMinutes: 22 * 60,
        ownerID: UUID()
    )

    func closesForReminder(
        _ draft: HabitDraft,
        openedWith openedDraft: HabitDraft,
        isAddingAnchor: Bool = false,
        isConfirmingDelete: Bool = false
    ) -> Bool {
        HabitEditorView.closesForReminder(
            draft: draft,
            openedWith: openedDraft,
            isAddingAnchor: isAddingAnchor,
            isConfirmingDelete: isConfirmingDelete
        )
    }

    @Test func aReminderClosesAnUntouchedEditor() {
        let saved = HabitDraft(habit: savedHabit)
        #expect(closesForReminder(saved, openedWith: saved))
        #expect(closesForReminder(HabitDraft(), openedWith: HabitDraft()))
    }

    @Test func aReminderLeavesAnEditorWithAChangeOpen() {
        for opened in [HabitDraft(habit: savedHabit), HabitDraft()] {
            var typed = opened
            typed.name += "x"
            #expect(!closesForReminder(typed, openedWith: opened))

            var picked = opened
            picked.reminderMinutes = 9 * 60
            #expect(!closesForReminder(picked, openedWith: opened))
        }
    }

    @Test func aReminderClosesAnEditorWhoseTimeWasPutBack() {
        let opened = HabitDraft(habit: savedHabit)
        var draft = opened
        draft.reminderMinutes = 9 * 60
        draft.secondChanceMinutes = 21 * 60
        #expect(!closesForReminder(draft, openedWith: opened))
        draft.reminderMinutes = 8 * 60
        draft.secondChanceMinutes = 22 * 60
        #expect(closesForReminder(draft, openedWith: opened))
    }

    @Test func aReminderLeavesAnEditorWithAQuestionUpOpen() {
        let saved = HabitDraft(habit: savedHabit)
        #expect(!closesForReminder(saved, openedWith: saved, isAddingAnchor: true))
        #expect(!closesForReminder(saved, openedWith: saved, isConfirmingDelete: true))
        #expect(!closesForReminder(HabitDraft(), openedWith: HabitDraft(), isAddingAnchor: true))
    }

    // MARK: The habit changed by another phone while the editor is open

    let shower = HabitAnchor(name: "Before shower", sortOrder: 0, ownerID: UUID())
    let sleep = HabitAnchor(name: "Before sleep", sortOrder: 1, ownerID: UUID())

    /// `savedHabit` with every setting changed.
    var changedHabit: Habit {
        Habit(
            name: "Vitamin D",
            why: "The doctor said so",
            schedule: .timesPerWeek(5),
            skipOnFreeDays: true,
            anchor: shower,
            reminderMinutes: 9 * 60,
            secondChanceAnchor: sleep,
            secondChanceMinutes: 21 * 60,
            windowEndMinutes: 17 * 60,
            reminderLevel: .persistent,
            ownerID: UUID()
        )
    }

    @Test func anUntouchedDraftBecomesTheHabitReadAgain() {
        let opened = HabitDraft(habit: savedHabit)
        let latest = HabitDraft(habit: changedHabit)
        let draft = opened.updated(from: opened, to: latest)
        #expect(draft == latest)
        // So a tapped reminder still closes the editor.
        #expect(closesForReminder(draft, openedWith: latest))
    }

    @Test func aChangedFieldKeepsTheDraftsValueAndTheRestTakesTheNewOne() {
        let opened = HabitDraft(habit: savedHabit)
        let latest = HabitDraft(habit: changedHabit)

        /// Checks that `change` is all that is left of the draft.
        func expectKept(_ change: (inout HabitDraft) -> Void, sourceLocation: SourceLocation = #_sourceLocation) {
            var draft = opened
            change(&draft)
            var expected = latest
            change(&expected)
            #expect(draft.updated(from: opened, to: latest) == expected, sourceLocation: sourceLocation)
        }
        expectKept { $0.name = "Pills" }
        expectKept { $0.why = "" }
        expectKept { $0.anchorID = sleep.id }
        expectKept { $0.reminderMinutes = nil }
        expectKept { $0.windowEndMinutes = 12 * 60 }
        expectKept { $0.reminderLevel = .logOnly }

        // A switch has two values, so it stays apart only from an unchanged one.
        var skips = opened
        skips.skipOnFreeDays = true
        #expect(skips.updated(from: opened, to: opened).skipOnFreeDays)
    }

    @Test func theScheduleMovesAsOne() {
        let opened = HabitDraft(habit: savedHabit)
        var days = opened
        days.weekdays.insert(6)

        // A day picked here keeps the kind and the days, whatever changed there.
        let counted = days.updated(from: opened, to: HabitDraft(habit: changedHabit))
        #expect(counted.schedule == .weekdays([2, 4, 6]))
        #expect(counted.name == "Vitamin D")
        let otherDays = Habit(name: "Vitamins", schedule: .weekdays([1, 7]), ownerID: UUID())
        #expect(days.updated(from: opened, to: HabitDraft(habit: otherDays)).schedule == .weekdays([2, 4, 6]))

        // A kind picked here keeps its count.
        var count = opened
        count.scheduleKind = .timesPerWeek
        #expect(count.updated(from: opened, to: HabitDraft(habit: changedHabit)).schedule == .timesPerWeek(3))
    }

    @Test func theSecondChanceMovesAsOne() {
        let opened = HabitDraft(habit: savedHabit)
        let latest = HabitDraft(habit: changedHabit)

        // A time picked here keeps the missing anchor.
        var time = opened
        time.secondChanceMinutes = 20 * 60
        let picked = time.updated(from: opened, to: latest)
        #expect(picked.hasSecondChance)
        #expect(picked.secondChanceMinutes == 20 * 60)
        #expect(picked.secondChanceAnchorID == nil)
        #expect(picked.reminderMinutes == 9 * 60)

        // Switched off here, it stays off with its own time.
        var off = opened
        off.setSecondChance(false, clock: midnight)
        let switched = off.updated(from: opened, to: latest)
        #expect(!switched.hasSecondChance)
        #expect(switched.secondChanceMinutes == 22 * 60)
        #expect(switched.secondChanceAnchorID == nil)
    }

    /// Whether the time was only suggested comes along with the time.
    @Test func aSecondChanceReadAgainKeepsItsSavedTime() {
        let none = HabitDraft(habit: Habit(name: "Vitamins", reminderMinutes: 8 * 60, ownerID: UUID()))
        var renamed = none
        renamed.name = "Pills"
        var draft = renamed.updated(from: none, to: HabitDraft(habit: savedHabit))
        #expect(draft.hasSecondChance)
        draft.setSecondChance(false, clock: night)
        draft.setSecondChance(true, clock: night)
        #expect(draft.secondChanceMinutes == 22 * 60)
    }

    /// What was picked and put back no longer shows, so it is no change that
    /// Save could write over the other phone's.
    @Test func aScheduleOrSecondChancePutBackTakesTheNewOne() {
        let opened = HabitDraft(habit: Habit(name: "Vitamins", reminderMinutes: 8 * 60, ownerID: UUID()))
        var draft = opened
        draft.scheduleKind = .weekdays
        draft.weekdays = [3]
        draft.scheduleKind = .daily
        draft.setSecondChance(true, clock: night)
        draft.setSecondChance(false, clock: night)

        let latest = HabitDraft(habit: changedHabit)
        #expect(draft.updated(from: opened, to: latest) == latest)

        // With nothing new to take, the days picked are still there to go back to.
        #expect(draft.updated(from: opened, to: opened) == draft)
    }

    @Test func aSecondReadIsComparedWithTheFirst() {
        let opened = HabitDraft(habit: savedHabit)
        var draft = opened
        draft.name = "Pills"

        let first = HabitDraft(habit: Habit(name: "Vitamins", reminderMinutes: 9 * 60, ownerID: UUID()))
        draft = draft.updated(from: opened, to: first)
        #expect(draft.name == "Pills")
        #expect(draft.reminderMinutes == 9 * 60)
        #expect(draft.schedule == .daily)

        // 9:00 was read, not picked, so the next change replaces it too.
        draft.reminderLevel = .persistent
        let second = HabitDraft(habit: Habit(
            name: "Vitamin D",
            schedule: .weekdays([3]),
            reminderMinutes: 10 * 60,
            ownerID: UUID()
        ))
        draft = draft.updated(from: first, to: second)
        #expect(draft.name == "Pills")
        #expect(draft.reminderMinutes == 10 * 60)
        #expect(draft.schedule == .weekdays([3]))
        #expect(draft.reminderLevel == .persistent)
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
