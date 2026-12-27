// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import Observation
import RNSKit
import Testing

/// What the log screen shows while events arrive: the rows stay, only the count goes up.
@MainActor
@Suite("Activity log stays still")
struct ActivityLogFeedTests {
    /// The time the tests run at.
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)
    /// Maya's full address.
    private static let maya = "ed07a51f6e5f4513ac92c9442d908122"

    /// A log with `count` connection events a second apart, the last one at `now`.
    private func log(_ count: Int, limit: Int = 5000) -> ActivityLog {
        let log = ActivityLog(file: nil, retention: ActivityRetention(maximumCount: limit, maximumAge: 7 * 24 * 3600), now: { Self.now })
        for index in 0..<count {
            log.record(line: "Connecting to hub\(index).example:4242", at: Self.now.addingTimeInterval(Double(index - count + 1)))
        }
        return log
    }

    /// A feed that has opened `log`.
    private func feed(_ log: ActivityLog, interval: Duration = .zero, now: @escaping () -> Date = { ActivityLogFeedTests.now }) -> ActivityLogFeed {
        let feed = ActivityLogFeed(interval: interval, now: now)
        feed.open(log) { log.context(contacts: nil) }
        return feed
    }

    /// Waits until a condition holds, at most ten seconds.
    private func wait(for condition: () -> Bool) async {
        for _ in 0..<1000 where !condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test("Opening shows the newest events, newest first, equal times by capture sequence")
    func opening() {
        let log = log(4)
        log.record(line: "Connecting to same.example:4242", at: Self.now)
        let feed = feed(log)
        #expect(feed.rows.map(\.id) == [5, 4, 3, 2, 1])
        #expect(feed.waitingCount == 0)
        #expect(!feed.hasEarlier)
        #expect(!feed.isLogEmpty)
    }

    @Test("New events only raise the count, until New events shows them and the list is still again")
    func stillAndNewEvents() async {
        let log = log(3)
        let feed = feed(log)
        log.record(line: "Connecting to a:1", at: Self.now)
        log.record(line: "Connecting to b:1", at: Self.now)
        await wait { feed.waitingCount == 2 }
        #expect(feed.waitingCount == 2)
        #expect(feed.rows.map(\.id) == [3, 2, 1])

        feed.showNewest()
        #expect(feed.rows.map(\.id) == [5, 4, 3, 2, 1])
        #expect(feed.waitingCount == 0)

        log.record(line: "Connecting to c:1", at: Self.now)
        await wait { feed.waitingCount == 1 }
        #expect(feed.waitingCount == 1)
        #expect(feed.rows.map(\.id) == [5, 4, 3, 2, 1])
    }

    @Test("An event with an older time waits too, then takes its place by time")
    func lateEvent() {
        let log = log(3)
        let feed = feed(log)
        log.record(line: "Connecting to late:1", at: Self.now.addingTimeInterval(-1.5))
        feed.catchUp()
        #expect(feed.rows.map(\.id) == [3, 2, 1])
        #expect(feed.waitingCount == 1)
        feed.showNewest()
        #expect(feed.rows.map(\.id) == [3, 2, 4, 1])
    }

    @Test("An empty log shows its first events by itself, then is still")
    func emptyLog() async {
        let log = log(0)
        let feed = feed(log)
        #expect(feed.isLogEmpty)
        log.record(line: "Connecting to a:1", at: Self.now)
        await wait { !feed.rows.isEmpty }
        #expect(feed.rows.map(\.id) == [1])
        #expect(!feed.isLogEmpty)
        log.record(line: "Connecting to b:1", at: Self.now)
        await wait { feed.waitingCount == 1 }
        #expect(feed.rows.map(\.id) == [1])
        #expect(feed.waitingCount == 1)
    }

    @Test("A cleared log is empty at once and shows the next events, also at the end of the list")
    func clearedLog() {
        let log = log(5)
        let feed = feed(log)
        log.record(line: "Connecting to waiting:1", at: Self.now)
        feed.catchUp()
        feed.isAtEnd = true
        log.clear()
        log.record(line: "Connecting to a:1", at: Self.now)
        feed.catchUp()
        #expect(feed.rows.map(\.id) == [7])
        #expect(feed.waitingCount == 0)

        log.clear()
        feed.filterChanged()
        #expect(feed.rows.isEmpty)
        #expect(feed.isLogEmpty)
        #expect(feed.waitingCount == 0)
    }

    @Test("A filter shows the newest matches, counts only matches, and without any shows the first")
    func filters() {
        let log = log(3)
        let feed = feed(log)
        log.record(line: "INBOX failed: no propagation node answered", at: Self.now)
        log.filter.problemsOnly = true
        feed.filterChanged()
        #expect(feed.rows.map(\.id) == [4])
        log.record(line: "Connecting to a:1", at: Self.now)
        feed.catchUp()
        #expect(feed.waitingCount == 0)
        log.record(line: "INBOX failed: no propagation node answered", at: Self.now)
        feed.catchUp()
        #expect(feed.rows.map(\.id) == [4])
        #expect(feed.waitingCount == 1)

        log.filter = ActivityLogFilter(query: "north")
        feed.filterChanged()
        #expect(feed.rows.isEmpty)
        #expect(!feed.isLogEmpty)
        log.record(line: "Connecting to south:1", at: Self.now)
        feed.catchUp()
        #expect(feed.rows.isEmpty)
        #expect(feed.waitingCount == 0)
        log.record(line: "Connecting to north:1", at: Self.now)
        feed.catchUp()
        #expect(feed.rows.map(\.id) == [8])
        log.record(line: "Connecting to north:1", at: Self.now)
        feed.catchUp()
        #expect(feed.rows.map(\.id) == [8])
        #expect(feed.waitingCount == 1)
    }

    @Test("Returning from the details keeps the rows, also earlier ones, and the count goes on")
    func returning() {
        let log = log(700)
        let feed = feed(log)
        #expect(feed.rows.count == ActivityLogFeed.rowStep)
        #expect(feed.hasEarlier)
        feed.showEarlier()
        let rows = feed.rows.map(\.id)
        #expect(rows == Array((101...700).reversed()))
        log.record(line: "Connecting to a:1", at: Self.now)
        feed.open(log) { log.context(contacts: nil) }
        #expect(feed.rows.map(\.id) == rows)
        #expect(feed.waitingCount == 1)
        feed.showEarlier()
        #expect(feed.rows.count == 700)
        #expect(!feed.hasEarlier)
    }

    @Test("At the limit the rows stay while the oldest events leave the log")
    func fullLog() {
        let log = log(5000)
        let feed = feed(log)
        let rows = feed.rows.map(\.id)
        for index in 0..<400 {
            log.record(line: "Connecting to new\(index):1", at: Self.now)
        }
        feed.catchUp()
        #expect(log.events.count == 5000)
        #expect(feed.rows.map(\.id) == rows)
        #expect(feed.waitingCount == 400)
        #expect(feed.hasEarlier)
    }

    @Test("Evicted rows leave the end of the list; when all are gone the newest are shown")
    func evictedRows() {
        let log = log(10, limit: 10)
        let feed = feed(log)
        for index in 0..<4 {
            log.record(line: "Connecting to new\(index):1", at: Self.now)
        }
        feed.catchUp()
        #expect(feed.rows.map(\.id) == [10, 9, 8, 7, 6, 5])
        #expect(feed.waitingCount == 4)
        for index in 0..<8 {
            log.record(line: "Connecting to newer\(index):1", at: Self.now)
        }
        feed.catchUp()
        #expect(feed.rows.map(\.id) == Array((13...22).reversed()))
        #expect(feed.waitingCount == 0)
    }

    @Test("Expired rows stay while the reader is at the end, and go when the reader leaves it")
    func readingTheEnd() {
        let log = log(10, limit: 10)
        let feed = feed(log)
        feed.isAtEnd = true
        for index in 0..<4 {
            log.record(line: "Connecting to new\(index):1", at: Self.now)
        }
        feed.catchUp()
        #expect(feed.rows.map(\.id) == Array((1...10).reversed()))
        #expect(feed.waitingCount == 4)
        feed.isAtEnd = false
        #expect(feed.rows.map(\.id) == [10, 9, 8, 7, 6, 5])
        #expect(feed.waitingCount == 4)
    }

    @Test("Midnight changes only the day of the titles, with the rows in their groups")
    func midnight() throws {
        let start = Calendar.current.startOfDay(for: Self.now)
        var clock = start.addingTimeInterval(-10)
        let log = ActivityLog(file: nil, now: { clock })
        log.record(line: "Connecting to a:1", at: clock)
        let feed = feed(log, now: { clock })
        let day = try #require(ActivityPresentation.days(of: feed.rows).first?.day)
        #expect(ActivityPresentation.dayTitle(of: day, now: feed.today) == "Today")

        clock = start.addingTimeInterval(10)
        feed.catchUp()
        #expect(ActivityPresentation.dayTitle(of: day, now: feed.today) == "Yesterday")
        log.record(line: "Connecting to b:1", at: clock)
        feed.catchUp()
        #expect(feed.rows.map(\.id) == [1])
        #expect(feed.waitingCount == 1)
        feed.showNewest()
        #expect(ActivityPresentation.days(of: feed.rows).map { ActivityPresentation.dayTitle(of: $0.day, now: feed.today) } == ["Today", "Yesterday"])
    }

    @Test("A new matching error is announced once, not when it is shown, hidden by a filter or old")
    func announcements() {
        let log = log(2)
        log.record(line: "ERROR old", at: Self.now)
        let feed = feed(log)
        var announced: [UInt64] = []
        feed.announce = { announced += $0.map(\.id) }
        #expect(announced.isEmpty)

        let error = ActivityEvent(id: 0, date: Self.now, category: .errors, severity: .error, summary: "Broken", line: "Broken")
        log.insert(contentsOf: [error])
        feed.catchUp()
        feed.catchUp()
        feed.showNewest()
        #expect(announced == [log.latestID])

        log.filter.category = .paths
        feed.filterChanged()
        log.insert(contentsOf: [error])
        feed.catchUp()
        #expect(announced.count == 1)

        // While the screen is covered nothing is announced, and not afterwards either.
        log.filter.reset()
        feed.filterChanged()
        feed.announce = nil
        log.insert(contentsOf: [error])
        feed.open(log) { log.context(contacts: nil) }
        feed.announce = { announced += $0.map(\.id) }
        feed.catchUp()
        #expect(announced.count == 1)
    }

    @Test("Names in the rows stay as shown until the newest events are shown")
    func names() throws {
        let maya = try #require(Data(hex: Self.maya))
        let log = log(0)
        log.record(line: "PATH to \(Self.maya) through hub, 1 hops", at: Self.now)
        var name: String?
        let feed = ActivityLogFeed(interval: .zero, now: { Self.now })
        feed.open(log) { ActivityContext(isSaved: { _ in false }, peerName: { _ in name }) }
        #expect(feed.names.isEmpty)
        name = "Maya Chen"
        log.record(line: "PATH to \(Self.maya) through hub, 1 hops", at: Self.now)
        feed.catchUp()
        #expect(feed.names.isEmpty)
        feed.showNewest()
        #expect(feed.names == [maya: "Maya Chen"])
        name = "Maya"
        feed.contactsChanged()
        #expect(feed.names == [maya: "Maya"])
        #expect(feed.rows.count == 2)
    }

    @Test("A burst of events redraws no row and updates the count at most once an interval")
    func burst() async {
        let log = log(400)
        let feed = feed(log, interval: .milliseconds(200))
        var redraws = 0
        withObservationTracking {
            _ = (feed.rows, feed.hasEarlier, feed.isLogEmpty, feed.names, feed.today)
        } onChange: {
            MainActor.assumeIsolated { redraws += 1 }
        }
        var counts: [Int] = []
        let start = ContinuousClock.now
        for index in 0..<100 {
            log.record(line: "Connecting to new\(index):1", at: Self.now)
            try? await Task.sleep(for: .milliseconds(5))
            if feed.waitingCount != counts.last ?? 0 {
                counts.append(feed.waitingCount)
            }
        }
        let elapsed = ContinuousClock.now - start
        await wait { feed.waitingCount == 100 }
        #expect(feed.waitingCount == 100)
        #expect(redraws == 0)
        #expect(Double(counts.count) <= elapsed / .milliseconds(200) + 1)
    }
}
