//
//  LockFace.swift
//  Shared (Anchor app and AnchorWidgetExtension)
//
//  What the widget's three Lock Screen sizes show, from
//  docs/mockups/widget-lock-screen.html, worked out here so it can be tested.
//  The widget's views only draw it.
//

import Foundation

/// The content of the wide, circle and inline Lock Screen faces.
nonisolated struct LockFace: Equatable, Sendable {
    /// A mark drawn in place of a count or beside a message.
    enum Mark: Equatable, Sendable {
        case check
        case dash
        case pause
        /// The habits could not be read.
        case warning
    }

    /// The wide face (`accessoryRectangular`).
    enum Wide: Equatable, Sendable {
        /// The next open habit, with a button that checks it off.
        case next(habitID: UUID, name: String, detail: String)
        /// Text with no button: nothing is left to check off.
        case message(mark: Mark, title: String, detail: String?)
    }

    /// The circle (`accessoryCircular`).
    enum Dial: Equatable, Sendable {
        /// A ring filled to the share done, around the done count.
        case progress(done: Int, total: Int)
        /// A mark with no count. The ring is drawn, full, only for `.check`.
        case mark(Mark)

        /// How much of the ring is filled, from 0 to 1, or nil for no ring.
        var ringShare: Double? {
            switch self {
            case .progress(let done, let total): total == 0 ? 0 : Double(done) / Double(total)
            case .mark(.check): 1
            case .mark: nil
            }
        }
    }

    let wide: Wide
    let dial: Dial
    /// What VoiceOver reads for the circle.
    let dialLabel: String
    /// The line above the clock (`accessoryInline`).
    let line: String

    /// `status` is nil when the shared store could not be read. `today` is
    /// today's `DayKey`, which the day a pause ends is named from.
    init(status: TodayStatus?, today: String, calendar: Calendar = .current) {
        guard let status else {
            let text = "Could not read habits"
            wide = .message(mark: .warning, title: text, detail: nil)
            dial = .mark(.warning)
            dialLabel = text
            line = text
            return
        }

        if status.showsPausedFace, let pause = status.pause {
            let title = PauseSummary.widgetLabel(reason: nil)
            let back = PauseSummary.widgetHeadline(lastDay: pause.lastDay, today: today, calendar: calendar)
            wide = .message(mark: .pause, title: title, detail: back)
            dial = .mark(.pause)
            line = "\(title) · \(back)"
            dialLabel = line
            return
        }

        let done = status.doneCount
        let total = status.habits.count
        guard total > 0 else {
            let text = "Nothing due today"
            wide = .message(mark: .dash, title: text, detail: nil)
            dial = .mark(.dash)
            dialLabel = text
            line = text
            return
        }

        dialLabel = "\(done) of \(total) \(total == 1 ? "habit" : "habits") done"
        if let next = status.next {
            wide = .next(
                habitID: next.id,
                name: next.name,
                detail: status.dayType == .routine ? "\(done) of \(total) done" : "\(total - done) left today"
            )
            dial = .progress(done: done, total: total)
            line = "\(done) of \(total) · \(next.name)"
        } else if status.skippedCount > 0 {
            wide = .message(mark: .dash, title: status.nothingNextTitle, detail: "\(done) of \(total) done")
            dial = .progress(done: done, total: total)
            line = "\(done) of \(total) done today"
        } else {
            wide = .message(mark: .check, title: "All done", detail: "\(done) of \(total) today")
            dial = .mark(.check)
            line = total == 1 ? "Done for today" : "All \(total) done today"
        }
    }
}
