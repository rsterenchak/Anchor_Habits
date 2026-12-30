//
//  PauseEdit.swift
//  Anchor
//
//  What saving the pause sheet does to the stored pauses, apart from the
//  sheet so the tests can call it.
//

import Foundation

@MainActor
enum PauseEdit {
    /// The habits of `habits` that `pause` covers.
    static func covered(by pause: HabitPause, among habits: [Habit]) -> Set<UUID> {
        let ids = Set(habits.map(\.id))
        return pause.coversAllHabits ? ids : ids.intersection(pause.habitIDs)
    }

    /// Saves the sheet's choices: `editing` changed, or a new pause when it
    /// is nil. `checked` are the ids of the habits to pause, out of `habits`,
    /// every live habit.
    ///
    /// The days before today keep the pause they had. When `editing` began
    /// before today and its habits changed, it ends yesterday and a new pause
    /// with these choices starts today. An edit's last day is today at the
    /// earliest.
    ///
    /// If the new pause can't be saved after the old one was ended, calling
    /// this again with the same `editing` adds it from today.
    static func save(
        editing: HabitPause?,
        firstDay: String,
        lastDay: String,
        reason: PauseReason?,
        checked: Set<UUID>,
        habits: [Habit],
        store: AnchorStore,
        now: Date = .now
    ) throws {
        let habitIDs = habits.map(\.id).filter(checked.contains)
        let today = store.dayKey(for: now)
        var first = firstDay
        var last = lastDay
        if let editing, editing.firstDay < today {
            last = max(lastDay, today)
            let hasEnded = editing.lastDay < today
            if hasEnded || Set(habitIDs) != covered(by: editing, among: habits) {
                // Ending it again would end the new pause of a failed save.
                if !hasEnded { try store.endPause(now: now) }
                first = today
            }
        }
        try store.setPause(
            firstDay: first,
            lastDay: last,
            reason: reason,
            coversAllHabits: !habits.isEmpty && habitIDs.count == habits.count,
            habitIDs: habitIDs,
            now: now
        )
    }
}
