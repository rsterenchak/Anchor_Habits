//
//  WidgetIntents.swift
//  AnchorWidget
//
//  The widget's buttons. These intents belong to the widget target only, so
//  the system runs them in the widget's process and never launches the app.
//
//  After a button's intent finishes, the system reloads the widget that was
//  tapped, but not other Anchor widgets on the home screen. Each intent
//  therefore reloads all timelines itself.
//

import AppIntents
import Foundation
import WidgetKit

/// The Done button: checks off one habit for today.
struct CheckOffIntent: AppIntent {
    static var title: LocalizedStringResource { "Mark Habit Done" }
    static var isDiscoverable: Bool { false }

    /// The habit the widget was showing when the button was tapped.
    @Parameter(title: "Habit ID")
    var habitID: String

    init() {}

    init(habitID: UUID) {
        self.habitID = habitID.uuidString
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let id = UUID(uuidString: habitID) else { return .result() }
        let store = AnchorStore(container: try AnchorPersistence.makeContainer())
        try store.checkOff(habitID: id)
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

/// The Undo button: undoes today's most recent check-off.
struct UndoCheckOffIntent: AppIntent {
    static var title: LocalizedStringResource { "Undo Last Check-Off" }
    static var isDiscoverable: Bool { false }

    @MainActor
    func perform() async throws -> some IntentResult {
        let store = AnchorStore(container: try AnchorPersistence.makeContainer())
        try store.undoMostRecent(on: DayKey.string(for: .now))
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}
