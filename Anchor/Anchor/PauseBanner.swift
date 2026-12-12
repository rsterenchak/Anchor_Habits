//
//  PauseBanner.swift
//  Anchor
//
//  The pause banner from docs/mockups/pause-banner.html, at the top of the
//  Today screen on every day a pause covers: what is paused and until when,
//  with "Add a day" and "End pause now".
//

import SwiftUI

struct PauseBanner: View {
    /// "2 habits paused · Sick".
    let title: String
    /// "Workout, Fiber. Back Monday."
    let detail: String
    /// False once the last day is 30 days after the first.
    let canExtend: Bool
    /// Tapping the banner outside the two buttons, which opens the sheet.
    let edit: () -> Void
    let addDay: () -> Void
    let end: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: edit) {
                HStack(spacing: 10) {
                    Image(systemName: "pause")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(AppColor.secondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.system(size: 14, weight: .bold))
                        Text(detail)
                            .font(.system(size: 12))
                            .foregroundStyle(AppColor.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Edits the pause")
            HStack(spacing: 8) {
                action("Add a day", action: addDay)
                    .disabled(!canExtend)
                    .opacity(canExtend ? 1 : 0.4)
                action("End pause now", action: end)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(AppColor.card, in: RoundedRectangle(cornerRadius: 14))
    }

    private func action(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(AppColor.border, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

#Preview {
    PauseBanner(
        title: "2 habits paused · Sick",
        detail: "LeetCode or debugging drill, Workout. Back Monday.",
        canExtend: true,
        edit: {},
        addDay: {},
        end: {}
    )
    .padding(20)
    .background(AppColor.background)
    .foregroundStyle(AppColor.text)
    .preferredColorScheme(.dark)
}
