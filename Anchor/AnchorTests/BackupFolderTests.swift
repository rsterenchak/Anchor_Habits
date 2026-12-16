//
//  BackupFolderTests.swift
//  AnchorTests
//

import Foundation
import Testing
@testable import Anchor

struct BackupFolderTests {
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    /// A time on a day of December 2026.
    func date(_ day: Int, hour: Int = 12, minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    // MARK: Due

    @Test func notDueWithoutAFolder() {
        #expect(!BackupFolder.isDue(hasFolder: false, lastBackup: nil, now: date(12), calendar: calendar))
        #expect(!BackupFolder.isDue(hasFolder: false, lastBackup: date(1), now: date(12), calendar: calendar))
    }

    @Test func dueWhenNeverBackedUp() {
        #expect(BackupFolder.isDue(hasFolder: true, lastBackup: nil, now: date(12), calendar: calendar))
    }

    @Test func notDueTwiceOnOneDay() {
        #expect(!BackupFolder.isDue(hasFolder: true, lastBackup: date(12, hour: 0, minute: 5), now: date(12, hour: 23, minute: 55), calendar: calendar))
    }

    @Test func dueOnTheNextDay() {
        #expect(BackupFolder.isDue(hasFolder: true, lastBackup: date(11, hour: 23, minute: 59), now: date(12, hour: 0, minute: 1), calendar: calendar))
    }

    // MARK: File name

    @Test func fileNameUsesTheLocalDay() {
        #expect(BackupFolder.fileName(for: date(12), calendar: calendar) == "Anchor backup 2026-12-12.json")
        // 23:30 in New York is already the next day in UTC.
        #expect(BackupFolder.fileName(for: date(12, hour: 23, minute: 30), calendar: calendar) == "Anchor backup 2026-12-12.json")
    }

    @Test func backupDayReadsOnlyTheAppsOwnNames() {
        #expect(BackupFolder.backupDay(inFileName: "Anchor backup 2026-12-12.json") == "2026-12-12")
        #expect(BackupFolder.backupDay(inFileName: BackupFolder.fileName(for: date(3), calendar: calendar)) == "2026-12-03")
        #expect(BackupFolder.backupDay(inFileName: "Anchor export 2026-12-12.json") == nil)
        #expect(BackupFolder.backupDay(inFileName: "Anchor backup 2026-12-12 2.json") == nil)
        #expect(BackupFolder.backupDay(inFileName: "Anchor backup 2026-12-12.json.txt") == nil)
        #expect(BackupFolder.backupDay(inFileName: "Anchor backup 26-12-12.json") == nil)
        #expect(BackupFolder.backupDay(inFileName: "Anchor backup notes.json") == nil)
        #expect(BackupFolder.backupDay(inFileName: "anchor backup 2026-12-12.json") == nil)
    }

    // MARK: Pruning

    @Test func keepsTheNewestSevenBackups() {
        let names = (1...10).map { "Anchor backup 2026-12-\(String(format: "%02d", $0)).json" }.shuffled()
        let deleted = BackupFolder.filesToDelete(from: names)
        #expect(Set(deleted) == [
            "Anchor backup 2026-12-01.json",
            "Anchor backup 2026-12-02.json",
            "Anchor backup 2026-12-03.json",
        ])
    }

    @Test func deletesNothingWithSevenOrFewer() {
        let names = (1...7).map { "Anchor backup 2026-12-0\($0).json" }
        #expect(BackupFolder.filesToDelete(from: names).isEmpty)
        #expect(BackupFolder.filesToDelete(from: []).isEmpty)
    }

    @Test func neverDeletesOtherFiles() {
        let backups = (1...9).map { "Anchor backup 2026-12-0\($0).json" }
        let others = [
            "Anchor export 2026-11-01.json",
            "Anchor backup 2026-11-01 copy.json",
            "Notes.txt",
            "Anchor backup 2026-11-01.json.bak",
        ]
        let deleted = BackupFolder.filesToDelete(from: others + backups)
        #expect(Set(deleted) == ["Anchor backup 2026-12-01.json", "Anchor backup 2026-12-02.json"])
    }

    @Test func newestIsJudgedAcrossYears() {
        let names = (1...7).map { "Anchor backup 2027-01-0\($0).json" } + ["Anchor backup 2026-12-31.json"]
        #expect(BackupFolder.filesToDelete(from: names) == ["Anchor backup 2026-12-31.json"])
    }

    // MARK: Row text

    func rowText(folder: String? = "Backups", reachable: Bool = true, last: Date?, failed: Bool = false, now: Date) -> String {
        BackupFolder.rowText(folderName: folder, isReachable: reachable, lastBackup: last, lastBackupFailed: failed, now: now, calendar: calendar)
    }

    @Test func rowIsOffWithoutAFolder() {
        #expect(rowText(folder: nil, reachable: false, last: nil, now: date(12)) == "Off")
    }

    @Test func rowShowsTheFolderAndTheLastBackup() {
        #expect(rowText(last: date(12, hour: 1), now: date(12, hour: 22)) == "Backups · today")
        #expect(rowText(last: date(11, hour: 23), now: date(12, hour: 1)) == "Backups · yesterday")
        #expect(rowText(last: date(8), now: date(12)) == "Backups · 4 days ago")
        #expect(rowText(last: nil, now: date(12)) == "Backups · no backup yet")
    }

    @Test func rowShowsAnUnreachableFolder() {
        #expect(rowText(reachable: false, last: date(12), now: date(12)) == "Folder not found")
        #expect(rowText(reachable: false, last: date(12), failed: true, now: date(12)) == "Folder not found")
    }

    @Test func rowShowsAFailedBackup() {
        #expect(rowText(last: date(10), failed: true, now: date(12)) == "Backups · Backup failed")
    }

    @Test func aBackupFromALaterDayReadsAsToday() {
        // The clock was moved back since the last backup.
        #expect(rowText(last: date(13), now: date(12)) == "Backups · today")
    }
}

/// The file work, against a folder in the temporary directory.
struct BackupWriterTests {
    func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("BackupWriterTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    func bookmark(for folder: URL) throws -> Data {
        try folder.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    @Test func writesTheFileAndPrunesOnlyOldBackups() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let old = (1...8).map { "Anchor backup 2026-11-0\($0).json" }
        let others = ["Notes.txt", "Anchor export 2026-11-01.json"]
        for name in old + others {
            try Data("old".utf8).write(to: folder.appendingPathComponent(name))
        }

        let data = Data("{\"formatVersion\":1}".utf8)
        _ = try BackupWriter.write(data, named: "Anchor backup 2026-12-12.json", bookmark: bookmark(for: folder))

        let names = Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
        #expect(try Data(contentsOf: folder.appendingPathComponent("Anchor backup 2026-12-12.json")) == data)
        #expect(names == Set(others + ["Anchor backup 2026-12-12.json"] + (3...8).map { "Anchor backup 2026-11-0\($0).json" }))
    }

    @Test func replacesTodaysBackup() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let name = "Anchor backup 2026-12-12.json"
        try Data("first".utf8).write(to: folder.appendingPathComponent(name))

        _ = try BackupWriter.write(Data("second".utf8), named: name, bookmark: bookmark(for: folder))

        #expect(try Data(contentsOf: folder.appendingPathComponent(name)) == Data("second".utf8))
    }

    @Test func aMissingFolderIsUnreachable() throws {
        let folder = try makeFolder()
        let saved = try bookmark(for: folder)
        try FileManager.default.removeItem(at: folder)

        #expect(!BackupWriter.isReachable(bookmark: saved))
        #expect(throws: BackupError.self) {
            try BackupWriter.write(Data(), named: "Anchor backup 2026-12-12.json", bookmark: saved)
        }
    }
}
