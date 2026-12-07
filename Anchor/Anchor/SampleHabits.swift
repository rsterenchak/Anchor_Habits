//
//  SampleHabits.swift
//  Anchor
//

import Foundation

extension AnchorStore {
    static let sampleHabitNames = ["External rotations", "Fiber", "Vitamins", "LeetCode", "Workout"]

    /// The sample anchors, in the order a routine day goes through them.
    static let sampleAnchorNames = ["Before shower", "With coffee", "Before work", "During work hours", "Before sleep"]

    /// Adds the five sample habits with the anchors, reminder times and
    /// schedules the mockups show. Reuses a sample anchor that already exists.
    /// Does nothing and returns false if any habit already exists.
    @discardableResult
    func addSampleHabits(now: Date = .now) throws -> Bool {
        guard try habits().isEmpty else { return false }

        let existing = try anchors()
        var byName: [String: HabitAnchor] = [:]
        for (index, name) in Self.sampleAnchorNames.enumerated() {
            byName[name] = try existing.first { $0.name == name }
                ?? createAnchor(name: name, sortOrder: index, now: now)
        }

        // Minutes after local midnight. Habits are created a millisecond apart,
        // so sorting by createdAt keeps this order.
        func time(_ hour: Int, _ minute: Int = 0) -> Int { hour * 60 + minute }

        try createHabit(
            name: "External rotations",
            anchor: byName["Before shower"],
            reminderMinutes: time(7),
            now: now
        )
        try createHabit(
            name: "Fiber",
            anchor: byName["With coffee"],
            reminderMinutes: time(7, 30),
            secondChanceAnchor: byName["Before sleep"],
            secondChanceMinutes: time(22),
            now: now.addingTimeInterval(0.001)
        )
        try createHabit(
            name: "Vitamins",
            anchor: byName["Before work"],
            reminderMinutes: time(8, 30),
            secondChanceAnchor: byName["Before sleep"],
            secondChanceMinutes: time(22),
            now: now.addingTimeInterval(0.002)
        )
        try createHabit(
            name: "LeetCode",
            anchor: byName["During work hours"],
            reminderMinutes: time(9),
            windowEndMinutes: time(17),
            now: now.addingTimeInterval(0.003)
        )
        try createHabit(
            name: "Workout",
            schedule: .timesPerWeek(4),
            reminderLevel: .logOnly,
            now: now.addingTimeInterval(0.004)
        )
        return true
    }
}
