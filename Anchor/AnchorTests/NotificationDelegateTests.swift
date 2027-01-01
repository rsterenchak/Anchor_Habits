//
//  NotificationDelegateTests.swift
//  AnchorTests
//

import Foundation
import Testing
import UserNotifications
@testable import Anchor

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct NotificationDelegateTests {
    nonisolated enum Event: Equatable {
        case workBegan
        case workEnded
        case handlerCalled(onMainThread: Bool)
    }

    /// The events up to the handler's first call, and any that come after it.
    private func collect(
        _ events: AsyncStream<Event>, _ log: AsyncStream<Event>.Continuation
    ) async -> [Event] {
        var seen: [Event] = []
        for await event in events {
            seen.append(event)
            if case .handlerCalled = event { break }
        }
        await settle()
        log.finish()
        for await event in events { seen.append(event) }
        return seen
    }

    /// Long enough for a handler called too early, or twice, to show.
    private func settle() async {
        for _ in 0..<100 { await Task.yield() }
    }

    @Test func theHandlerIsCalledOnceOnTheMainThreadAfterWorkThatWaits() async {
        let (events, log) = AsyncStream.makeStream(of: Event.self)
        let (gate, opener) = AsyncStream.makeStream(of: Void.self)
        NotificationDelegate.carryOut({
            log.yield(.workBegan)
            for await _ in gate {}
            log.yield(.workEnded)
        }, then: {
            log.yield(.handlerCalled(onMainThread: Thread.isMainThread))
        })
        await settle()
        opener.finish()
        #expect(await collect(events, log) == [.workBegan, .workEnded, .handlerCalled(onMainThread: true)])
    }

    /// As for an ignored answer, whose work returns at once.
    @Test func workThatDoesNothingStillCallsTheHandlerOnceOnTheMainThread() async {
        let (events, log) = AsyncStream.makeStream(of: Event.self)
        NotificationDelegate.carryOut({}, then: {
            log.yield(.handlerCalled(onMainThread: Thread.isMainThread))
        })
        #expect(await collect(events, log) == [.handlerCalled(onMainThread: true)])
    }

    /// The system may deliver an answer on any thread.
    @Test func anAnswerFromABackgroundThreadCallsTheHandlerOnTheMainThread() async {
        let (events, log) = AsyncStream.makeStream(of: Event.self)
        await Task.detached {
            NotificationDelegate.carryOut({
                log.yield(.workEnded)
            }, then: {
                log.yield(.handlerCalled(onMainThread: Thread.isMainThread))
            })
        }.value
        #expect(await collect(events, log) == [.workEnded, .handlerCalled(onMainThread: true)])
    }

    /// The method is optional in the protocol, so a signature that does not
    /// match it compiles and is never called.
    @Test func theSystemFindsTheMethodThatAnswersAReminder() {
        let selector = #selector(
            UNUserNotificationCenterDelegate.userNotificationCenter(_:didReceive:withCompletionHandler:)
        )
        #expect(NotificationDelegate().responds(to: selector))
    }
}
