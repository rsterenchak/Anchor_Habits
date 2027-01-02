//
//  BackupFolder.swift
//  Anchor
//
//  The Habits screen's "Backup folder": once a folder is picked, the app
//  writes the export file into it each day it becomes active or handles a
//  reminder's button, and keeps the newest seven of its own backups there.
//
//  The folder is kept as a security-scoped bookmark in the App Group's
//  UserDefaults. Files are written through file coordination so an iCloud
//  Drive folder works. A failed backup is recorded for the row to show and
//  never stops the app. A store with no habit and no check-off in it is not
//  backed up, so a new phone never replaces a good backup with one that holds
//  no habits.
//
//  Writing to the folder from a background launch, as a reminder's Done
//  button does, has not been confirmed to work.
//

import Foundation

/// The rules for backups, as pure functions, and the backup itself.
enum BackupFolder {
    /// How many of its own backup files the app keeps in the folder.
    nonisolated static let keptBackups = 7

    // MARK: Rules

    /// Whether a backup should be written now: a folder is set and no backup
    /// has been written yet on `now`'s day.
    nonisolated static func isDue(hasFolder: Bool, lastBackup: Date?, now: Date, calendar: Calendar = .current) -> Bool {
        guard hasFolder else { return false }
        guard let lastBackup else { return true }
        return !calendar.isDate(lastBackup, inSameDayAs: now)
    }

    /// Whether an export holds a habit or a check-off, soft-deleted ones
    /// included. One with neither is not worth writing, whatever else it
    /// holds: a phone with no habits yet stores a day override when its day
    /// type is switched, and its backup would replace the day's good one from
    /// another phone, and in time push the other good ones out.
    nonisolated static func isWorthWriting(_ export: DataExport) -> Bool {
        !export.habits.isEmpty || !export.completions.isEmpty
    }

    /// "Anchor backup 2026-12-12.json", with the local day of `date`.
    nonisolated static func fileName(for date: Date, calendar: Calendar = .current) -> String {
        "Anchor backup \(DayKey.string(for: date, calendar: calendar)).json"
    }

    /// The day in a backup file's name, such as "2026-12-12", or nil when the
    /// name is not exactly one `fileName(for:calendar:)` would write.
    nonisolated static func backupDay(inFileName name: String) -> String? {
        let prefix = "Anchor backup "
        let suffix = ".json"
        guard name.hasPrefix(prefix), name.hasSuffix(suffix) else { return nil }
        let day = String(name.dropFirst(prefix.count).dropLast(suffix.count))
        let digits = day.split(separator: "-", omittingEmptySubsequences: false)
        guard digits.count == 3,
              digits[0].count == 4, digits[1].count == 2, digits[2].count == 2,
              digits.allSatisfy({ $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }) else { return nil }
        return day
    }

    /// Which of the folder's files to delete: the app's own backups beyond
    /// the newest `keeping`, newest judged by the day in the name. Any other
    /// file is left alone.
    nonisolated static func filesToDelete(from names: [String], keeping: Int = keptBackups) -> [String] {
        let backups = names
            .compactMap { name in backupDay(inFileName: name).map { (name: name, day: $0) } }
            .sorted { $0.day > $1.day }
        return backups.dropFirst(max(keeping, 0)).map(\.name)
    }

    /// The row's value text: "Off" with no folder, "Folder not found" when
    /// it can no longer be reached, "<folder> · Backup failed" after a failed
    /// write, otherwise "<folder> · today", "yesterday", "4 days ago" or
    /// "no backup yet".
    nonisolated static func rowText(
        folderName: String?,
        isReachable: Bool,
        lastBackup: Date?,
        lastBackupFailed: Bool,
        now: Date,
        calendar: Calendar = .current
    ) -> String {
        guard let folderName else { return "Off" }
        guard isReachable else { return "Folder not found" }
        if lastBackupFailed { return "\(folderName) · Backup failed" }
        guard let lastBackup else { return "\(folderName) · no backup yet" }
        let days = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: lastBackup),
            to: calendar.startOfDay(for: now)
        ).day ?? 0
        let when = switch days {
        case ...0: "today"
        case 1: "yesterday"
        default: "\(days) days ago"
        }
        return "\(folderName) · \(when)"
    }

    // MARK: Settings

    /// The App Group's UserDefaults keys. New keys only; none is renamed.
    private static let bookmarkKey = "backupFolderBookmark"
    private static let folderNameKey = "backupFolderName"
    private static let lastBackupKey = "lastBackupDate"
    private static let lastErrorKey = "lastBackupError"

    private static var defaults: UserDefaults { UserDefaults(suiteName: OwnerID.appGroup) ?? .standard }

    static var bookmark: Data? { defaults.data(forKey: bookmarkKey) }
    static var folderName: String? { defaults.string(forKey: folderNameKey) }
    static var lastBackup: Date? { defaults.object(forKey: lastBackupKey) as? Date }
    static var lastError: String? { defaults.string(forKey: lastErrorKey) }

    /// Posted after a backup is written or fails, or the folder changes, so
    /// the Habits screen can read its row again.
    static let didChange = Notification.Name("BackupFolder.didChange")

    /// Keeps the folder the user picked in the system folder picker. Its URL
    /// is security-scoped only until the bookmark is made, so this runs as
    /// soon as the picker returns.
    static func choose(_ url: URL) throws {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let bookmark = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        defaults.set(bookmark, forKey: bookmarkKey)
        defaults.set(url.lastPathComponent, forKey: folderNameKey)
        defaults.removeObject(forKey: lastBackupKey)
        defaults.removeObject(forKey: lastErrorKey)
        NotificationCenter.default.post(name: didChange, object: nil)
    }

    /// Forgets the folder. The backups already in it stay.
    static func turnOff() {
        for key in [bookmarkKey, folderNameKey, lastBackupKey, lastErrorKey] {
            defaults.removeObject(forKey: key)
        }
        NotificationCenter.default.post(name: didChange, object: nil)
    }

    /// Whether the folder can be opened now. False with no folder set.
    static func isReachable() -> Bool {
        guard let bookmark else { return false }
        return BackupWriter.isReachable(bookmark: bookmark)
    }

    /// The row's value text for now.
    static func rowText(now: Date = .now, calendar: Calendar = .current) -> String {
        rowText(
            folderName: bookmark == nil ? nil : (folderName ?? "Folder"),
            isReachable: isReachable(),
            lastBackup: lastBackup,
            lastBackupFailed: lastError != nil,
            now: now,
            calendar: calendar
        )
    }

    // MARK: Backing up

    /// Set while a backup is being written, so two triggers at once write
    /// one backup.
    private static var isBackingUp = false

    /// Writes a backup when one is due. Call only with a store that opened.
    static func backUpIfDue(store: AnchorStore, now: Date = .now) async {
        guard isDue(hasFolder: bookmark != nil, lastBackup: lastBackup, now: now, calendar: store.calendar) else { return }
        await backUp(store: store, now: now)
    }

    /// Writes a backup now, due or not, then deletes the app's backups beyond
    /// the newest seven. The outcome is recorded for the row; nothing is
    /// thrown. A store with no record writes, deletes and records nothing, so
    /// a backup stays due. Call only with a store that opened.
    static func backUp(store: AnchorStore, now: Date = .now) async {
        guard let bookmark, !isBackingUp else { return }
        isBackingUp = true
        defer {
            isBackingUp = false
            NotificationCenter.default.post(name: didChange, object: nil)
        }
        do {
            let export = try store.dataExport(at: now)
            guard isWorthWriting(export) else { return }
            let data = try export.encoded()
            let name = fileName(for: now, calendar: store.calendar)
            // File coordination can wait on iCloud, so it runs off the main actor.
            let refreshed = try await Task.detached(priority: .utility) {
                try BackupWriter.write(data, named: name, bookmark: bookmark)
            }.value
            if let refreshed {
                defaults.set(refreshed, forKey: bookmarkKey)
            }
            defaults.set(now, forKey: lastBackupKey)
            defaults.removeObject(forKey: lastErrorKey)
        } catch {
            defaults.set(error.localizedDescription, forKey: lastErrorKey)
        }
    }
}

/// The folder can no longer be opened from its bookmark.
nonisolated enum BackupError: LocalizedError {
    case folderUnreachable

    var errorDescription: String? {
        switch self {
        case .folderUnreachable: "The backup folder can no longer be reached."
        }
    }
}

/// The file work behind a backup, safe to run off the main actor.
nonisolated enum BackupWriter {
    /// Opens the folder from its bookmark for the length of `body`.
    /// `body` gets the folder and, when the bookmark was stale, a fresh one.
    private static func withFolder<T>(bookmark: Data, _ body: (URL, Data?) throws -> T) throws -> T {
        var isStale = false
        guard let folder = try? URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &isStale) else {
            throw BackupError.folderUnreachable
        }
        // False for a folder that needs no scope, such as one inside the
        // app's own container; the check below decides whether it can be used.
        let accessing = folder.startAccessingSecurityScopedResource()
        defer { if accessing { folder.stopAccessingSecurityScopedResource() } }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw BackupError.folderUnreachable
        }
        let refreshed = isStale
            ? try? folder.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
            : nil
        return try body(folder, refreshed)
    }

    static func isReachable(bookmark: Data) -> Bool {
        (try? withFolder(bookmark: bookmark) { _, _ in true }) ?? false
    }

    /// Writes `data` to the folder as `name`, replacing a file of that name,
    /// then deletes the app's backups beyond the newest seven. Returns a
    /// fresh bookmark when the old one was stale.
    static func write(_ data: Data, named name: String, bookmark: Data) throws -> Data? {
        try withFolder(bookmark: bookmark) { folder, refreshed in
            let coordinator = NSFileCoordinator()
            let file = folder.appendingPathComponent(name, isDirectory: false)

            var coordinationError: NSError?
            var writeError: Error?
            coordinator.coordinate(writingItemAt: file, options: .forReplacing, error: &coordinationError) { url in
                do {
                    try data.write(to: url, options: .atomic)
                } catch {
                    writeError = error
                }
            }
            if let error = coordinationError ?? writeError {
                throw error
            }

            // Pruning is tidying: a failure here leaves an extra file, not a
            // failed backup.
            var names: [String] = []
            coordinator.coordinate(readingItemAt: folder, options: [], error: nil) { url in
                names = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
            }
            for old in BackupFolder.filesToDelete(from: names) {
                let oldFile = folder.appendingPathComponent(old, isDirectory: false)
                coordinator.coordinate(writingItemAt: oldFile, options: .forDeleting, error: nil) { url in
                    try? FileManager.default.removeItem(at: url)
                }
            }
            return refreshed
        }
    }
}
