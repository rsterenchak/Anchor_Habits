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
}
