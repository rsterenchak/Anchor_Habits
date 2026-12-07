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
    @Environment(\.scenePhase) private var scenePhase
    @State private var store: AnchorStore
    @State private var today = DayKey.string(for: .now)
    @State private var hasLeftForeground = false
    @State private var reloadError: String?

    init(store: AnchorStore) {
        _store = State(initialValue: store)
    }

    var body: some View {
        VStack {
            if let reloadError {
                Text(reloadError)
            }
            HabitList(store: store, day: today)
                .modelContainer(store.container)
                // A new store means a new context, so rebuild the list's queries.
                .id(ObjectIdentifier(store))
        }
        .onChange(of: scenePhase) { old, new in
            if old == .active {
                hasLeftForeground = true
            }
            if new == .active, hasLeftForeground {
                hasLeftForeground = false
                reloadFromDisk()
            }
        }
    }

    /// Runs each time the app returns to the foreground.
    ///
    /// The widget writes to the store from its own process, and this
    /// process's context is not told. Opening a new container, as the widget
    /// does for each read, shows what is on disk now. The app can also sit in
    /// memory past midnight, so the day is read again too.
    private func reloadFromDisk() {
        today = DayKey.string(for: .now)
        do {
            store = AnchorStore(container: try AnchorPersistence.makeContainer())
            reloadError = nil
        } catch {
            reloadError = "Could not reload habits. \(error.localizedDescription)"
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
}
