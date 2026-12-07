//
//  ContentView.swift
//  Anchor
//
//  Created by Robert Sterenchak on 12/6/26.
//
//  Plumbing only: a plain list that proves the shared store works. Not the
//  Today screen.
//

import SwiftUI
import SwiftData
import WidgetKit

struct ContentView: View {
    let store: AnchorStore

    @Environment(\.scenePhase) private var scenePhase
    @State private var today = DayKey.string(for: .now)

    var body: some View {
        HabitList(store: store, day: today)
            .onChange(of: scenePhase) { _, phase in
                // The app can sit in memory past midnight.
                if phase == .active {
                    today = DayKey.string(for: .now)
                }
            }
    }
}

private struct HabitList: View {
    let store: AnchorStore
    let day: String

    @Query private var habits: [Habit]
    @Query private var completions: [Completion]
    @State private var errorMessage: String?

    init(store: AnchorStore, day: String) {
        self.store = store
        self.day = day
        _habits = Query(filter: #Predicate<Habit> { $0.deletedAt == nil }, sort: \.createdAt)
        _completions = Query(filter: #Predicate<Completion> { $0.day == day && $0.deletedAt == nil })
    }

    var body: some View {
        List {
            if habits.isEmpty {
                Button("Add sample habits") {
                    write { try store.addSampleHabits() }
                }
            }
            ForEach(habits) { habit in
                Toggle(habit.name, isOn: Binding(
                    get: { completion(of: habit) != nil },
                    set: { isDone in setDone(isDone, habit) }
                ))
            }
            if let errorMessage {
                Text(errorMessage)
            }
        }
    }

    private func completion(of habit: Habit) -> Completion? {
        completions.first { $0.habit?.id == habit.id }
    }

    private func setDone(_ isDone: Bool, _ habit: Habit) {
        write {
            if isDone {
                // The slot is always primary here. Picking the real slot needs
                // day types and reminder times, which this screen does not have.
                try store.recordCompletion(of: habit, slot: .primary, day: day)
            } else if let completion = completion(of: habit) {
                try store.undo(completion)
            }
        }
    }

    /// Runs a store write, then reloads the widget so its count follows.
    private func write(_ change: () throws -> Void) {
        do {
            try change()
            errorMessage = nil
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

#Preview {
    let store = AnchorStore(container: try! AnchorPersistence.makeContainer(inMemory: true))
    ContentView(store: store)
        .modelContainer(store.container)
}
