//
//  SampleHabits.swift
//  Anchor
//

import Foundation

extension AnchorStore {
    static let sampleHabitNames = ["External rotations", "Fiber", "Vitamins", "LeetCode", "Workout"]

    /// Adds the five sample habits, all every-day with default settings.
    /// Does nothing and returns false if any habit already exists.
    @discardableResult
    func addSampleHabits(now: Date = .now) throws -> Bool {
        guard try habits().isEmpty else { return false }
        for (index, name) in Self.sampleHabitNames.enumerated() {
            // A millisecond apart, so sorting by createdAt keeps this order.
            try createHabit(name: name, now: now.addingTimeInterval(Double(index) / 1000))
        }
        return true
    }
}
