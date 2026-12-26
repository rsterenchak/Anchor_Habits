//
//  AutoSyncTests.swift
//  AnchorTests
//

import Foundation
import Testing
@testable import Anchor

/// An `AutoSync` whose waits the test ends by hand and whose syncs only count.
@MainActor
private final class Harness {
    enum Call: Equatable {
        case afterChange
        case leavingAfterChange
        case leaving
    }

    private(set) var calls: [Call] = []
    /// The stores synced, in the order of `calls`.
    private(set) var stores: [AnchorStore] = []
    /// The waits that have begun and not been ended.
    private var waits: [CheckedContinuation<Void, Never>] = []
    private(set) var autoSync: AutoSync!
    let settings: UserDefaults
    /// The time `autoSync` goes by.
    var now = Date(timeIntervalSince1970: 1_798_000_000)
    private let suiteName = "AutoSyncTests-\(UUID().uuidString)"

    init(store: AnchorStore?) {
        settings = UserDefaults(suiteName: suiteName)!
        autoSync = AutoSync(
            wait: { [unowned self] in await withCheckedContinuation { self.waits.append($0) } },
            syncAfterChange: { [unowned self] in self.record(.afterChange, $0) },
            leaveAfterChange: { [unowned self] in self.record(.leavingAfterChange, $0) },
            leave: { [unowned self] in self.record(.leaving, $0) },
            settings: settings,
            now: { [unowned self] in self.now }
        )
        autoSync.store = store
    }

    deinit {
        settings.removePersistentDomain(forName: suiteName)
    }

    private func record(_ call: Call, _ store: AnchorStore) {
        calls.append(call)
        stores.append(store)
    }

    /// Makes a change, and returns once its wait has begun.
    func change() async {
        let begun = waits.count
        autoSync.changed()
        while waits.count == begun { await Task.yield() }
    }

    /// Ends every wait, those cancelled meanwhile too, and lets what follows
    /// them run.
    func endWaits() async {
        waits.forEach { $0.resume() }
        waits = []
        await settle()
    }

    /// Long enough for the tasks that can run to finish: they all run on the
    /// main actor and none of them sleeps.
    func settle() async {
        for _ in 0..<100 { await Task.yield() }
    }
}

@MainActor
struct AutoSyncTests {
    func makeStore() throws -> AnchorStore {
        AnchorStore(container: try AnchorPersistence.makeContainer(inMemory: true))
    }

    @Test func aChangeSyncsOnceTheWaitEnds() async throws {
        let harness = Harness(store: try makeStore())
        await harness.change()
        await harness.settle()
        #expect(harness.calls.isEmpty)
        await harness.endWaits()
        #expect(harness.calls == [.afterChange])
    }

    @Test func changesInsideTheWaitMakeOneSync() async throws {
        let harness = Harness(store: try makeStore())
        for _ in 0..<5 { await harness.change() }
        #expect(harness.calls.isEmpty)
        await harness.endWaits()
        #expect(harness.calls == [.afterChange])
    }

    @Test func aChangeAfterTheSyncMakesASecond() async throws {
        let harness = Harness(store: try makeStore())
        await harness.change()
        await harness.endWaits()
        await harness.change()
        #expect(harness.calls == [.afterChange])
        await harness.endWaits()
        #expect(harness.calls == [.afterChange, .afterChange])
    }

    @Test func leavingWithAChangeWaitingSyncsAtOnce() async throws {
        let harness = Harness(store: try makeStore())
        await harness.change()
        await harness.autoSync.appLeft()
        #expect(harness.calls == [.leavingAfterChange])
        // The cancelled wait adds none.
        await harness.endWaits()
        #expect(harness.calls == [.leavingAfterChange])
    }

    @Test func leavingWithNothingWaitingSyncsOnce() async throws {
        let harness = Harness(store: try makeStore())
        await harness.autoSync.appLeft()
        #expect(harness.calls == [.leaving])

        // A change whose sync has run no longer waits.
        await harness.change()
        await harness.endWaits()
        await harness.autoSync.appLeft()
        #expect(harness.calls == [.leaving, .afterChange, .leaving])
    }

    @Test func theStoreHeldWhenTheWaitEndsIsSynced() async throws {
        let harness = Harness(store: try makeStore())
        await harness.change()
        let reopened = try makeStore()
        harness.autoSync.store = reopened
        await harness.endWaits()
        #expect(harness.stores.count == 1)
        #expect(harness.stores.first === reopened)
    }

    @Test func withNoStoreNothingIsSynced() async {
        let harness = Harness(store: nil)
        await harness.change()
        await harness.endWaits()
        await harness.change()
        await harness.autoSync.appLeft()
        await harness.autoSync.appLeft()
        await harness.endWaits()
        #expect(harness.calls.isEmpty)
    }

    @Test func aChangeHoldsOffTheWidgetsReadForFiveMinutesAndNeverBack() async throws {
        let harness = Harness(store: try makeStore())
        var notBefore: Date? { harness.settings.object(forKey: "widgetDownloadNotBefore") as? Date }
        let start = harness.now
        await harness.change()
        #expect(notBefore == start.addingTimeInterval(300))
        harness.now = start.addingTimeInterval(60)
        await harness.change()
        #expect(notBefore == start.addingTimeInterval(360))
        harness.now = start
        await harness.change()
        #expect(notBefore == start.addingTimeInterval(360))
        await harness.endWaits()
    }
}
