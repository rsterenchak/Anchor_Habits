//
//  AnchorWidget.swift
//  AnchorWidget
//
//  Created by Robert Sterenchak on 12/6/26.
//
//  Plumbing only: the count, the next habit with a Done button, and Undo,
//  all through the shared store. Not the real widget layout.
//

import WidgetKit
import SwiftUI
import AppIntents

struct StatusEntry: TimelineEntry {
    let date: Date
    /// Nil when the shared store could not be read.
    let status: DayStatus?
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> StatusEntry {
        StatusEntry(
            date: .now,
            status: DayStatus(progress: DayProgress(done: 0, total: 0), nextHabit: nil, canUndo: false)
        )
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (StatusEntry) -> Void) {
        Task { @MainActor in
            completion(Self.currentEntry())
        }
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<StatusEntry>) -> Void) {
        Task { @MainActor in
            let entry = Self.currentEntry()
            // "Today" changes at midnight, so read again then. The timeline
            // also reloads after each button tap and each write in the app.
            let calendar = Calendar.current
            let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: entry.date))
                ?? entry.date.addingTimeInterval(3600)
            completion(Timeline(entries: [entry], policy: .after(midnight)))
        }
    }

    /// Reads today's status from the App Group store.
    ///
    /// Opens a new container for each read, so a widget process that stays
    /// alive between reloads never answers from objects it cached earlier.
    @MainActor
    private static func currentEntry(now: Date = .now) -> StatusEntry {
        let status = try? AnchorStore(container: AnchorPersistence.makeContainer())
            .status(on: DayKey.string(for: now))
        return StatusEntry(date: now, status: status)
    }
}

struct AnchorWidgetEntryView: View {
    var entry: Provider.Entry

    var body: some View {
        if let status = entry.status {
            VStack {
                Text("\(status.progress.done) of \(status.progress.total) done today")
                if let next = status.nextHabit {
                    HStack {
                        Text(next.name)
                        Button("Done", intent: CheckOffIntent(habitID: next.id))
                    }
                } else if status.progress.total > 0 {
                    Text("All done")
                } else {
                    Text("No habits yet")
                }
                if status.canUndo {
                    Button("Undo", intent: UndoCheckOffIntent())
                }
            }
            // Swap to the new entry without animating. With the default
            // animation, the simulator kept drawing the old text over the new
            // buttons after a tap.
            .contentTransition(.identity)
            .transaction { $0.animation = nil }
        } else {
            Text("Could not read habits")
        }
    }
}

struct AnchorWidget: Widget {
    let kind: String = "AnchorWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: Provider()) { entry in
            AnchorWidgetEntryView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .supportedFamilies([.systemMedium])
    }
}

#Preview(as: .systemMedium) {
    AnchorWidget()
} timeline: {
    StatusEntry(
        date: .now,
        status: DayStatus(
            progress: DayProgress(done: 1, total: 5),
            nextHabit: HabitSummary(id: UUID(), name: "Fiber"),
            canUndo: true
        )
    )
    StatusEntry(
        date: .now,
        status: DayStatus(progress: DayProgress(done: 5, total: 5), nextHabit: nil, canUndo: true)
    )
    StatusEntry(date: .now, status: nil)
}
