//
//  HabitEditorView.swift
//  Anchor
//
//  The one-form habit editor from docs/mockups/habit-editor.html. It creates
//  a habit, or edits and deletes an existing one.
//

import SwiftUI
import WidgetKit

/// The editor's colours, from project.md's "Look and feel".
private enum EditorColor {
    static let background = Color(red: 0x0f / 255, green: 0x12 / 255, blue: 0x15 / 255)
    static let card = Color(red: 0x15 / 255, green: 0x18 / 255, blue: 0x1c / 255)
    static let row = Color(red: 0x1f / 255, green: 0x24 / 255, blue: 0x29 / 255)
    static let text = Color(red: 0xf2 / 255, green: 0xf4 / 255, blue: 0xf5 / 255)
    static let secondary = Color(red: 0xa3 / 255, green: 0xab / 255, blue: 0xb3 / 255)
    static let accent = Color(red: 0x4a / 255, green: 0xde / 255, blue: 0x80 / 255)
    static let border = Color(red: 0x4a / 255, green: 0x52 / 255, blue: 0x5b / 255)
    static let divider = Color(red: 0x25 / 255, green: 0x2b / 255, blue: 0x31 / 255)
    static let danger = Color(red: 0xf8 / 255, green: 0x71 / 255, blue: 0x71 / 255)
}

/// The settings the form edits, held apart from the stored `Habit` so Cancel
/// writes nothing.
struct HabitDraft: Equatable {
    var name = ""
    /// "Why it matters". Empty means no reason.
    var why = ""
    var scheduleKind: ScheduleKind = .daily
    /// `Calendar` weekday numbers for "Certain days".
    var weekdays: Set<Int> = []
    var timesPerWeek = 3
    var skipOnFreeDays = false
    var anchorID: UUID?
    /// "Remind at", as minutes after local midnight. Nil means no reminder time.
    var reminderMinutes: Int? = 8 * 60
    /// "Open until", as minutes after local midnight. Nil means no window.
    var windowEndMinutes: Int?
    var hasSecondChance = false
    var secondChanceAnchorID: UUID?
    var secondChanceMinutes = Self.usualSecondChanceMinutes
    var reminderLevel: ReminderLevel = .gentle
    /// The second-chance time last suggested. While `secondChanceMinutes`
    /// still equals it, no time was picked, so switching the second chance on
    /// may suggest another. Nil for a habit saved with a second chance.
    private var lastSuggestedSecondChance: Int? = Self.usualSecondChanceMinutes

    /// 10:00 PM.
    private static let usualSecondChanceMinutes = 22 * 60

    init() {}

    init(habit: Habit) {
        name = habit.name
        why = habit.why ?? ""
        switch habit.schedule {
        case .daily:
            scheduleKind = .daily
        case .weekdays(let days):
            scheduleKind = .weekdays
            weekdays = days
        case .timesPerWeek(let count):
            scheduleKind = .timesPerWeek
            timesPerWeek = count
        }
        skipOnFreeDays = habit.skipOnFreeDays
        anchorID = habit.anchor?.id
        reminderMinutes = habit.reminderMinutes
        windowEndMinutes = habit.windowEndMinutes
        hasSecondChance = habit.secondChanceMinutes != nil
        secondChanceAnchorID = habit.secondChanceAnchor?.id
        secondChanceMinutes = habit.secondChanceMinutes ?? Self.usualSecondChanceMinutes
        lastSuggestedSecondChance = habit.secondChanceMinutes == nil ? Self.usualSecondChanceMinutes : nil
        reminderLevel = habit.reminderLevel
    }

    var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The reason as Save stores it: trimmed, at most `Habit.whyLimit`
    /// characters, nil when empty.
    var trimmedWhy: String? { Habit.normalizedWhy(why) }

    var schedule: HabitSchedule {
        switch scheduleKind {
        case .daily: .daily
        case .weekdays: .weekdays(weekdays)
        case .timesPerWeek: .timesPerWeek(timesPerWeek)
        }
    }

    /// Save needs a name, and at least one weekday for "Certain days".
    var canSave: Bool {
        !trimmedName.isEmpty && (scheduleKind != .weekdays || !weekdays.isEmpty)
    }

    // MARK: Reading the habit again

    /// This draft after its habit was read again. What still is as in
    /// `lastRead`, the habit as the editor last read it, takes its value from
    /// `latest`, and what was changed in the editor stays. The schedule moves
    /// as one, and so does the second chance.
    func updated(from lastRead: HabitDraft, to latest: HabitDraft) -> HabitDraft {
        guard self != lastRead else { return latest }
        var updated = self
        func take<Value: Equatable>(_ setting: WritableKeyPath<HabitDraft, Value>) {
            guard self[keyPath: setting] == lastRead[keyPath: setting] else { return }
            updated[keyPath: setting] = latest[keyPath: setting]
        }
        take(\.name)
        take(\.why)
        take(\.skipOnFreeDays)
        take(\.anchorID)
        take(\.reminderMinutes)
        take(\.windowEndMinutes)
        take(\.reminderLevel)
        // These two compare what Save would write. Days picked for a kind that
        // was switched away from again are no change, and they are replaced
        // only when there is something new to take.
        if schedule == lastRead.schedule, latest.schedule != lastRead.schedule {
            updated.scheduleKind = latest.scheduleKind
            updated.weekdays = latest.weekdays
            updated.timesPerWeek = latest.timesPerWeek
        }
        if hasSameSecondChance(as: lastRead), !latest.hasSameSecondChance(as: lastRead) {
            updated.hasSecondChance = latest.hasSecondChance
            updated.secondChanceAnchorID = latest.secondChanceAnchorID
            updated.secondChanceMinutes = latest.secondChanceMinutes
            updated.lastSuggestedSecondChance = latest.lastSuggestedSecondChance
        }
        return updated
    }

    /// Whether both have the second chance off, or on with one time and anchor.
    private func hasSameSecondChance(as other: HabitDraft) -> Bool {
        guard hasSecondChance, other.hasSecondChance else { return hasSecondChance == other.hasSecondChance }
        return secondChanceMinutes == other.secondChanceMinutes && secondChanceAnchorID == other.secondChanceAnchorID
    }

    // MARK: Anchors

    /// The chosen anchors as `store` holds them now, found by id. Nil for one
    /// that is not chosen or that the store no longer holds, and for the
    /// second-chance anchor while the second chance is off.
    func chosenAnchors(in store: AnchorStore) throws -> (primary: HabitAnchor?, secondChance: HabitAnchor?) {
        let anchors = try store.anchors()
        return (
            anchors.first { $0.id == anchorID },
            hasSecondChance ? anchors.first { $0.id == secondChanceAnchorID } : nil
        )
    }

    // MARK: Times within the day

    /// The second-chance time to suggest: 10:00 PM when that comes after
    /// "Remind at" within the day, otherwise four hours after "Remind at", or
    /// halfway between it and the day's end if that is sooner.
    func suggestedSecondChanceMinutes(clock: DayClock) -> Int {
        guard let reminderMinutes else { return Self.usualSecondChanceMinutes }
        let reminder = clock.minutesSinceStart(ofClockTime: reminderMinutes)
        if clock.minutesSinceStart(ofClockTime: Self.usualSecondChanceMinutes) > reminder {
            return Self.usualSecondChanceMinutes
        }
        let suggested = min(reminder + 4 * 60, (reminder + DayClock.minutesPerDay) / 2)
        return (clock.dayStartMinutes + suggested) % DayClock.minutesPerDay
    }

    /// Switches the second chance on or off. Switching it on suggests a time,
    /// unless one was saved or picked before.
    mutating func setSecondChance(_ isOn: Bool, clock: DayClock) {
        hasSecondChance = isOn
        guard isOn, secondChanceMinutes == lastSuggestedSecondChance else { return }
        secondChanceMinutes = suggestedSecondChanceMinutes(clock: clock)
        lastSuggestedSecondChance = secondChanceMinutes
    }

    /// What to say under "Second chance" when it does not come after
    /// "Remind at" within the day. Nil when there is nothing to say.
    func secondChanceNote(clock: DayClock) -> String? {
        guard hasSecondChance, let reminderMinutes,
              clock.minutesSinceStart(ofClockTime: secondChanceMinutes)
                <= clock.minutesSinceStart(ofClockTime: reminderMinutes) else { return nil }
        return Self.orderText(secondChanceMinutes, notAfter: reminderMinutes, clock: clock) + "."
    }

    /// What to say under "Open until" when it does not come after "Remind at"
    /// within the day, which leaves the habit without a timed reminder. Nil
    /// when there is nothing to say. A window open until the time the day
    /// starts runs to the day's end, as in `ReminderPlan`.
    func windowNote(clock: DayClock) -> String? {
        guard let reminderMinutes, let windowEndMinutes else { return nil }
        let windowEnd = clock.minutesSinceStart(ofClockTime: windowEndMinutes)
        guard windowEnd != 0, windowEnd <= clock.minutesSinceStart(ofClockTime: reminderMinutes) else { return nil }
        return Self.orderText(windowEndMinutes, notAfter: reminderMinutes, clock: clock)
            + ", so this habit gets no timed reminder."
    }

    /// "10:00 PM comes before 8:00 AM in your day, which starts at 7:30 PM",
    /// without the day's start when that is midnight.
    private static func orderText(_ minutes: Int, notAfter reminder: Int, clock: DayClock) -> String {
        guard minutes != reminder else { return "This is the same time as “Remind at”" }
        let order = "\(DayClock.clockText(minutes)) comes before \(DayClock.clockText(reminder)) in your day"
        guard clock.dayStartMinutes != 0 else { return order }
        return order + ", which starts at \(DayClock.clockText(clock.dayStartMinutes))"
    }
}

/// An anchor the editor offers, copied out of the store, because the editor
/// stays open when the app opens its store again and a stored anchor belongs
/// to the store it was read from.
private struct AnchorChoice: Identifiable {
    let id: UUID
    let name: String
}

/// Creates a habit when `habitID` is nil, otherwise edits that habit.
struct HabitEditorView: View {
    /// The app's present store, which can be replaced while the editor is open.
    let store: AnchorStore
    let habitID: UUID?
    /// Called after a save or delete has been written.
    let onChange: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draft = HabitDraft()
    /// The habit as the editor last read it, to tell what was changed. For a
    /// new habit, the empty draft.
    @State private var lastReadDraft = HabitDraft()
    @State private var anchors: [AnchorChoice] = []
    @State private var hasLoaded = false
    @State private var isAddingAnchor = false
    @State private var newAnchorName = ""
    @State private var isConfirmingDelete = false
    @State private var errorMessage: String?

    /// The "Certain days" chips as `Calendar` weekday numbers, each with its
    /// letter and spoken name, in the calendar's week order so they start on
    /// the same day as the work-days sheet.
    static func weekdayChips(calendar: Calendar) -> [(number: Int, letter: String, name: String)] {
        let chips: [Int: (letter: String, name: String)] = [
            1: ("S", "Sunday"), 2: ("M", "Monday"), 3: ("T", "Tuesday"), 4: ("W", "Wednesday"),
            5: ("T", "Thursday"), 6: ("F", "Friday"), 7: ("S", "Saturday"),
        ]
        return WorkDays.weekOrder(calendar: calendar).map { ($0, chips[$0]!.letter, chips[$0]!.name) }
    }

    /// Whether a tapped reminder closes the editor, so that Today shows. It
    /// does while `draft` is still what the editor last read and neither
    /// question is up. Otherwise the editor stays, and nothing entered is lost.
    static func closesForReminder(
        draft: HabitDraft,
        openedWith openedDraft: HabitDraft,
        isAddingAnchor: Bool,
        isConfirmingDelete: Bool
    ) -> Bool {
        draft == openedDraft && !isAddingAnchor && !isConfirmingDelete
    }

    private var isNew: Bool { habitID == nil }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(spacing: 12) {
                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(EditorColor.danger)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    nameCard
                    howOftenCard
                    anchorCard
                    remindersCard
                    if !isNew {
                        Button("Delete habit", role: .destructive) { isConfirmingDelete = true }
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(EditorColor.danger)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 28)
            }
        }
        .background(EditorColor.background.ignoresSafeArea())
        .foregroundStyle(EditorColor.text)
        .preferredColorScheme(.dark)
        .tint(EditorColor.accent)
        .onAppear(perform: load)
        .onChange(of: ObjectIdentifier(store)) { readAgain() }
        // A tapped reminder switches to Today behind the editor.
        .onReceive(NotificationCenter.default.publisher(for: ReminderActions.openToday)) { _ in
            if Self.closesForReminder(
                draft: draft,
                openedWith: lastReadDraft,
                isAddingAnchor: isAddingAnchor,
                isConfirmingDelete: isConfirmingDelete
            ) {
                dismiss()
            }
        }
        .alert("New anchor", isPresented: $isAddingAnchor) {
            TextField("Before shower", text: $newAnchorName)
            Button("Cancel", role: .cancel) { newAnchorName = "" }
            Button("Add", action: addAnchor)
        } message: {
            Text("A moment that already happens every day.")
        }
        .confirmationDialog("Delete this habit?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Delete habit", role: .destructive, action: delete)
        }
    }

    // MARK: Sections

    private var header: some View {
        HStack {
            Button("Cancel") { dismiss() }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(EditorColor.secondary)
            Spacer()
            Text(isNew ? "New habit" : "Edit habit")
                .font(.system(size: 16, weight: .bold))
            Spacer()
            Button("Save", action: save)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(draft.canSave ? EditorColor.accent : EditorColor.border)
                .disabled(!draft.canSave)
        }
        .frame(minHeight: 44)
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 8)
    }

    private var nameCard: some View {
        card(spacing: 6) {
            sectionLabel("Name")
            TextField("Habit name", text: $draft.name)
                .font(.system(size: 16, weight: .semibold))
                .padding(.horizontal, 12)
                .frame(height: 44)
                .background(EditorColor.background, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(EditorColor.border, lineWidth: 1))
            sectionLabel("Why it matters")
                .padding(.top, 6)
            TextField("So my shoulder stays fixed", text: $draft.why)
                .font(.system(size: 15))
                .padding(.horizontal, 12)
                .frame(height: 44)
                .background(EditorColor.background, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(EditorColor.border, lineWidth: 1))
                .onChange(of: draft.why) { _, why in
                    if why.count > Habit.whyLimit { draft.why = String(why.prefix(Habit.whyLimit)) }
                }
        }
    }

    private var howOftenCard: some View {
        card {
            sectionLabel("How often")
            HStack(spacing: 4) {
                segment("Every day", .daily)
                segment("Certain days", .weekdays)
                segment("Times a week", .timesPerWeek)
            }
            .padding(4)
            .background(EditorColor.background, in: RoundedRectangle(cornerRadius: 12))

            switch draft.scheduleKind {
            case .daily:
                EmptyView()
            case .weekdays:
                HStack(spacing: 6) {
                    ForEach(Self.weekdayChips(calendar: store.calendar), id: \.number) { chip in
                        weekdayChip(chip.number, chip.letter, chip.name)
                    }
                }
            case .timesPerWeek:
                Stepper(value: $draft.timesPerWeek, in: 1...7) {
                    Text("\(draft.timesPerWeek) \(draft.timesPerWeek == 1 ? "time" : "times") a week")
                        .font(.system(size: 15, weight: .semibold))
                }
                .frame(minHeight: 44)
            }

            Toggle("Skip on free days", isOn: $draft.skipOnFreeDays)
                .font(.system(size: 15, weight: .semibold))
                .frame(minHeight: 44)
        }
    }

    private var anchorCard: some View {
        card {
            sectionLabel("Anchor")
            FlowLayout(spacing: 8) {
                ForEach(anchors) { anchor in
                    pill(anchor.name, isSelected: draft.anchorID == anchor.id) {
                        draft.anchorID = draft.anchorID == anchor.id ? nil : anchor.id
                    }
                }
                Button("New anchor") {
                    newAnchorName = ""
                    isAddingAnchor = true
                }
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(EditorColor.secondary)
                .padding(.horizontal, 14)
                .frame(height: 44)
                .overlay(Capsule().stroke(EditorColor.border, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            }

            timeRow("Remind at", minutes: $draft.reminderMinutes, defaultMinutes: 8 * 60)
            divider
            timeRow("Open until", minutes: $draft.windowEndMinutes, defaultMinutes: 17 * 60)
            if let note = draft.windowNote(clock: store.dayClock) { timeNote(note) }
            divider
            secondChanceRow
        }
    }

    private var secondChanceRow: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Text("Second chance")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                if draft.hasSecondChance {
                    Text(secondChanceSummary)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(EditorColor.accent)
                        .lineLimit(1)
                }
                Toggle("Second chance", isOn: Binding(
                    get: { draft.hasSecondChance },
                    set: { draft.setSecondChance($0, clock: store.dayClock) }
                ))
                .labelsHidden()
            }
            .frame(minHeight: 44)

            if draft.hasSecondChance {
                HStack {
                    Picker("Second-chance anchor", selection: $draft.secondChanceAnchorID) {
                        Text("No anchor").tag(UUID?.none)
                        ForEach(anchors) { anchor in
                            Text(anchor.name).tag(UUID?.some(anchor.id))
                        }
                    }
                    .pickerStyle(.menu)
                    Spacer()
                    DatePicker(
                        "Second-chance time",
                        selection: timeBinding($draft.secondChanceMinutes),
                        displayedComponents: .hourAndMinute
                    )
                    .labelsHidden()
                }
            }

            if let note = draft.secondChanceNote(clock: store.dayClock) { timeNote(note) }
        }
    }

    private var remindersCard: some View {
        card(spacing: 6) {
            sectionLabel("Reminders")
            levelButton(.logOnly, "Log only", "No reminders, just a place to check it off")
            levelButton(.gentle, "Gentle", "One nudge at the anchor")
            levelButton(.persistent, "Persistent", "A nudge, a follow-up, and a last call")
        }
    }

    // MARK: Pieces

    private func card<Content: View>(spacing: CGFloat = 8, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: spacing, content: content)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(EditorColor.card, in: RoundedRectangle(cornerRadius: 16))
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 12, weight: .bold))
            .kerning(0.5)
            .foregroundStyle(EditorColor.secondary)
    }

    private var divider: some View {
        Rectangle().fill(EditorColor.divider).frame(height: 1)
    }

    private func segment(_ title: String, _ kind: ScheduleKind) -> some View {
        let isSelected = draft.scheduleKind == kind
        return Button {
            draft.scheduleKind = kind
        } label: {
            Text(title)
                .font(.system(size: 13, weight: isSelected ? .bold : .semibold))
                .foregroundStyle(isSelected ? EditorColor.card : EditorColor.text)
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(isSelected ? EditorColor.accent : .clear, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func weekdayChip(_ number: Int, _ letter: String, _ name: String) -> some View {
        let isSelected = draft.weekdays.contains(number)
        return Button {
            if isSelected {
                draft.weekdays.remove(number)
            } else {
                draft.weekdays.insert(number)
            }
        } label: {
            Text(letter)
                .font(.system(size: 14, weight: .semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(isSelected ? EditorColor.row : .clear, in: Circle())
                .overlay(Circle().stroke(isSelected ? EditorColor.accent : EditorColor.border, lineWidth: isSelected ? 2 : 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func pill(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .padding(.horizontal, 14)
                .frame(height: 44)
                .background(isSelected ? EditorColor.row : .clear, in: Capsule())
                .overlay(Capsule().stroke(isSelected ? EditorColor.accent : EditorColor.border, lineWidth: isSelected ? 2 : 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// A row with a switch that turns an optional time on, and a time picker while it is on.
    private func timeRow(_ title: String, minutes: Binding<Int?>, defaultMinutes: Int) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
            Spacer()
            if let value = minutes.wrappedValue {
                DatePicker(
                    title,
                    selection: timeBinding(Binding(get: { value }, set: { minutes.wrappedValue = $0 })),
                    displayedComponents: .hourAndMinute
                )
                .labelsHidden()
            }
            Toggle(title, isOn: Binding(
                get: { minutes.wrappedValue != nil },
                set: { minutes.wrappedValue = $0 ? defaultMinutes : nil }
            ))
            .labelsHidden()
        }
        .frame(minHeight: 44)
    }

    /// A line under a time row that says how its time falls in the day.
    private func timeNote(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(EditorColor.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func levelButton(_ level: ReminderLevel, _ title: String, _ detail: String) -> some View {
        let isSelected = draft.reminderLevel == level
        return Button {
            draft.reminderLevel = level
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 15, weight: .semibold))
                Text(detail).font(.system(size: 12)).foregroundStyle(EditorColor.secondary)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .background(isSelected ? EditorColor.row : .clear, in: RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(isSelected ? EditorColor.accent : EditorColor.divider, lineWidth: isSelected ? 2 : 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// "Before sleep · 10 PM", or just the time when there is no anchor.
    private var secondChanceSummary: String {
        let time = Self.timeText(draft.secondChanceMinutes)
        guard let name = anchors.first(where: { $0.id == draft.secondChanceAnchorID })?.name else { return time }
        return "\(name) · \(time)"
    }

    private static func timeText(_ minutes: Int) -> String {
        let date = Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now
        return date.formatted(date: .omitted, time: .shortened)
    }

    /// Minutes after local midnight, as the `Date` today that a `DatePicker` edits.
    private func timeBinding(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(
                    bySettingHour: minutes.wrappedValue / 60,
                    minute: minutes.wrappedValue % 60,
                    second: 0,
                    of: .now
                ) ?? .now
            },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                minutes.wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            }
        )
    }

    // MARK: Store

    private func load() {
        guard !hasLoaded else { return }
        hasLoaded = true
        do {
            try readAnchors()
            if let saved = try readHabit() {
                draft = saved
                lastReadDraft = saved
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func readAnchors() throws {
        anchors = try store.anchors().map { AnchorChoice(id: $0.id, name: $0.name) }
    }

    /// The habit as the store holds it now. Nil for a new habit, and for one
    /// that is gone.
    private func readHabit() throws -> HabitDraft? {
        guard let habitID else { return nil }
        return try store.habits().first { $0.id == habitID }.map { HabitDraft(habit: $0) }
    }

    /// Runs when the app has opened its store again. What was changed in the
    /// editor is kept, and the rest takes what another phone changed. The
    /// whole draft is kept for a new habit, or one that is gone.
    private func readAgain() {
        do {
            try readAnchors()
            if let latest = try readHabit() {
                draft = draft.updated(from: lastReadDraft, to: latest)
                lastReadDraft = latest
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func addAnchor() {
        let name = newAnchorName.trimmingCharacters(in: .whitespacesAndNewlines)
        newAnchorName = ""
        guard !name.isEmpty else { return }
        do {
            let anchor = try store.appendAnchor(name: name)
            AutoSync.shared.changed()
            try readAnchors()
            draft.anchorID = anchor.id
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func save() {
        guard draft.canSave else { return }
        let secondChanceMinutes = draft.hasSecondChance ? draft.secondChanceMinutes : nil
        do {
            let chosen = try draft.chosenAnchors(in: store)
            if let habitID {
                guard let habit = try store.habits().first(where: { $0.id == habitID }) else {
                    errorMessage = "This habit no longer exists."
                    return
                }
                try store.updateHabit(
                    habit,
                    name: draft.trimmedName,
                    why: draft.trimmedWhy,
                    schedule: draft.schedule,
                    skipOnFreeDays: draft.skipOnFreeDays,
                    anchor: chosen.primary,
                    reminderMinutes: draft.reminderMinutes,
                    secondChanceAnchor: chosen.secondChance,
                    secondChanceMinutes: secondChanceMinutes,
                    windowEndMinutes: draft.windowEndMinutes,
                    reminderLevel: draft.reminderLevel
                )
            } else {
                try store.createHabit(
                    name: draft.trimmedName,
                    why: draft.trimmedWhy,
                    schedule: draft.schedule,
                    skipOnFreeDays: draft.skipOnFreeDays,
                    anchor: chosen.primary,
                    reminderMinutes: draft.reminderMinutes,
                    secondChanceAnchor: chosen.secondChance,
                    secondChanceMinutes: secondChanceMinutes,
                    windowEndMinutes: draft.windowEndMinutes,
                    reminderLevel: draft.reminderLevel
                )
            }
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        finish()
    }

    private func delete() {
        do {
            if let habitID, let habit = try store.habits().first(where: { $0.id == habitID }) {
                try store.deleteHabit(habit)
            }
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        finish()
    }

    /// After a write: the widget shows habits and the reminders follow
    /// them, so both reload too.
    private func finish() {
        WidgetCenter.shared.reloadAllTimelines()
        ReminderScheduler.refresh(store: store)
        AutoSync.shared.changed()
        onChange()
        dismiss()
    }
}

/// Lays chips out in rows, wrapping to a new row when one is full.
private struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let height = rows.last.map { $0.y + $0.height } ?? 0
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private struct Row {
        var indices: [Int] = []
        var y: CGFloat = 0
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if needed > width, !current.indices.isEmpty {
                rows.append(current)
                current = Row(y: current.y + current.height + spacing)
                current.indices = [index]
                current.width = size.width
                current.height = size.height
            } else {
                current.indices.append(index)
                current.width = needed
                current.height = max(current.height, size.height)
            }
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}

#Preview {
    let store = AnchorStore(container: try! AnchorPersistence.makeContainer(inMemory: true))
    _ = try? store.addSampleHabits()
    return HabitEditorView(store: store, habitID: nil, onChange: {})
}
