//
//  RestoreRow.swift
//  Anchor
//
//  The Habits screen's "Restore from backup" row. Tapping it opens the file
//  picker for one export file, in the backup folder when one is set. The
//  file is read and previewed, and nothing is written until the
//  confirmation's Restore is tapped. The restore only adds (DataRestore).
//
//  The row owns its file picker and alerts: HabitsView already has a file
//  picker for the backup folder, and two on one view do not both fire.
//

import SwiftUI
import UniformTypeIdentifiers
import WidgetKit

struct RestoreRow: View {
    let store: AnchorStore
    /// Reads the Habits screen again after a restore.
    var onRestore: () -> Void = {}
    /// Reopens the store, as a return to the foreground does, once the
    /// message of a restore that took the file's work days and day start is
    /// closed.
    var reloadStore: () -> Void = {}

    @State private var isPicking = false
    @State private var alert: RestoreAlert?

    var body: some View {
        Button { isPicking = true } label: {
            HStack {
                Text("Restore from backup")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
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
        .accessibilityHint("Picks a backup file and shows what restoring it would add")
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.json]) { result in
            open(result)
        }
        .fileDialogDefaultDirectory(isPicking ? Self.backupFolderURL() : nil)
        .alert(
            alert?.title ?? "",
            isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } }),
            presenting: alert
        ) { shown in
            if case .confirm(let file, _, _) = shown {
                Button("Cancel", role: .cancel) {}
                // After the alert has closed, so the binding's reset does
                // not clear the "Restore complete" alert.
                Button("Restore") { Task { restore(file) } }
            } else if case .completed(_, takesSettings: true) = shown {
                // Reopening the store rebuilds the Habits tab and this row
                // with it, so it waits until the message has been read.
                Button("OK", role: .cancel) { Task { reloadStore() } }
            } else {
                Button("OK", role: .cancel) {}
            }
        } message: { shown in
            Text(shown.message)
        }
    }

    /// The backup folder, when one is set and can be reached.
    private static func backupFolderURL() -> URL? {
        guard let bookmark = BackupFolder.bookmark, BackupFolder.isReachable() else { return nil }
        var isStale = false
        return try? URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &isStale)
    }

    /// Reads the picked file off the main actor, then previews it.
    private func open(_ result: Result<URL, Error>) {
        let url: URL
        do {
            url = try result.get()
        } catch {
            alert = .failed(title: "Can't open this file", message: error.localizedDescription)
            return
        }
        Task {
            do {
                // File coordination can wait on iCloud to download the file.
                let file = try await Task.detached(priority: .userInitiated) {
                    try BackupReader.read(url)
                }.value
                let summary = try store.restorePreview(of: file)
                let title = DataRestore.backupTitle(exportedAt: file.exportedAt, calendar: store.calendar)
                alert = summary.totalAdded == 0
                    ? .nothingToAdd(title: title, message: DataRestore.confirmationMessage(for: summary))
                    : .confirm(file, title: title, message: DataRestore.confirmationMessage(for: summary))
            } catch {
                alert = .failed(title: "Can't restore this file", message: error.localizedDescription)
            }
        }
    }

    /// Restores the file, then reloads the widget, the reminders and the
    /// Habits screen, and says what was added. When the settings were taken,
    /// closing that message reopens the store.
    private func restore(_ file: DataExport) {
        do {
            let summary = try store.restore(file)
            WidgetCenter.shared.reloadAllTimelines()
            // Answering the permission prompt makes the app active again, which
            // reopens the store and would take the message away. When closing
            // the message reopens it, that refresh asks instead.
            ReminderScheduler.refresh(store: store, askPermission: !summary.takesSettings)
            AutoSync.shared.changed()
            onRestore()
            alert = .completed(
                message: DataRestore.completedMessage(for: summary),
                takesSettings: summary.takesSettings
            )
        } catch {
            alert = .failed(title: "Restore failed", message: error.localizedDescription)
        }
    }
}

/// The alert the row is showing.
private enum RestoreAlert {
    /// A file that adds something, waiting for Restore or Cancel.
    case confirm(DataExport, title: String, message: String)
    case nothingToAdd(title: String, message: String)
    /// `takesSettings` when the restore took the file's work days and day
    /// start, so the store is opened again once the message is closed.
    case completed(message: String, takesSettings: Bool)
    case failed(title: String, message: String)

    var title: String {
        switch self {
        case .confirm(_, let title, _), .nothingToAdd(let title, _), .failed(let title, _): title
        case .completed: "Restore complete"
        }
    }

    var message: String {
        switch self {
        case .confirm(_, _, let message), .nothingToAdd(_, let message),
             .completed(let message, _), .failed(_, let message): message
        }
    }
}

/// Reads a picked export file, safe to run off the main actor.
nonisolated enum BackupReader {
    /// Reads and decodes the file at `url`, inside its security scope and
    /// through file coordination, so a file in iCloud Drive that is not
    /// downloaded yet is fetched first.
    static func read(_ url: URL) throws -> DataExport {
        // False for a file that needs no scope, such as a temporary file.
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var result: Result<Data, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { url in
            result = Result { try Data(contentsOf: url) }
        }
        if let coordinationError {
            throw coordinationError
        }
        guard let result else { throw CocoaError(.fileReadUnknown) }
        return try DataRestore.decodeBackup(try result.get())
    }
}
