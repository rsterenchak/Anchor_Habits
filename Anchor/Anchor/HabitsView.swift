//
//  HabitsView.swift
//  Anchor
//
//  The Habits tab from docs/mockups/habits-screen.html: the header with the
//  active count, the banked freezes, "Reorder" and "New habit", then one
//  card per habit, due today or not, in routine order. A habit paused today
//  shows when it comes back in place of its streak and check-off circle.
//  "Reorder" opens RoutineOrderSheet. Tapping a card opens the habit editor,
//  whose sheet ContentView shows. The "Work days" row at the bottom opens
//  WorkDaysSheet, the "Day starts at" row under it opens DayStartSheet, and
//  the "Widget lock" row under that switches the lock on the widget's buttons
//  (WidgetLock). The "Export data" row under that writes every record to a
//  JSON file and opens the share sheet with it. The "Backup folder" row under
//  that picks a folder the app writes a backup to each day (BackupFolder), and
//  the "Restore from backup" row under that previews an export file and
//  restores it on confirmation (RestoreRow). The "Account" row under that
//  opens AccountSheet, and is absent when the app has no account server. When
//  notifications are turned off, a "Reminders are off" row under them opens
//  the app's notification settings.
//

import SwiftUI
import UIKit
import UniformTypeIdentifiers
import WidgetKit

/// One habit's card, copied out of the store.
struct HabitCard: Equatable {
    let id: UUID
    let name: String
    /// The schedule and anchor, such as "Daily · before shower".
    let scheduleLine: String
    /// The streak and 30-day percentage, such as "3d streak · 60%".
    let streakLine: String
    /// The last 28 days, oldest first, from `HabitStats.lastFourWeeks(for:)`.
    let marks: [DayMark]
    let isDueToday: Bool
    let isDoneToday: Bool
    /// When the habit comes back, such as "Paused · back Monday", shown in
    /// place of the streak. Nil when the habit is not paused today.
    let pausedLine: String?

    /// What VoiceOver reads for a paused card, such as "Fiber, Daily · with
    /// coffee, Paused, back Monday". Nil when the habit is not paused today.
    var pausedAccessibilityLabel: String? {
        guard let pausedLine else { return nil }
        return "\(name), \(scheduleLine), \(pausedLine.replacingOccurrences(of: " · ", with: ", "))"
    }

    /// The line under a habit's name: how often, then its anchor, then
    /// "log only" for a habit with no reminders, joined by " · ".
    static func scheduleLine(for habit: Habit, calendar: Calendar = .current) -> String {
        var parts: [String] = []
        switch habit.schedule {
        case .daily:
            parts.append("Daily")
        case .weekdays(let days):
            let symbols = calendar.shortWeekdaySymbols
            // In the calendar's week order, so a Monday-first locale starts on Monday.
            let ordered = (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }.filter(days.contains)
            parts.append(ordered.isEmpty ? "No days" : ordered.map { symbols[$0 - 1] }.joined(separator: ", "))
        case .timesPerWeek(let target):
            parts.append(target == 1 ? "Once a week" : "\(target) times a week")
        }
        if let anchor = habit.anchor?.name {
            parts.append("\(anchor.prefix(1).lowercased())\(anchor.dropFirst())")
        }
        if habit.reminderLevel == .logOnly {
            parts.append("log only")
        }
        return parts.joined(separator: " · ")
    }

    /// "142d streak · 98%", or "3 wk streak · 2 of 4" for a times-per-week
    /// habit. "No streak yet" stands in for a zero streak, and a habit with
    /// no history leaves the percentage off.
    static func streakLine(for habit: Habit, stats: HabitStats) -> String {
        let streak = stats.streak(for: habit)
        if case .timesPerWeek(let target) = habit.schedule {
            let streakText = streak == 0 ? "No streak yet" : "\(streak) wk streak"
            return "\(streakText) · \(stats.daysDoneThisWeek(for: habit)) of \(target)"
        }
        let streakText = streak == 0 ? "No streak yet" : "\(streak)d streak"
        guard let percentage = stats.thirtyDayPercentage(for: habit) else { return streakText }
        return "\(streakText) · \(Int((percentage * 100).rounded()))%"
    }

    /// "Paused · back Monday" for a habit `pause` covers on `today`, a
    /// `DayKey`. Nil for any other habit, and for a habit already checked off
    /// today, because a check-off beats a pause.
    static func pausedLine(
        for habit: Habit,
        pause: HabitPause?,
        isDoneToday: Bool,
        today: String,
        calendar: Calendar = .current
    ) -> String? {
        guard let pause, !isDoneToday, pause.covers(habit.id, on: today) else { return nil }
        return "Paused · back \(PauseSummary.returnPhrase(lastDay: pause.lastDay, today: today, calendar: calendar))"
    }

    /// The header's subtitle: "5 active · 2 freezes banked", or with habits
    /// paused two lines, "3 active · 2 paused" and "2 freezes banked".
    /// Active leaves the paused habits out.
    static func headerSubtitle(for cards: [HabitCard], bankedFreezes: Int) -> String {
        let paused = cards.filter { $0.pausedLine != nil }.count
        let freezes = "\(bankedFreezes) \(bankedFreezes == 1 ? "freeze" : "freezes") banked"
        guard paused > 0 else { return "\(cards.count) active · \(freezes)" }
        return "\(cards.count - paused) active · \(paused) paused\n\(freezes)"
    }
}

struct HabitsView: View {
    let store: AnchorStore
    /// Today's `DayKey`, so the screen reads again when the day changes.
    let day: String
    /// Behind the "Account" row. `ContentView` holds it and shows its sheet.
    let account: AccountModel
    /// Reopens the store, as a return to the foreground does, after the
    /// day-start time is saved.
    var reloadStore: () -> Void = {}
    /// Opens the habit editor. `ContentView` shows its sheet.
    var openEditor: (EditorTarget) -> Void = { _ in }
    /// How many times the habit editor has saved or deleted, so the screen
    /// reads again after each.
    var editorChanges = 0

    @State private var cards: [HabitCard] = []
    @State private var bankedFreezes = 0
    @State private var hasLoaded = false
    @State private var errorMessage: String?
    @State private var workDaysLabel = ""
    @State private var isEditingWorkDays = false
    @State private var dayStartLabel = ""
    @State private var isEditingDayStart = false
    @State private var isWidgetLockOn = true
    @State private var isReordering = false
    @State private var remindersOff = false
    @State private var lastExportLabel = ""
    @State private var exportFile: ExportFile?
    @State private var backupLabel = ""
    @State private var isPickingBackupFolder = false
    @State private var isShowingBackupOptions = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(cards, id: \.id) { card in
                        HabitCardView(card: card) {
                            openEditor(.habit(card.id))
                        } toggle: {
                            toggle(card)
                        }
                    }
                    if hasLoaded && cards.isEmpty {
                        Text("No habits yet.")
                            .font(.system(size: 15))
                            .foregroundStyle(AppColor.secondary)
                        Button("Add sample habits") {
                            write { try store.addSampleHabits() }
                        }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(AppColor.accent)
                    }
                    if let errorMessage {
                        Text(errorMessage)
                            .font(.system(size: 13))
                            .foregroundStyle(AppColor.secondary)
                    }
                    workDaysRow
                        .padding(.top, 10)
                    dayStartRow
                    widgetLockRow
                    exportRow
                    backupRow
                    RestoreRow(store: store, onRestore: load, reloadStore: reloadStore)
                    if account.isAvailable {
                        AccountRow(account: account)
                    }
                    if remindersOff {
                        remindersOffRow
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }
        }
        .background(AppColor.background)
        .foregroundStyle(AppColor.text)
        .task(id: day) { await loadEachDay() }
        // A return to the foreground rebuilds this screen, so this reads again.
        .task { await account.refresh() }
        // Returning from Settings rebuilds this screen, so this reads again.
        .task { remindersOff = await ReminderScheduler.isDenied() }
        .onReceive(NotificationCenter.default.publisher(for: ReminderScheduler.authorizationDidChange)) { _ in
            Task { remindersOff = await ReminderScheduler.isDenied() }
        }
        // The Today tab and the widget can check habits off; read again on return.
        .onAppear { load() }
        .onChange(of: editorChanges) { load() }
        // A changed work-day set can change today's day type and what is due.
        .sheet(isPresented: $isEditingWorkDays, onDismiss: load) {
            WorkDaysSheet(store: store)
        }
        .sheet(isPresented: $isReordering, onDismiss: load) {
            RoutineOrderSheet(store: store)
        }
        .sheet(isPresented: $isEditingDayStart, onDismiss: load) {
            DayStartSheet(store: store, onSave: reloadStore)
        }
        .sheet(item: $exportFile) { file in
            ShareSheet(url: file.url) { completed in
                exportFile = nil
                // Only a share that went through counts as an export.
                if completed {
                    DataExport.recordExport(at: .now)
                    lastExportLabel = DataExport.lastExportLabel(DataExport.lastExportDate(), calendar: store.calendar)
                }
            }
            .presentationDetents([.medium, .large])
            .ignoresSafeArea()
        }
        .fileImporter(isPresented: $isPickingBackupFolder, allowedContentTypes: [.folder]) { result in
            chooseBackupFolder(result)
        }
        .confirmationDialog("Backup folder", isPresented: $isShowingBackupOptions, titleVisibility: .hidden) {
            Button("Back up now") {
                Task { await BackupFolder.backUp(store: store) }
            }
            Button("Change folder") { isPickingBackupFolder = true }
            Button("Turn off", role: .destructive) { BackupFolder.turnOff() }
        }
        .onReceive(NotificationCenter.default.publisher(for: BackupFolder.didChange)) { _ in
            backupLabel = BackupFolder.rowText(calendar: store.calendar)
        }
    }

    /// The backup folder's name and the last backup, "Off", or that the
    /// folder can no longer be reached. With no folder, or one that cannot be
    /// reached, tapping opens the folder picker; otherwise it offers "Back up
    /// now", "Change folder" and "Turn off".
    private var backupRow: some View {
        Button {
            if BackupFolder.bookmark != nil, BackupFolder.isReachable() {
                isShowingBackupOptions = true
            } else {
                isPickingBackupFolder = true
            }
        } label: {
            HStack {
                Text("Backup folder")
                    .font(.system(size: 15, weight: .semibold))
                    .layoutPriority(1)
                Spacer()
                Text(backupLabel)
                    .font(.system(size: 15))
                    .foregroundStyle(AppColor.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppColor.secondary)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 52)
            .background(AppColor.card, in: RoundedRectangle(cornerRadius: 18))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Chooses a folder Anchor backs up to each day")
    }

    /// Keeps the picked folder and writes a backup to it at once.
    private func chooseBackupFolder(_ result: Result<URL, Error>) {
        do {
            try BackupFolder.choose(try result.get())
            errorMessage = nil
            Task { await BackupFolder.backUp(store: store) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// The date of the last export, or "Never". Writes the export file and
    /// opens the share sheet with it.
    private var exportRow: some View {
        Button(action: export) {
            HStack {
                Text("Export data")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Text(lastExportLabel)
                    .font(.system(size: 15))
                    .foregroundStyle(AppColor.secondary)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppColor.secondary)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 52)
            .background(AppColor.card, in: RoundedRectangle(cornerRadius: 18))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Saves all habits and history to a file and opens the share sheet")
    }

    /// Writes the export to a file in the temporary folder, replacing one of
    /// the same name, and opens the share sheet on it. Reads the store only.
    private func export() {
        do {
            let now = Date.now
            let data = try store.exportData(at: now)
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent(DataExport.fileName(for: now, calendar: store.calendar))
            try data.write(to: url, options: .atomic)
            errorMessage = nil
            exportFile = ExportFile(url: url)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// The current work days in short form, such as "Mon–Fri".
    private var workDaysRow: some View {
        Button { isEditingWorkDays = true } label: {
            HStack {
                Text("Work days")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Text(workDaysLabel)
                    .font(.system(size: 15))
                    .foregroundStyle(AppColor.secondary)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppColor.secondary)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 52)
            .background(AppColor.card, in: RoundedRectangle(cornerRadius: 18))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the work-days setting")
    }

    /// When the day starts, such as "12:00 AM".
    private var dayStartRow: some View {
        Button { isEditingDayStart = true } label: {
            HStack {
                Text("Day starts at")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Text(dayStartLabel)
                    .font(.system(size: 15))
                    .foregroundStyle(AppColor.secondary)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppColor.secondary)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 52)
            .background(AppColor.card, in: RoundedRectangle(cornerRadius: 18))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the day-start setting")
    }

    /// Switches the lock on the widget's buttons. The setting is this phone's
    /// own, so a change is not synced.
    private var widgetLockRow: some View {
        Toggle("Widget lock", isOn: Binding(
            get: { isWidgetLockOn },
            set: { isOn in
                isWidgetLockOn = isOn
                WidgetLock.setOn(isOn)
                WidgetCenter.shared.reloadAllTimelines()
            }
        ))
        .font(.system(size: 15, weight: .semibold))
        .tint(AppColor.accent)
        .padding(.horizontal, 14)
        .frame(minHeight: 52)
        .background(AppColor.card, in: RoundedRectangle(cornerRadius: 18))
        .accessibilityHint("When on, the first tap on a widget button only unlocks the buttons for one minute")
    }

    /// Shown when notifications are denied. Opens the app's notification
    /// settings, the only place they can be turned back on.
    private var remindersOffRow: some View {
        Button {
            if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                openURL(url)
            }
        } label: {
            HStack {
                Text("Reminders are off")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Text("Settings")
                    .font(.system(size: 15))
                    .foregroundStyle(AppColor.secondary)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppColor.secondary)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 52)
            .background(AppColor.card, in: RoundedRectangle(cornerRadius: 18))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens notification settings for Anchor")
    }

    private var header: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Habits")
                    .font(.system(size: 28, weight: .bold))
                Text(HabitCard.headerSubtitle(for: cards, bankedFreezes: bankedFreezes))
                    .font(.system(size: 13))
                    .foregroundStyle(AppColor.secondary)
            }
            Spacer()
            Button("Reorder") { isReordering = true }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppColor.text)
                .padding(.horizontal, 14)
                .frame(height: 44)
                .overlay(Capsule().stroke(AppColor.border, lineWidth: 1))
            Button("New habit") { openEditor(.new) }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppColor.text)
                .padding(.horizontal, 14)
                .frame(height: 44)
                .overlay(Capsule().stroke(AppColor.border, lineWidth: 1))
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 14)
    }

    /// Reads the screen, now and a second after each day starts, until the
    /// view goes away.
    private func loadEachDay() async {
        repeat {
            // Taken before the read, so a day that turns during it is not
            // missed.
            let nextLoad = store.dayClock.endOfDay(for: .now).addingTimeInterval(1)
            load()
            try? await Task.sleep(for: .seconds(nextLoad.timeIntervalSinceNow))
        } while !Task.isCancelled
    }

    private func load() {
        workDaysLabel = WorkDays.shortLabel(for: WorkDays.current(), calendar: store.calendar)
        dayStartLabel = DayClock.clockText(store.dayClock.dayStartMinutes)
        isWidgetLockOn = WidgetLock.isOn()
        lastExportLabel = DataExport.lastExportLabel(DataExport.lastExportDate(), calendar: store.calendar)
        backupLabel = BackupFolder.rowText(calendar: store.calendar)
        do {
            let now = Date.now
            let today = store.dayKey(for: now)
            let stats = try store.habitStats(at: now)
            let doneToday = Set(try store.completions(on: today).compactMap { $0.habit?.id })
            let dueToday = Set(try store.todayStatus(at: now).habits.map(\.id))
            let pause = try store.livePause(at: now)
            cards = try store.habits().map { habit in
                let isDoneToday = doneToday.contains(habit.id)
                return HabitCard(
                    id: habit.id,
                    name: habit.name,
                    scheduleLine: HabitCard.scheduleLine(for: habit, calendar: store.calendar),
                    streakLine: HabitCard.streakLine(for: habit, stats: stats),
                    marks: stats.lastFourWeeks(for: habit),
                    isDueToday: dueToday.contains(habit.id),
                    isDoneToday: isDoneToday,
                    pausedLine: HabitCard.pausedLine(
                        for: habit,
                        pause: pause,
                        isDoneToday: isDoneToday,
                        today: today,
                        calendar: store.calendar
                    )
                )
            }
            bankedFreezes = stats.bankedFreezes
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
        hasLoaded = true
    }

    /// Checks the habit off for today, or unchecks it if it is already done.
    private func toggle(_ card: HabitCard) {
        write {
            let now = Date.now
            if !card.isDoneToday {
                if let completion = try store.checkOff(habitID: card.id, at: now) {
                    clearDelivered(habitID: card.id, day: completion.day)
                }
            } else if let stored = try store.habits().first(where: { $0.id == card.id }),
                      let completion = try store.liveCompletion(of: stored, on: store.dayKey(for: now)) {
                try store.undo(completion, now: now)
            }
        }
    }

    /// Removes the reminders a check-off answers from Notification Center:
    /// those already delivered for its habit and its day.
    private func clearDelivered(habitID: UUID, day: String) {
        Task { await ReminderScheduler.clearDelivered(habitID: habitID, day: day) }
    }

    /// Runs a store write, reads the cards again, then reloads the widget and
    /// the reminders so they follow.
    private func write(_ change: () throws -> Void) {
        do {
            try change()
            errorMessage = nil
            WidgetCenter.shared.reloadAllTimelines()
            ReminderScheduler.refresh(store: store)
            AutoSync.shared.changed()
        } catch {
            errorMessage = error.localizedDescription
        }
        load()
    }
}

/// What the habit editor sheet is open on.
enum EditorTarget: Identifiable {
    case new
    case habit(UUID)

    var id: String {
        switch self {
        case .new: "new"
        case .habit(let id): id.uuidString
        }
    }

    var habitID: UUID? {
        switch self {
        case .new: nil
        case .habit(let id): id
        }
    }
}

/// An export file waiting for the share sheet.
private struct ExportFile: Identifiable {
    let url: URL
    var id: URL { url }
}

/// The system share sheet for one file. `onComplete` gets whether the user
/// finished a share or save rather than cancelling.
private struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    let onComplete: (Bool) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, _ in
            onComplete(completed)
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// The colour of a missed heatmap cell.
private let missedCell = Color(red: 0x2a / 255, green: 0x31 / 255, blue: 0x38 / 255)

/// The fill of a paused card's circle, the row colour of the habit editor.
private let pausedCircle = Color(red: 0x1f / 255, green: 0x24 / 255, blue: 0x29 / 255)

/// One habit: name, schedule line and streak line, the four-week heatmap and
/// today's check-off circle. Tapping anywhere but the circle opens the
/// editor. A paused habit shows when it comes back in place of the streak, a
/// dimmed heatmap, and a pause symbol in place of the circle.
private struct HabitCardView: View {
    let card: HabitCard
    let open: () -> Void
    let toggle: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            if let label = card.pausedAccessibilityLabel {
                openButton
                    .accessibilityLabel(label)
                    .accessibilityValue("Last 4 weeks, \(Heatmap.summary(of: card.marks))")
                PausedCircle()
            } else {
                openButton
                CheckCircle(isDone: card.isDoneToday, isEnabled: card.isDueToday || card.isDoneToday, name: card.name, action: toggle)
            }
        }
        .padding(.leading, 14)
        .padding([.vertical, .trailing], 12)
        .frame(minHeight: 96)
        .background(AppColor.card, in: RoundedRectangle(cornerRadius: 18))
    }

    private var openButton: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(card.name)
                        .font(.system(size: 15, weight: .semibold))
                    Text(card.scheduleLine)
                        .font(.system(size: 12))
                        .foregroundStyle(AppColor.secondary)
                    if let pausedLine = card.pausedLine {
                        HStack(spacing: 4) {
                            Image(systemName: "pause.fill")
                                .font(.system(size: 10, weight: .bold))
                            Text(pausedLine)
                                .font(.system(size: 12, weight: .bold))
                                // "Paused · back Wednesday" is just wider than
                                // the column on a 390-point screen.
                                .minimumScaleFactor(0.8)
                        }
                        .foregroundStyle(AppColor.secondary)
                    } else {
                        Text(card.streakLine)
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(AppColor.accent)
                    }
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                Heatmap(marks: card.marks)
                    .opacity(card.pausedLine == nil ? 1 : 0.55)
                    .accessibilityLabel("\(card.name), last 4 weeks")
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the habit editor")
    }
}

/// Seven columns by four rows, oldest day first. Done is green, missed is a
/// filled grey cell, and not due is an outline only, so the three read apart
/// without relying on colour.
private struct Heatmap: View {
    let marks: [DayMark]

    var body: some View {
        Grid(horizontalSpacing: 3, verticalSpacing: 3) {
            ForEach(0..<4, id: \.self) { row in
                GridRow {
                    ForEach(0..<7, id: \.self) { column in
                        cell(at: row * 7 + column)
                    }
                }
            }
        }
        .frame(width: 88)
        .accessibilityElement(children: .ignore)
        .accessibilityValue(Self.summary(of: marks))
    }

    /// "20 days done, 3 missed".
    static func summary(of marks: [DayMark]) -> String {
        "\(marks.filter { $0 == .done }.count) days done, \(marks.filter { $0 == .missed }.count) missed"
    }

    @ViewBuilder
    private func cell(at index: Int) -> some View {
        let shape = RoundedRectangle(cornerRadius: 2)
        switch index < marks.count ? marks[index] : .notDue {
        case .done:
            shape.fill(AppColor.accent).frame(height: 10)
        case .missed:
            shape.fill(missedCell).frame(height: 10)
        case .notDue:
            shape.strokeBorder(missedCell, lineWidth: 1).frame(height: 10)
        }
    }
}

/// Today's 44-point check-off circle. Disabled, and dimmed, when the habit
/// is not due today.
private struct CheckCircle: View {
    let isDone: Bool
    let isEnabled: Bool
    let name: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .strokeBorder(isDone ? AppColor.accent : AppColor.secondary, lineWidth: 2)
                    .background(Circle().fill(isDone ? AppColor.accent : .clear))
                if isDone {
                    Image(systemName: "checkmark")
                        .font(.system(size: 18, weight: .heavy))
                        .foregroundStyle(AppColor.card)
                }
            }
            .frame(width: 44, height: 44)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.3)
        .accessibilityLabel("Mark \(name) done")
        .accessibilityAddTraits(isDone ? .isSelected : [])
        .accessibilityHint(isEnabled ? "" : "Not due today")
    }
}

/// The pause symbol a paused card shows where the check-off circle goes. It is
/// not a button, and the card's label already says the habit is paused.
private struct PausedCircle: View {
    var body: some View {
        Image(systemName: "pause.fill")
            .font(.system(size: 16, weight: .bold))
            .foregroundStyle(AppColor.secondary)
            .frame(width: 44, height: 44)
            .background(pausedCircle, in: Circle())
            .accessibilityHidden(true)
    }
}

#Preview {
    let store = AnchorStore(container: try! AnchorPersistence.makeContainer(inMemory: true))
    try! store.addSampleHabits()
    return HabitsView(store: store, day: store.dayKey(for: .now), account: .preview())
        .preferredColorScheme(.dark)
}
