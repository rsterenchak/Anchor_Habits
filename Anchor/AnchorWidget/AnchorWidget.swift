//
//  AnchorWidget.swift
//  AnchorWidget
//
//  Created by Robert Sterenchak on 12/6/26.
//
//  Plumbing only: one line read from the shared store. Not the real widget
//  layout.
//

import WidgetKit
import SwiftUI

struct ProgressEntry: TimelineEntry {
    let date: Date
    /// Nil when the shared store could not be read.
    let progress: DayProgress?
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> ProgressEntry {
        ProgressEntry(date: .now, progress: DayProgress(done: 0, total: 0))
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (ProgressEntry) -> Void) {
        Task { @MainActor in
            completion(Self.currentEntry())
        }
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<ProgressEntry>) -> Void) {
        Task { @MainActor in
            let entry = Self.currentEntry()
            // "Today" changes at midnight, so read again then. The app also
            // reloads the timeline whenever a check-off changes.
            let calendar = Calendar.current
            let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: entry.date))
                ?? entry.date.addingTimeInterval(3600)
            completion(Timeline(entries: [entry], policy: .after(midnight)))
        }
    }

    /// Reads today's count from the App Group store.
    ///
    /// Opens a new container for each read, so a widget process that stays
    /// alive between reloads never answers from objects it cached earlier.
    @MainActor
    private static func currentEntry(now: Date = .now) -> ProgressEntry {
        let progress = try? AnchorStore(container: AnchorPersistence.makeContainer())
            .progress(on: DayKey.string(for: now))
        return ProgressEntry(date: now, progress: progress)
    }
}

struct AnchorWidgetEntryView: View {
    var entry: Provider.Entry

    var body: some View {
        if let progress = entry.progress {
            Text("\(progress.done) of \(progress.total) done today")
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
    }
}

#Preview(as: .systemSmall) {
    AnchorWidget()
} timeline: {
    ProgressEntry(date: .now, progress: DayProgress(done: 1, total: 5))
    ProgressEntry(date: .now, progress: nil)
}
