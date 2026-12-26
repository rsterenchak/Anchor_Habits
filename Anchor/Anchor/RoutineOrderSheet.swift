//
//  RoutineOrderSheet.swift
//  Anchor
//
//  The sheet behind the Habits screen's "Reorder" button: every live habit,
//  paused and not-due ones included, by name with drag handles, in routine
//  order. "Done" saves the order with `AnchorStore.setRoutineOrder(_:)` and
//  reloads the widget and the reminders.
//

import SwiftUI
import WidgetKit

struct RoutineOrderSheet: View {
    let store: AnchorStore
    /// Called after a save, before the sheet closes.
    var onSave: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @State private var rows: [Row] = []
    @State private var errorMessage: String?

    /// One habit, copied out of the store.
    struct Row: Identifiable, Equatable {
        let id: UUID
        let name: String
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
                .padding(.horizontal, 20)
            Text("Drag habits into the order you do them. Today and the widget follow it.")
                .font(.system(size: 13))
                .foregroundStyle(AppColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 20)
            List {
                ForEach(rows) { row in
                    Text(row.name)
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                        .listRowBackground(AppColor.card)
                }
                .onMove { rows.move(fromOffsets: $0, toOffset: $1) }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .environment(\.editMode, .constant(.active))
            if let errorMessage {
                Text(errorMessage)
                    .font(.system(size: 13))
                    .foregroundStyle(AppColor.secondary)
                    .padding(.horizontal, 20)
            }
        }
        .background(AppColor.background.ignoresSafeArea())
        .foregroundStyle(AppColor.text)
        .preferredColorScheme(.dark)
        .task { load() }
    }

    private var header: some View {
        HStack {
            Button("Cancel") { dismiss() }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(AppColor.secondary)
            Spacer()
            Text("Routine order")
                .font(.system(size: 16, weight: .bold))
            Spacer()
            Button("Done", action: save)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(AppColor.accent)
        }
        .frame(minHeight: 44)
        .padding(.top, 16)
    }

    private func load() {
        do {
            rows = try store.habits().map { Row(id: $0.id, name: $0.name) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// The widget's "next up" and the reminders follow the routine order, so
    /// both reload too.
    private func save() {
        do {
            try store.setRoutineOrder(rows.map(\.id))
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        WidgetCenter.shared.reloadAllTimelines()
        ReminderScheduler.refresh(store: store)
        AutoSync.shared.changed()
        onSave()
        dismiss()
    }
}

#Preview {
    let store = AnchorStore(container: try! AnchorPersistence.makeContainer(inMemory: true))
    try! store.addSampleHabits()
    return Text("Habits")
        .sheet(isPresented: .constant(true)) { RoutineOrderSheet(store: store) }
}
