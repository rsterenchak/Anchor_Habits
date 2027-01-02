//
//  AnchorWidget.swift
//  AnchorWidget
//
//  Created by Robert Sterenchak on 12/6/26.
//
//  The home-screen widget, medium and small. A routine day shows the next
//  habit in routine order; a free day shows the habits not done yet as a
//  checklist.
//  The routine day's skip button moves on to the next habit without checking
//  one off.
//  The medium size adds the undo chip and the Routine | Free day switch. When nothing
//  is due and a pause covers today, both sizes show the paused face instead.
//  While the buttons are locked (`WidgetLock`), every button of these faces
//  only unlocks them.
//
//  The three Lock Screen sizes (accessory families) are drawn from `LockFace`.
//

import WidgetKit
import SwiftUI
import AppIntents

struct StatusEntry: TimelineEntry {
    let date: Date
    /// Nil when the shared store could not be read.
    let status: TodayStatus?
    /// Turns `date` into the app's day, with the stored day-start time.
    var clock: DayClock = .current()
    /// Whether the Home Screen faces' buttons only unlock.
    var isLocked = false
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> StatusEntry {
        StatusEntry(date: .now, status: .sampleRoutine)
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (StatusEntry) -> Void) {
        Task { @MainActor in
            completion(Self.entry())
        }
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<StatusEntry>) -> Void) {
        Task { @MainActor in
            await Self.syncWithAccount()
            let isSignedIn = await WidgetDownload.shared.isSignedIn()
            let entry = Self.entry()
            // The timeline also reloads after each button tap and each write
            // in the app.
            let reload = WidgetReload(
                after: entry.date, dayEnd: entry.clock.endOfDay(for: entry.date), isSignedIn: isSignedIn
            )
            var entries = [entry]
            if let nextDay = reload.nextDayEntryDate { entries.append(Self.entry(at: nextDay)) }
            if let relock = WidgetLock.relockDate(at: entry.date) {
                // The entry on screen by then, which is the coming day's when
                // the unlocked minute runs past the day's end.
                let shown = entries.last { $0.date <= relock } ?? entry
                entries.append(StatusEntry(date: relock, status: shown.status, clock: shown.clock, isLocked: true))
                entries.sort { $0.date < $1.date }
            }
            completion(Timeline(entries: entries, policy: .after(reload.date)))
        }
    }

    /// Takes what changed on the account into the store, plans the reminders
    /// again, and sends what a tap could not. Does nothing while the reads are
    /// held off, so the reload that shows a tap never waits on the network;
    /// that tap's own intent plans the reminders and sends what is left.
    @MainActor
    private static func syncWithAccount() async {
        guard !WidgetDownload.shared.isHeldOff,
              let store = try? AnchorStore(container: AnchorPersistence.makeContainer())
        else { return }
        let start = Date.now
        let changedRecords = await WidgetDownload.shared.run(in: store)
        // Also when nothing came down or no one is signed in: the plan reaches
        // only some days ahead, and the app may stay closed for longer.
        await ReminderScheduler.refreshAndWait(store: store, askPermission: false)
        if changedRecords {
            // For the other faces. They find the reads held off.
            WidgetCenter.shared.reloadAllTimelines()
            // A duplicate the download retired is soft-deleted, which the
            // account does not know yet.
            await WidgetUpload.shared.send(from: store, changedSince: start)
        } else if WidgetUpload.shared.hasUnsent {
            await WidgetUpload.shared.send(from: store, changedSince: start)
        }
    }

    /// Reads the status at `date`, now or the coming day's start, from the
    /// App Group store.
    ///
    /// Opens a new container for each read, so a widget process that stays
    /// alive between reloads never answers from objects it cached earlier.
    @MainActor
    private static func entry(at date: Date = .now) -> StatusEntry {
        let clock = DayClock.current()
        let status = try? AnchorStore(container: AnchorPersistence.makeContainer(), dayStartMinutes: clock.dayStartMinutes)
            .todayStatus(at: date)
        return StatusEntry(date: date, status: status, clock: clock, isLocked: WidgetLock.isLocked(at: date))
    }
}

// MARK: Look

private enum Palette {
    static let card = Color(red: 0x15 / 255, green: 0x18 / 255, blue: 0x1c / 255)
    static let chip = Color(red: 0x1f / 255, green: 0x24 / 255, blue: 0x29 / 255)
    static let text = Color(red: 0xf2 / 255, green: 0xf4 / 255, blue: 0xf5 / 255)
    static let secondary = Color(red: 0xa3 / 255, green: 0xab / 255, blue: 0xb3 / 255)
    static let line = Color(red: 0x4a / 255, green: 0x52 / 255, blue: 0x5b / 255)
    static let accent = Color(red: 0x4a / 255, green: 0xde / 255, blue: 0x80 / 255)
}

private struct IsLockedKey: EnvironmentKey {
    static let defaultValue = false
}

private extension EnvironmentValues {
    /// Whether the face's buttons are locked, from the entry on screen.
    var isLocked: Bool {
        get { self[IsLockedKey.self] }
        set { self[IsLockedKey.self] = newValue }
    }
}

/// A button of a Home Screen face. On a locked face it only unlocks, so give
/// every button of those faces this type and no plain `Button`.
private struct FaceButton<Intent: AppIntent, Content: View>: View {
    let intent: Intent
    /// What VoiceOver reads when unlocked. Nil reads the button's own text.
    var spokenLabel: String?
    @ViewBuilder let content: Content

    @Environment(\.isLocked) private var isLocked

    var body: some View {
        if isLocked {
            Button(intent: UnlockWidgetIntent()) { content }
                .buttonStyle(.plain)
                .accessibilityLabel("Unlock widget buttons")
        } else if let spokenLabel {
            Button(intent: intent) { content }
                .buttonStyle(.plain)
                .accessibilityLabel(spokenLabel)
        } else {
            Button(intent: intent) { content }
                .buttonStyle(.plain)
        }
    }
}

/// The small uppercase label at the top of each face.
private struct Eyebrow: View {
    let text: String
    var color: Color = Palette.secondary
    /// How far the label shrinks before it is cut.
    var minimumScale: CGFloat = 1

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .bold))
            .tracking(0.66)
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(minimumScale)
    }
}

/// A checklist circle, filled green with a tick when done. On a locked face
/// an open one is a padlock in the same space.
private struct CheckCircle: View {
    let isDone: Bool

    @Environment(\.isLocked) private var isLocked

    var body: some View {
        ZStack {
            if isLocked && !isDone {
                Image(systemName: "lock.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.secondary)
            } else {
                Circle()
                    .strokeBorder(isDone ? Palette.accent : Palette.secondary, lineWidth: 2)
                    .background(Circle().fill(isDone ? Palette.accent : .clear))
            }
            if isDone {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(Palette.card)
            }
        }
        .frame(width: 20, height: 20)
    }
}

/// The two-part Routine | Free control at the right end of the medium
/// faces' bottom row. Today's day type is lit and is not a button; the other
/// segment switches today to it.
private struct DaySwitch: View {
    let today: DayType

    @Environment(\.isLocked) private var isLocked

    static let width: CGFloat = 140
    static let height: CGFloat = 36

    var body: some View {
        HStack(spacing: 0) {
            segment(.routine)
            segment(.free)
        }
        .padding(3)
        // 36 high, or less in the free-day grid's bottom row on shorter
        // widgets, where every row shrinks.
        .frame(width: Self.width)
        .frame(maxHeight: Self.height)
        .background(RoundedRectangle(cornerRadius: 10).fill(Palette.chip))
    }

    private static func title(_ dayType: DayType) -> String {
        dayType == .routine ? "Routine" : "Free"
    }

    @ViewBuilder
    private func segment(_ dayType: DayType) -> some View {
        if dayType == today {
            Text(Self.title(dayType))
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(isLocked ? Palette.secondary : Palette.text)
                .lineLimit(1)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 7).fill(Palette.line))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(dayType == .routine ? "Routine day, selected" : "Free day, selected")
        } else {
            FaceButton(
                intent: SetDayTypeIntent(dayType),
                spokenLabel: dayType == .routine ? "Switch to routine day" : "Switch to free day"
            ) {
                Text(Self.title(dayType))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
        }
    }
}

/// The chip that takes back today's most recent check-off or skip.
private struct UndoChip: View {
    /// "Undo Fiber" or "Unskip Vitamins".
    let label: String
    /// The id of the act the label names, the only one a tap takes back.
    let actID: UUID?
    /// Whether the chip fills the width offered, as a grid cell does.
    var fillsWidth = false

    @Environment(\.isLocked) private var isLocked

    var body: some View {
        FaceButton(intent: UndoCheckOffIntent(actID: actID)) {
            Label(label, systemImage: "arrow.uturn.backward")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isLocked ? Palette.secondary : Palette.text)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(maxWidth: fillsWidth ? .infinity : nil, maxHeight: 36, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Palette.chip))
        }
    }
}

/// "before work", or "any time" for a habit with no anchor.
private func anchorLabel(_ habit: TodayHabit) -> String {
    (habit.anchorName ?? "Any time").lowercased()
}

// MARK: Routine day

/// The button beside the check that skips the habit on screen for today. The
/// medium face draws it as a circle, the small one as a rounded square.
private struct SkipButton<Outline: Shape>: View {
    let habit: TodayHabit
    let outline: Outline

    @Environment(\.isLocked) private var isLocked

    var body: some View {
        FaceButton(intent: SkipHabitIntent(habitID: habit.id), spokenLabel: "Skip \(habit.name) today") {
            Image(systemName: "forward.end.fill")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(isLocked ? Palette.secondary : Palette.text)
                .frame(width: 44, height: 44)
                .background(outline.fill(Palette.chip))
                .contentShape(outline)
        }
    }
}

/// One of the medium face's progress bars: green when done, an empty dashed
/// outline when skipped.
private struct ProgressBarView: View {
    let bar: ProgressBar

    var body: some View {
        Group {
            switch bar {
            case .done: Capsule().fill(Palette.accent)
            case .skipped: Capsule().strokeBorder(Palette.secondary, style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
            case .open: Capsule().fill(Palette.line)
            }
        }
        .frame(height: 6)
    }
}

private struct RoutineMediumFace: View {
    let status: TodayStatus

    @Environment(\.isLocked) private var isLocked

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                if let next = status.next {
                    VStack(alignment: .leading, spacing: 4) {
                        Eyebrow(text: "Now · \(anchorLabel(next))", color: Palette.accent, minimumScale: 0.8)
                        Text(next.name)
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(Palette.text)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        Text(next.streakLine)
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .accessibilityLabel(next.spokenStreakLine)
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 8) {
                        SkipButton(habit: next, outline: Circle())
                        FaceButton(intent: CheckOffIntent(habitID: next.id), spokenLabel: "Mark \(next.name) done") {
                            Image(systemName: isLocked ? "lock.fill" : "checkmark")
                                .font(.system(size: 26, weight: .heavy))
                                .foregroundStyle(isLocked ? Palette.text : Palette.card)
                                .frame(width: 60, height: 60)
                                .background(Circle().fill(isLocked ? Palette.chip : Palette.accent))
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Eyebrow(text: "Routine day")
                        Text(status.nothingNextTitle)
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(Palette.text)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                    Spacer(minLength: 0)
                }
            }
            .frame(maxHeight: .infinity)

            if !status.habits.isEmpty {
                HStack(spacing: 10) {
                    HStack(spacing: 4) {
                        ForEach(Array(status.progressBars.enumerated()), id: \.offset) { _, bar in
                            ProgressBarView(bar: bar)
                        }
                    }
                    Text("\(status.doneCount) of \(status.habits.count)")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Palette.secondary)
                }
                .padding(.bottom, 10)
            }

            HStack(spacing: 8) {
                if let undoLabel = status.undoLabel {
                    UndoChip(label: undoLabel, actID: status.undoID)
                }
                Spacer(minLength: 0)
                DaySwitch(today: .routine)
            }
            .frame(height: 36)
        }
    }
}

private struct RoutineSmallFace: View {
    let status: TodayStatus

    @Environment(\.isLocked) private var isLocked

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let next = status.next {
                VStack(alignment: .leading, spacing: 4) {
                    Eyebrow(text: "Now", color: Palette.accent)
                    Text(next.name)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(Palette.text)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                    Text(anchorLabel(next))
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                HStack(spacing: 8) {
                    SkipButton(habit: next, outline: RoundedRectangle(cornerRadius: 12))
                    FaceButton(intent: CheckOffIntent(habitID: next.id), spokenLabel: "Mark \(next.name) done") {
                        doneLabel
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(isLocked ? Palette.text : Palette.card)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(
                                RoundedRectangle(cornerRadius: 12).fill(isLocked ? Palette.chip : Palette.accent)
                            )
                    }
                }
            } else {
                Eyebrow(text: "Routine day")
                Spacer(minLength: 0)
                Text(status.nothingNextTitle)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(Palette.text)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                if !status.habits.isEmpty {
                    Text("\(status.doneCount) of \(status.habits.count) done")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.secondary)
                }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var doneLabel: some View {
        if isLocked {
            HStack(spacing: 5) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 12, weight: .bold))
                // Shrinks on the narrowest widgets, where it only just fits.
                Text("Unlock")
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 6)
        } else {
            Text("Done")
        }
    }
}

// MARK: Free day

/// The medium free-day face: the habits not done yet in a 2×3 grid, with Undo
/// and the switch in the bottom row. `FreeDayGrid` decides what each cell holds.
private struct FreeMediumFace: View {
    let status: TodayStatus
    /// The calendar date today is named for.
    let date: Date

    var body: some View {
        let grid = FreeDayGrid(status: status)
        let columns = FreeDayGrid.columns
        let bottomRow = FreeDayGrid.rows - 1

        VStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Eyebrow(text: "\(date.formatted(.dateTime.weekday(.wide))) · free day")
                Spacer(minLength: 4)
                Text("\(status.doneCount) of \(status.habits.count) done")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.accent)
            }
            .padding(.horizontal, 2)

            if let message = grid.message {
                Text(message)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .padding(.leading, 2)
                row(bottomRow, of: grid, columns: columns)
            } else {
                // Each row shrinks below 36 points on shorter widgets.
                VStack(spacing: 6) {
                    ForEach(0..<FreeDayGrid.rows, id: \.self) { rowIndex in
                        row(rowIndex, of: grid, columns: columns)
                    }
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
    }

    /// A row of the grid. In the bottom row the day switch keeps its fixed
    /// width and the cell to its left takes the rest of the row.
    private func row(_ rowIndex: Int, of grid: FreeDayGrid, columns: Int) -> some View {
        HStack(spacing: 6) {
            ForEach(0..<columns, id: \.self) { column in
                cell(grid.cells[rowIndex * columns + column])
            }
        }
        .frame(maxHeight: 36)
    }

    @ViewBuilder
    private func cell(_ cell: FreeDayCell) -> some View {
        switch cell {
        case .habit(let habit):
            FreeDayRow(habit: habit)
        case .undo(let habitName):
            UndoChip(label: "Undo \(habitName)", actID: status.undoID, fillsWidth: true)
        case .daySwitch:
            DaySwitch(today: .free)
        case .empty:
            Color.clear.frame(maxWidth: .infinity)
        }
    }
}

/// A checklist row for a habit not done yet. Tapping it checks it off.
private struct FreeDayRow: View {
    let habit: TodayHabit

    var body: some View {
        FaceButton(intent: CheckOffIntent(habitID: habit.id), spokenLabel: "Mark \(habit.name) done") {
            HStack(spacing: 8) {
                CheckCircle(isDone: false)
                // The first layout whose full name fits wins: full size with
                // the streak, then 85% with the streak, then the name alone.
                // A times-per-week count stays in the last layout too, since
                // the widget shows it nowhere else.
                ViewThatFits(in: .horizontal) {
                    nameAndStreak(nameSize: Self.nameSize, showsStreak: true)
                    nameAndStreak(nameSize: Self.nameSize * Self.minimumNameScale, showsStreak: true)
                    nameAndStreak(nameSize: Self.nameSize, showsStreak: habit.week != nil)
                }
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 10).fill(Palette.chip))
        }
    }

    private static let nameSize: CGFloat = 13
    /// How far the name shrinks before it truncates.
    private static let minimumNameScale: CGFloat = 0.85

    private func nameAndStreak(nameSize: CGFloat, showsStreak: Bool) -> some View {
        HStack(spacing: 8) {
            Text(habit.name)
                .font(.system(size: nameSize, weight: .semibold))
                .foregroundStyle(Palette.text)
                .lineLimit(1)
                .minimumScaleFactor(Self.minimumNameScale)
            Spacer(minLength: 0)
            if showsStreak, let shortStreak = habit.shortStreak {
                Text(shortStreak)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }
}

private struct FreeSmallFace: View {
    let status: TodayStatus

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Eyebrow(text: "Free day")
            Spacer(minLength: 0)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(status.doneCount)")
                    .font(.system(size: 40, weight: .bold))
                    .foregroundStyle(Palette.accent)
                Text("of \(status.habits.count) done")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 0)
            if let next = status.next {
                FaceButton(intent: CheckOffIntent(habitID: next.id), spokenLabel: "Mark \(next.name) done") {
                    HStack(spacing: 10) {
                        CheckCircle(isDone: false)
                        Text(next.name)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Palette.text)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Palette.chip))
                }
            } else {
                Text(status.habits.isEmpty ? "Nothing due today" : "All done")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Palette.secondary)
                    .frame(height: 44, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: Paused

/// The paused face from docs/mockups/widget-paused.html: no habit is due and
/// a pause covers today. The medium size adds the reason, how many habits are
/// paused and "End pause now"; the small size has no button.
private struct PausedFace: View {
    let pause: TodayPause
    /// Today's `DayKey`.
    let today: String
    let isSmall: Bool

    @Environment(\.isLocked) private var isLocked

    var body: some View {
        let details = VStack(alignment: .leading, spacing: 4) {
            Eyebrow(text: PauseSummary.widgetLabel(reason: isSmall ? nil : pause.reason))
            Text(PauseSummary.widgetHeadline(lastDay: pause.lastDay, today: today))
                .font(.system(size: isSmall ? 22 : 28, weight: .bold))
                .foregroundStyle(Palette.text)
                .lineLimit(isSmall ? 2 : 1)
                .minimumScaleFactor(0.6)
            Text(isSmall
                 ? "Streaks are held."
                 : PauseSummary.widgetDetail(habitCount: pause.habitCount, coversAllHabits: pause.coversAllHabits))
                .font(.system(size: 12))
                .foregroundStyle(Palette.secondary)
                .lineLimit(isSmall ? 2 : 1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        if isSmall {
            details
                .frame(maxHeight: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                details
                    .frame(maxHeight: .infinity)
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    FaceButton(intent: EndPauseIntent()) {
                        Text("End pause now")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(isLocked ? Palette.secondary : Palette.text)
                            .lineLimit(1)
                            .padding(.horizontal, 12)
                            .frame(maxHeight: 36)
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.line, lineWidth: 1))
                    }
                }
                .frame(height: 36)
            }
        }
    }
}

// MARK: Lock Screen

// The faces from docs/mockups/widget-lock-screen.html. The Lock Screen draws
// widgets in one color, so these use the primary and secondary styles and the
// system's accessory background, never `Palette`.

/// A `LockFace.Mark` as a symbol.
private struct LockMark: View {
    let mark: LockFace.Mark
    let size: CGFloat

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size, weight: .heavy))
            .foregroundStyle(mark == .dash ? .secondary : .primary)
    }

    private var symbol: String {
        switch mark {
        case .check: "checkmark"
        case .dash: "minus"
        case .pause: "pause"
        case .warning: "exclamationmark"
        }
    }
}

/// A mark in a filled circle, 46 points across.
private struct LockDisc: View {
    let mark: LockFace.Mark

    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            LockMark(mark: mark, size: 19)
        }
        .frame(width: 46, height: 46)
        .clipShape(Circle())
    }
}

private struct LockWideFace: View {
    let face: LockFace.Wide

    var body: some View {
        switch face {
        case .next(let habitID, let name, let detail):
            HStack(spacing: 8) {
                text(title: name, detail: detail)
                // Never locked: iOS holds it until the phone is unlocked.
                Button(intent: CheckOffIntent(habitID: habitID, skipsLock: true)) {
                    LockDisc(mark: .check)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Mark \(name) done")
            }
            .frame(maxHeight: .infinity)
        case .message(let mark, let title, let detail):
            HStack(spacing: 10) {
                LockDisc(mark: mark)
                    .accessibilityHidden(true)
                text(title: title, detail: detail)
            }
            .frame(maxHeight: .infinity)
        }
    }

    private func text(title: String, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            if let detail {
                Text(detail)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct LockCircleFace: View {
    let face: LockFace

    private static let ringWidth: CGFloat = 5
    /// From the circle's edge to the middle of the ring.
    private static let ringInset: CGFloat = 6

    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
                .clipShape(Circle())
            if let share = face.dial.ringShare {
                Circle()
                    .inset(by: Self.ringInset)
                    .stroke(.secondary.opacity(0.4), lineWidth: Self.ringWidth)
                Circle()
                    .inset(by: Self.ringInset)
                    .trim(from: 0, to: share)
                    .stroke(.primary, style: StrokeStyle(lineWidth: Self.ringWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            switch face.dial {
            case .progress(let done, let total):
                VStack(spacing: 0) {
                    Text("\(done)")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.primary)
                    Text("of \(total)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(Self.ringInset + Self.ringWidth)
            case .mark(let mark):
                LockMark(mark: mark, size: 22)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(face.dialLabel)
    }
}

private extension WidgetFamily {
    var isLockScreen: Bool {
        switch self {
        case .accessoryRectangular, .accessoryCircular, .accessoryInline: true
        default: false
        }
    }
}

// MARK: Entry view

struct AnchorWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    var entry: Provider.Entry

    var body: some View {
        Group {
            if family.isLockScreen {
                lockScreenFace
            } else {
                homeScreenFace
                    .padding(14)
                    .environment(\.isLocked, entry.isLocked)
            }
        }
        // Swap to the new entry without animating. With the default
        // animation, the simulator kept drawing the old text over the new
        // buttons after a tap.
        .contentTransition(.identity)
        .transaction { $0.animation = nil }
        // iOS 17 requires a container background in every family, so the Lock
        // Screen sizes declare an empty one.
        .containerBackground(for: .widget) {
            if !family.isLockScreen {
                Palette.card
            }
        }
    }

    @ViewBuilder
    private var lockScreenFace: some View {
        let face = LockFace(status: entry.status, today: entry.clock.dayKey(for: entry.date))
        switch family {
        case .accessoryCircular:
            LockCircleFace(face: face)
        case .accessoryInline:
            Text(face.line)
        default:
            LockWideFace(face: face.wide)
        }
    }

    private var homeScreenFace: some View {
        Group {
            if let status = entry.status, status.showsPausedFace, let pause = status.pause {
                PausedFace(pause: pause, today: entry.clock.dayKey(for: entry.date), isSmall: family == .systemSmall)
            } else if let status = entry.status {
                switch (status.dayType, family) {
                case (.routine, .systemSmall):
                    RoutineSmallFace(status: status)
                case (.routine, _):
                    RoutineMediumFace(status: status)
                case (.free, .systemSmall):
                    FreeSmallFace(status: status)
                case (.free, _):
                    FreeMediumFace(status: status, date: entry.clock.namedDate(for: entry.date))
                }
            } else {
                Text("Could not read habits")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

struct AnchorWidget: Widget {
    let kind: String = "AnchorWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: Provider()) { entry in
            AnchorWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Anchor")
        .description("Check off today's habits.")
        .supportedFamilies([
            .systemSmall, .systemMedium,
            .accessoryRectangular, .accessoryCircular, .accessoryInline,
        ])
        // The faces set their own 14-point padding, as the mockup does, so
        // the free-day grid fits the shorter medium widgets.
        .contentMarginsDisabled()
    }
}

// MARK: Previews

private extension TodayStatus {
    /// The mockup's Thursday: Rotations and Fiber done, Vitamins next.
    static func sample(_ dayType: DayType) -> TodayStatus {
        func habit(
            _ name: String,
            _ anchor: String?,
            done: Bool,
            streak: Int,
            percentage: Double?,
            week: WeekCount? = nil
        ) -> TodayHabit {
            TodayHabit(
                id: UUID(),
                name: name,
                anchorName: anchor,
                isDone: done,
                week: week,
                streak: streak,
                thirtyDayPercentage: percentage
            )
        }
        return TodayStatus(
            dayType: dayType,
            habits: [
                habit("External rotations", "Before shower", done: true, streak: 142, percentage: 1),
                habit("Fiber", "With coffee", done: true, streak: 3, percentage: 0.8),
                habit("Vitamins", "Before work", done: false, streak: 3, percentage: 0.6),
                habit("LeetCode", "During work hours", done: false, streak: 5, percentage: 0.7),
                habit("Workout", nil, done: false, streak: 2, percentage: 0.9, week: WeekCount(done: 2, target: 4)),
            ],
            undoName: "Fiber"
        )
    }

    static let sampleRoutine = sample(.routine)
    static let sampleFree = sample(.free)
    static let sampleAllDone: TodayStatus = {
        let habits = sampleRoutine.habits.map {
            TodayHabit(
                id: $0.id,
                name: $0.name,
                anchorName: $0.anchorName,
                isDone: true,
                week: $0.week,
                streak: $0.streak,
                thirtyDayPercentage: $0.thirtyDayPercentage
            )
        }
        return TodayStatus(dayType: .routine, habits: habits, undoName: "Workout")
    }()
    /// The mockup's Thursday after Vitamins was skipped: LeetCode is next.
    static let sampleSkipped: TodayStatus = {
        var habits = sampleRoutine.habits
        habits[2].isSkipped = true
        return TodayStatus(dayType: .routine, habits: habits, undoName: "Vitamins", undoesSkip: true)
    }()
    /// Every habit left was skipped.
    static let sampleNothingLeft: TodayStatus = {
        var habits = sampleRoutine.habits
        for index in habits.indices where !habits[index].isDone { habits[index].isSkipped = true }
        return TodayStatus(dayType: .routine, habits: habits, undoName: "Workout", undoesSkip: true)
    }()
    /// The paused mockup: every habit paused for being sick.
    static let samplePaused = TodayStatus(
        dayType: .routine,
        habits: [],
        undoName: nil,
        pause: TodayPause(
            habitCount: 5,
            coversAllHabits: true,
            reason: .sick,
            lastDay: DayClock.current().dayKey(for: DayClock.current().startOfDay(.now, plus: 3))
        )
    )
}

#Preview("Medium", as: .systemMedium) {
    AnchorWidget()
} timeline: {
    StatusEntry(date: .now, status: .sampleRoutine)
    StatusEntry(date: .now, status: .sampleSkipped)
    StatusEntry(date: .now, status: .sampleNothingLeft)
    StatusEntry(date: .now, status: .sampleFree)
    StatusEntry(date: .now, status: TodayStatus(dayType: .routine, habits: [], undoName: nil))
    StatusEntry(date: .now, status: .samplePaused)
    StatusEntry(date: .now, status: nil)
    StatusEntry(date: .now, status: .sampleRoutine, isLocked: true)
    StatusEntry(date: .now, status: .sampleFree, isLocked: true)
    StatusEntry(date: .now, status: .samplePaused, isLocked: true)
}

#Preview("Small", as: .systemSmall) {
    AnchorWidget()
} timeline: {
    StatusEntry(date: .now, status: .sampleRoutine)
    StatusEntry(date: .now, status: .sampleSkipped)
    StatusEntry(date: .now, status: .sampleNothingLeft)
    StatusEntry(date: .now, status: .sampleFree)
    StatusEntry(date: .now, status: .samplePaused)
    StatusEntry(date: .now, status: .sampleRoutine, isLocked: true)
    StatusEntry(date: .now, status: .sampleFree, isLocked: true)
}

#Preview("Lock Screen wide", as: .accessoryRectangular) {
    AnchorWidget()
} timeline: {
    StatusEntry(date: .now, status: .sampleRoutine)
    StatusEntry(date: .now, status: .sampleSkipped)
    StatusEntry(date: .now, status: .sampleNothingLeft)
    StatusEntry(date: .now, status: .sampleFree)
    StatusEntry(date: .now, status: .sampleAllDone)
    StatusEntry(date: .now, status: TodayStatus(dayType: .routine, habits: [], undoName: nil))
    StatusEntry(date: .now, status: .samplePaused)
    StatusEntry(date: .now, status: nil)
}

#Preview("Lock Screen circle", as: .accessoryCircular) {
    AnchorWidget()
} timeline: {
    StatusEntry(date: .now, status: .sampleRoutine)
    StatusEntry(date: .now, status: .sampleSkipped)
    StatusEntry(date: .now, status: .sampleNothingLeft)
    StatusEntry(date: .now, status: .sampleFree)
    StatusEntry(date: .now, status: .sampleAllDone)
    StatusEntry(date: .now, status: TodayStatus(dayType: .routine, habits: [], undoName: nil))
    StatusEntry(date: .now, status: .samplePaused)
    StatusEntry(date: .now, status: nil)
}

#Preview("Lock Screen line", as: .accessoryInline) {
    AnchorWidget()
} timeline: {
    StatusEntry(date: .now, status: .sampleRoutine)
    StatusEntry(date: .now, status: .sampleSkipped)
    StatusEntry(date: .now, status: .sampleNothingLeft)
    StatusEntry(date: .now, status: .sampleFree)
    StatusEntry(date: .now, status: .sampleAllDone)
    StatusEntry(date: .now, status: TodayStatus(dayType: .routine, habits: [], undoName: nil))
    StatusEntry(date: .now, status: .samplePaused)
    StatusEntry(date: .now, status: nil)
}
