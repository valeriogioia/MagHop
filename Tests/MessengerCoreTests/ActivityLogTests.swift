// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import RNSKit
import Testing

/// Builders for activity log tests.
private enum ActivityFixture {
    /// The time the tests run at.
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// Maya's full address.
    static let maya = "ed07a51f6e5f4513ac92c9442d908122"
    /// Alice's full address.
    static let alice = "a1c3e5f7091b2d3f41536577899bbdcf"
    /// The relay's full address.
    static let relay = "4b1f86e45311bf903f7557a8c220d4e2"

    /// An event built from an engine line, `secondsAgo` before `now`.
    static func event(_ id: UInt64, _ line: String, secondsAgo: TimeInterval = 0) -> ActivityEvent {
        let classification = ActivityClassifier.classify(line)!
        return ActivityEvent(
            id: id,
            date: now.addingTimeInterval(-secondsAgo),
            category: classification.category,
            severity: classification.severity,
            summary: classification.summary,
            line: line,
            serverID: classification.serverID,
            server: classification.server,
            destination: classification.destination,
            relay: classification.relay,
            messageID: classification.messageID,
            sensitive: classification.sensitive,
            hint: classification.hint,
            count: classification.count
        )
    }

    /// A UTC+01:00 zone without daylight-saving time.
    static let zone = TimeZone(secondsFromGMT: 3600)!

    /// The export environment of the tests.
    static let environment = ActivityExportEnvironment(appVersion: "1.0", build: "42", system: "iOS 27.2", timeZone: zone)
}

@Suite("Activity classifier")
struct ActivityClassifierTests {
    @Test("Engine lines map to categories, severities, summaries and full addresses")
    func prefixes() throws {
        let relay = try #require(Data(hex: ActivityFixture.relay))
        let maya = try #require(Data(hex: ActivityFixture.maya))

        let connecting = try #require(ActivityClassifier.classify("Connecting to hub.example:4242"))
        #expect(connecting.category == .connection)
        #expect(connecting.severity == .info)
        #expect(connecting.server == "hub.example:4242")

        let path = try #require(ActivityClassifier.classify("PATH to \(ActivityFixture.maya) through hub, 2 hops"))
        #expect(path.category == .paths)
        #expect(path.destination == maya)
        #expect(path.summary == "Path to {peer} found")

        let unreachable = try #require(ActivityClassifier.classify("INBOX \(ActivityFixture.relay) unreachable: link timed out"))
        #expect(unreachable.category == .inbox)
        #expect(unreachable.severity == .warning)
        #expect(unreachable.relay == relay)
        #expect(unreachable.summary == "Relay {relay} timed out")

        let failed = try #require(ActivityClassifier.classify("INBOX failed: no propagation node answered; next check at 09:48:00.000"))
        #expect(failed.severity == .error)
        #expect(failed.hint == .noRelayAnswered)
        #expect(failed.retryClock == "09:48:00.000")

        // The lookup of a chosen relay never heard, its end without an answer, and a contact address.
        let looking = try #require(ActivityClassifier.classify(
            "INBOX chosen relay \(ActivityFixture.relay) not heard yet; looking for it until 14:59:00.000 (asked by the user)"
        ))
        #expect(looking.summary == "Chosen relay {relay} not heard yet")
        #expect(looking.relay == relay)
        let unanswered = try #require(ActivityClassifier.classify(
            "INBOX chosen relay \(ActivityFixture.relay) didn't answer: no path within 60 s"
        ))
        #expect(unanswered.summary == "Chosen relay {relay} didn't answer")
        #expect(unanswered.severity == .warning)
        #expect(unanswered.relay == relay)
        let contact = try #require(ActivityClassifier.classify(
            "RELAY chosen \(ActivityFixture.relay) announces a contact address (lxmf.delivery), not a relay"
        ))
        #expect(contact.summary == "Chosen relay {relay} is a contact address")
        #expect(contact.relay == relay)

        let short = try #require(ActivityClassifier.classify("SHORT SESSION 3 on hub.example (1.2 s)"))
        #expect(short.summary == "Server closed 3 connections quickly")
        #expect(short.hint == .retriesPaused)
        #expect(short.count == 3)
        #expect(short.server == "hub.example")

        let id = UUID()
        let paused = try #require(ActivityClassifier.classify("Not connecting to \(id.uuidString) until 09:49:00.000: Paused"))
        #expect(paused.serverID == id)
        #expect(paused.retryClock == "09:49:00.000")

        let tunnel = try #require(ActivityClassifier.classify("TUNNEL SYNTHESIS <  server rnsd 1.0, transport on, announce cost 0.00"))
        #expect(tunnel.category == .connection)
        #expect(tunnel.summary == "Transport enabled on {server}")

        let link = try #require(ActivityClassifier.classify("LINK \(ActivityFixture.relay) to \(ActivityFixture.maya) closed: timed out"))
        #expect(link.category == .links)
        #expect(link.severity == .warning)
        #expect(link.destination == maya)

        #expect(ActivityClassifier.classify("BACKGROUND app moved to the background")?.category == .background)
        #expect(ActivityClassifier.classify("DUPLICATE data packet for \(ActivityFixture.maya) dropped") == nil)
    }

    @Test("Message lines keep the message id, never the text, and mark names and hashes")
    func messagesAndSensitiveValues() throws {
        let id = UUID()
        let queued = try #require(ActivityClassifier.classify("MESSAGE \(id.uuidString) queued for \(ActivityFixture.maya) (24 B)"))
        #expect(queued.messageID == id)
        #expect(queued.destination == Data(hex: ActivityFixture.maya))
        #expect(queued.category == .messages)

        let failed = try #require(ActivityClassifier.classify("MESSAGE \(id.uuidString) failed: no path"))
        #expect(failed.severity == .error)
        #expect(failed.messageID == id)

        let announce = try #require(ActivityClassifier.classify("ANNOUNCE <  name=\"Maya Chen\"  dest=\(ActivityFixture.maya)  hops=1"))
        #expect(announce.sensitive.contains(ActivitySensitiveValue(kind: .contactName, value: "Maya Chen")))
        #expect(announce.sensitive.contains(ActivitySensitiveValue(kind: .address, value: ActivityFixture.maya)))

        let relay = try #require(ActivityClassifier.classify("ANNOUNCE <  propagation node \"North Ridge\"  dest=\(ActivityFixture.relay)"))
        #expect(relay.relay == Data(hex: ActivityFixture.relay))
        #expect(relay.sensitive.contains(ActivitySensitiveValue(kind: .relayName, value: "North Ridge")))
    }

    @Test("Delivery receipt lines are messages events with the peer")
    func receipts() throws {
        let maya = try #require(Data(hex: ActivityFixture.maya))
        let received = try #require(ActivityClassifier.classify(
            "RECEIPT <  propagated from \(ActivityFixture.maya) for \(String(repeating: "ab", count: 32))"
        ))
        #expect(received.category == .messages)
        #expect(received.summary == "Delivery receipt received from {peer}")
        #expect(received.destination == maya)
        let rejected = try #require(ActivityClassifier.classify(
            "RECEIPT <  direct from \(ActivityFixture.maya), hash \(String(repeating: "cd", count: 32)): signature invalid; ignored"
        ))
        #expect(rejected.severity == .warning)
        #expect(rejected.summary == "Delivery receipt from {peer} rejected")
        let id = UUID()
        let sending = try #require(ActivityClassifier.classify(
            "RECEIPT \(id) queued for \(ActivityFixture.maya): 2 message(s), until 2026-12-14T12:00:00Z"
        ))
        #expect(sending.summary == "Sending a delivery receipt to {peer}")
        #expect(sending.destination == maya)
        #expect(sending.messageID == id)
        let sent = try #require(ActivityClassifier.classify(
            "RECEIPT >  \(id) transmission 1 to \(ActivityFixture.maya), 180 B, HEADER_1, fresh route, message ab, packet cd"
        ))
        #expect(sent.category == .messages)
        #expect(sent.summary == "Delivery receipt sent to {peer}")
        #expect(sent.destination == maya)
        #expect(sent.messageID == id)
        let viaLink = try #require(ActivityClassifier.classify("RECEIPT >  \(id) over link \(String(repeating: "ef", count: 16)) as a packet, 180 B"))
        #expect(viaLink.summary == "Delivery receipt sent to {peer}")
        let waiting = try #require(ActivityClassifier.classify("RECEIPT >  \(id) not written (closed); waiting for the connection"))
        #expect(waiting.severity == .warning)
        // An ordinary message keeps its own summary.
        let message = try #require(ActivityClassifier.classify(
            "MESSAGE >  \(UUID()) transmission 1 to \(ActivityFixture.maya), 180 B, HEADER_1, fresh route, message ab, packet cd"
        ))
        #expect(message.summary == "Message sent to {peer}")
        let setting = try #require(ActivityClassifier.classify("RECEIPTS new messages do not accept delivery receipts"))
        #expect(setting.summary == "New messages don’t request delivery receipts")
    }

    @Test("A recorded clock time becomes the next such time, also past midnight")
    func retryDates() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = ActivityFixture.zone
        let evening = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 23, minute: 58)))
        let next = try #require(ActivityClassifier.retryDate(clock: "00:05:00.000", after: evening, calendar: calendar))
        #expect(next.timeIntervalSince(evening) == 7 * 60)
        let same = try #require(ActivityClassifier.retryDate(clock: "23:59:30", after: evening, calendar: calendar))
        #expect(same.timeIntervalSince(evening) == 90)
        #expect(ActivityClassifier.retryDate(clock: "99:00", after: evening, calendar: calendar) == nil)
    }
}

@MainActor
@Suite("Activity log")
struct ActivityLogTests {
    @Test("Retention keeps the newest events within the age limit, oldest removed first")
    func retention() {
        let rule = ActivityRetention(maximumCount: 3, maximumAge: 3600)
        let events = (1...5).map { ActivityFixture.event(UInt64($0), "Connecting to a:1", secondsAgo: Double(6 - $0) * 600) }
        #expect(rule.apply(to: events, now: ActivityFixture.now).map(\.id) == [3, 4, 5])
        let old = [ActivityFixture.event(1, "Stopped", secondsAgo: 7200)] + events.suffix(2)
        #expect(rule.apply(to: old, now: ActivityFixture.now).map(\.id) == [4, 5])
        #expect(ActivityRetention.standard.maximumCount == 5000)
        #expect(ActivityRetention.standard.maximumAge == 7 * 24 * 3600)
    }

    @Test("The log persists, applies retention at load and when recording, and is excluded from backup")
    func persistence() throws {
        let directory = try TemporaryDirectory()
        let url = ActivityLogFile.url(in: directory.url)
        var clock = ActivityFixture.now
        let rule = ActivityRetention(maximumCount: 3, maximumAge: 3600)
        let log = ActivityLog(file: ActivityLogFile(url: url), retention: rule, now: { clock })
        for index in 0..<5 {
            log.record(line: "Connecting to host\(index):4242", at: clock.addingTimeInterval(Double(index)))
        }
        #expect(log.events.map(\.line) == ["Connecting to host2:4242", "Connecting to host3:4242", "Connecting to host4:4242"])
        log.waitForWrites()
        let values = try url.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)

        clock = clock.addingTimeInterval(3601 + 2)
        let reloaded = ActivityLog(file: ActivityLogFile(url: url), retention: rule, now: { clock })
        #expect(reloaded.events.map(\.line) == ["Connecting to host3:4242", "Connecting to host4:4242"])
        reloaded.record(line: "Stopped", at: clock)
        #expect(reloaded.events.last?.id == 6)
        reloaded.clear()
        reloaded.waitForWrites()
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(ActivityLog(file: ActivityLogFile(url: url), retention: rule, now: { clock }).events.isEmpty)
    }

    @Test("Engine captures arrive through the handler in order")
    func handlerOrder() async throws {
        let log = ActivityLog(file: nil, now: { ActivityFixture.now })
        let handler = log.handler
        for index in 0..<20 {
            handler(ActivityCapture(date: ActivityFixture.now, line: "Connecting to host\(index):1"))
        }
        for _ in 0..<200 where log.events.count < 20 {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        #expect(log.events.map(\.line) == (0..<20).map { "Connecting to host\($0):1" })
        #expect(log.events.map(\.id) == Array(1...20))
    }

    @Test("A delivery is attributed to the conversation of its queued message")
    func messageAttribution() throws {
        let log = ActivityLog(file: nil, now: { ActivityFixture.now })
        let id = UUID()
        log.record(line: "MESSAGE \(id.uuidString) queued for \(ActivityFixture.maya) (24 B)", at: ActivityFixture.now)
        log.record(line: "PROOF <  message \(id.uuidString) delivered (valid)", at: ActivityFixture.now)
        #expect(log.events.last?.destination == Data(hex: ActivityFixture.maya))
        #expect(log.events.last?.summary == "Delivered to {peer}")
    }

    @Test("The warning count covers warnings of the last hour only")
    func warningCount() {
        let log = ActivityLog(file: nil, now: { ActivityFixture.now })
        log.record(line: "INBOX \(ActivityFixture.relay) unreachable: link timed out", at: ActivityFixture.now.addingTimeInterval(-60))
        log.record(line: "INBOX \(ActivityFixture.relay) unreachable: link timed out", at: ActivityFixture.now.addingTimeInterval(-4000))
        log.record(line: "INBOX failed: no propagation node answered; next check at 09:48:00.000", at: ActivityFixture.now)
        #expect(log.warningCount(now: ActivityFixture.now) == 1)
        #expect(ActivityPresentation.warningSubtitle(count: 1) == "1 warning in the last hour")
        #expect(ActivityPresentation.warningSubtitle(count: 2) == "2 warnings in the last hour")
        #expect(ActivityPresentation.warningSubtitle(count: 0) == nil)
    }

    @Test("A short session finds the retry time the engine recorded right after it")
    func retryEvidence() {
        let log = ActivityLog(file: nil, now: { ActivityFixture.now })
        let id = UUID()
        log.record(line: "SHORT SESSION 3 on hub.example (1.2 s)", at: ActivityFixture.now)
        let short = log.events[0]
        #expect(log.retryEvidence(for: short) == nil)
        log.record(line: "Not connecting to \(id.uuidString) until 23:59:59.000: Paused", at: ActivityFixture.now.addingTimeInterval(1))
        #expect(log.retryEvidence(for: short) != nil)
    }
}

@MainActor
@Suite("Activity log filters")
struct ActivityLogFilterTests {
    /// Maya is saved; Alice is only a discovered peer.
    private let context = ActivityContext(
        isSaved: { $0 == Data(hex: ActivityFixture.maya) },
        peerName: { $0 == Data(hex: ActivityFixture.maya) ? "Maya Chen" : $0 == Data(hex: ActivityFixture.alice) ? "Alice" : nil },
        relayName: { $0 == Data(hex: ActivityFixture.relay) ? "North Ridge" : nil }
    )

    /// A mixed sample log.
    private let events: [ActivityEvent] = [
        ActivityFixture.event(1, "PATH to \(ActivityFixture.maya) through hub, 1 hops"),
        ActivityFixture.event(2, "LINK \(ActivityFixture.relay) to \(ActivityFixture.maya) closed: timed out"),
        ActivityFixture.event(3, "PATH to \(ActivityFixture.alice) through hub, 1 hops"),
        ActivityFixture.event(4, "INBOX \(ActivityFixture.relay) unreachable: link timed out"),
        ActivityFixture.event(5, "Connecting to hub.example:4242"),
        ActivityFixture.event(6, "INBOX failed: no propagation node answered; next check at 09:48:00.000"),
    ]

    /// The ids matching a filter.
    private func ids(_ filter: ActivityLogFilter) -> [UInt64] {
        events.filter { filter.matches($0, context: context) }.map(\.id)
    }

    @Test("Category, Problems only, Contacts only and search intersect")
    func intersection() {
        #expect(ids(ActivityLogFilter()) == [1, 2, 3, 4, 5, 6])
        #expect(ids(ActivityLogFilter(category: .paths)) == [1, 3])
        #expect(ids(ActivityLogFilter(problemsOnly: true)) == [2, 4, 6])
        #expect(ids(ActivityLogFilter(contactsOnly: true)) == [1, 2])
        #expect(ids(ActivityLogFilter(problemsOnly: true, contactsOnly: true)) == [2])
        #expect(ids(ActivityLogFilter(category: .links, problemsOnly: true, contactsOnly: true, query: "maya")) == [2])
        #expect(ids(ActivityLogFilter(category: .paths, contactsOnly: true, query: "alice")).isEmpty)
    }

    @Test("Search covers lines, hosts, contact and relay names, full and short hashes")
    func search() {
        #expect(ids(ActivityLogFilter(query: "HUB.EXAMPLE")) == [5])
        #expect(ids(ActivityLogFilter(query: "north ridge")) == [4])
        #expect(ids(ActivityLogFilter(query: "4b1f…e2")) == [2, 4])
        #expect(ids(ActivityLogFilter(query: ActivityFixture.alice)) == [3])
        #expect(ids(ActivityLogFilter(query: "Maya Chen")) == [1, 2])
        #expect(ids(ActivityLogFilter(query: "  ")) == [1, 2, 3, 4, 5, 6])
    }

    @Test("Clear filters turns all four controls off")
    func reset() {
        var filter = ActivityLogFilter(category: .links, problemsOnly: true, contactsOnly: true, query: "x")
        #expect(filter.isActive)
        filter.reset()
        #expect(filter == ActivityLogFilter())
        #expect(!filter.isActive)
    }

    @Test("Contacts only resolves the full address with the contacts model, not names")
    func contactResolution() throws {
        let harness = try ContactsModelTests.Harness()
        let maya = try #require(Data(hex: ActivityFixture.maya))
        let impostor = try #require(Data(hex: ActivityFixture.alice))
        let log = ActivityLog(file: nil, now: { ActivityFixture.now })
        log.attach(harness.messenger)
        log.record(line: "PATH to \(ActivityFixture.maya) through hub, 1 hops", at: ActivityFixture.now)
        log.record(line: "ANNOUNCE <  name=\"Maya Chen\"  dest=\(ActivityFixture.alice)  hops=1", at: ActivityFixture.now)
        log.record(line: "INBOX \(ActivityFixture.relay) unreachable: link timed out", at: ActivityFixture.now)
        let filter = ActivityLogFilter(contactsOnly: true)

        var context = log.context(contacts: harness.contacts)
        #expect(log.events.filter { filter.matches($0, context: context) }.isEmpty)

        harness.contacts.save(maya, alias: "Maya Chen")
        context = log.context(contacts: harness.contacts)
        let matching = log.events.filter { filter.matches($0, context: context) }
        #expect(matching.map(\.destination) == [maya])
        #expect(!matching.contains { $0.destination == impostor })
        #expect(ActivityPresentation.summary(of: matching[0], context: context) == "Path to Maya Chen found")
    }

    @Test("Results are newest first, equal times by capture sequence, and pages are bounded")
    func resultsAndPages() {
        let log = ActivityLog(file: nil, now: { ActivityFixture.now })
        log.insert(contentsOf: events)
        log.record(line: "Connecting to hub.example:4242", at: ActivityFixture.now)
        let results = ActivityLogResults(events: log.events, filter: ActivityLogFilter(), context: context)
        #expect(results.matching.map(\.id) == [7, 6, 5, 4, 3, 2, 1])

        let page = results.page(shownThrough: 5, limit: 3)
        #expect(page.events.map(\.id) == [5, 4, 3])
        #expect(page.pending == 2)
        #expect(page.hasEarlier)

        let all = results.page(shownThrough: log.latestID, limit: 300)
        #expect(all.events.count == 7)
        #expect(all.pending == 0)
        #expect(!all.hasEarlier)

        let problems = ActivityLogResults(events: log.events, filter: ActivityLogFilter(problemsOnly: true), context: context)
        #expect(problems.matching.map(\.id) == [6, 4, 2])
        #expect(problems.page(shownThrough: 4, limit: 300).pending == 1)
        #expect(ActivityLogResults.empty.isEmpty)
    }

    @Test("The revision and the latest id follow every change of the events")
    func revisionAndLatestID() {
        let log = ActivityLog(file: nil, retention: ActivityRetention(maximumCount: 2, maximumAge: 3600), now: { ActivityFixture.now })
        #expect(log.latestID == 0)
        let start = log.revision
        log.record(line: "Connecting to a:1", at: ActivityFixture.now.addingTimeInterval(-2))
        log.record(line: "Connecting to b:1", at: ActivityFixture.now.addingTimeInterval(-1))
        log.record(line: "Connecting to c:1", at: ActivityFixture.now)
        #expect(log.events.map(\.id) == [2, 3])
        #expect(log.latestID == 3)
        let afterRecords = log.revision
        #expect(afterRecords > start)
        log.clear()
        #expect(log.latestID == 0)
        #expect(log.revision > afterRecords)
        #expect(log.filter == ActivityLogFilter())
    }
}

@Suite("Activity log export")
struct ActivityLogExportTests {
    /// A sample with a contact, a relay, a server and repeated hashes.
    private let events: [ActivityEvent] = [
        ActivityFixture.event(3, "PROOF <  message delivered to \(ActivityFixture.maya)", secondsAgo: 10),
        ActivityFixture.event(1, "ANNOUNCE <  name=\"Maya Chen\"  dest=\(ActivityFixture.maya)  hops=1", secondsAgo: 30),
        ActivityFixture.event(2, "ANNOUNCE <  propagation node \"North Ridge\"  dest=\(ActivityFixture.relay)", secondsAgo: 20),
        ActivityFixture.event(4, "INBOX \(ActivityFixture.relay) unreachable: link timed out", secondsAgo: 5),
        ActivityFixture.event(5, "Connecting to hub.example:4242", secondsAgo: 1),
    ]

    @Test("Anonymize gives each name and hash one alias for the whole file and keeps servers")
    func aliases() {
        let lines = ActivityLogExport.eventLines(of: events, anonymize: true, timeZone: ActivityFixture.zone)
        #expect(lines.count == 5)
        #expect(lines[0].hasSuffix("ANNOUNCE <  name=\"[Contact 1]\"  dest=[Address 1]  hops=1"))
        #expect(lines[1].hasSuffix("ANNOUNCE <  propagation node \"[Relay 1]\"  dest=[Address 2]"))
        #expect(lines[2].hasSuffix("PROOF <  message delivered to [Address 1]"))
        #expect(lines[3].hasSuffix("INBOX [Address 2] unreachable: link timed out"))
        #expect(lines[4].hasSuffix("Connecting to hub.example:4242"))
        let text = lines.joined(separator: "\n")
        #expect(!text.contains("Maya"))
        #expect(!text.contains("North Ridge"))
        #expect(!text.contains(ActivityFixture.maya))
        #expect(!text.contains(ActivityFixture.relay))
    }

    @Test("Short hashes, unmarked names and legacy lines are redacted")
    func redaction() {
        var anonymizer = ActivityAnonymizer()
        _ = anonymizer.anonymize(ActivityFixture.event(1, "PATH to \(ActivityFixture.maya) through hub, 1 hops"))
        var short = ActivityFixture.event(2, "Stopped")
        short.line = "Relay \(ActivityFixture.maya.prefix(4))…\(ActivityFixture.maya.suffix(2)) said \"Bob\""
        #expect(anonymizer.anonymize(short) == "Relay [Address 1] said \"[Name]\"")
        var legacy = ActivityFixture.event(3, "Stopped")
        legacy.line = "ANNOUNCE <  name=Maya dest=x"
        legacy.sensitive = nil
        #expect(anonymizer.anonymize(legacy) == "ANNOUNCE [details omitted]")
    }

    @Test("The export has the header, the range with its UTC offset, and chronological lines")
    func format() throws {
        let text = ActivityLogExport.text(of: events, anonymize: false, environment: ActivityFixture.environment)
        let lines = text.components(separatedBy: "\n")
        #expect(lines[0] == "MagHop 1.0 (42) · iOS 27.2")
        #expect(lines[1] == "\(ActivityPresentation.stamp(ActivityFixture.now.addingTimeInterval(-30), timeZone: ActivityFixture.zone)) – \(ActivityPresentation.stamp(ActivityFixture.now.addingTimeInterval(-1), timeZone: ActivityFixture.zone)) (UTC+01:00)")
        #expect(lines[2] == "Original names and hashes")
        #expect(lines[3] == "5 events")
        #expect(lines[4].isEmpty)
        #expect(lines[5].hasSuffix("  ANNOUNCE <  name=\"Maya Chen\"  dest=\(ActivityFixture.maya)  hops=1"))
        #expect(lines[9].hasSuffix("  Connecting to hub.example:4242"))
        #expect(text.hasSuffix("\n"))
        #expect(ActivityPresentation.stamp(Date(timeIntervalSince1970: 0), timeZone: ActivityFixture.zone) == "1970-01-01 01:00:00")

        let anonymized = ActivityLogExport.text(of: events, anonymize: true, environment: ActivityFixture.environment)
        #expect(anonymized.contains("Names and hashes replaced"))
        #expect(ActivityLogExport.preview(of: events, anonymize: true, timeZone: ActivityFixture.zone)?.hasSuffix("PROOF <  message delivered to [Address 1]") == true)
    }

    @Test("The share file is UTF-8 MagHop-activity.txt and is removed with its folder")
    func temporaryFile() throws {
        let text = "MagHop 1.0 (42) · iOS 27.2\nZoë\n"
        let file = try ActivityLogExport.writeTemporaryFile(text)
        #expect(file.lastPathComponent == "MagHop-activity.txt")
        #expect(try String(contentsOf: file, encoding: .utf8) == text)
        ActivityLogExport.removeTemporaryFile(file)
        #expect(!FileManager.default.fileExists(atPath: file.deletingLastPathComponent().path))
    }

    @Test("Times, offsets and day headings")
    func presentation() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = ActivityFixture.zone
        let locale = Locale(identifier: "en_GB")
        let date = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 9, minute: 40, second: 33)))
        #expect(ActivityPresentation.time(of: date, calendar: calendar, locale: locale) == "09:40:33")
        #expect(ActivityPresentation.exactTime(of: date, calendar: calendar, locale: locale) == "14 Dec 2026 at 09:40:33 · UTC+01:00")
        #expect(ActivityPresentation.dayTitle(of: date, now: date, calendar: calendar, locale: locale) == "Today")
        #expect(ActivityPresentation.dayTitle(of: date.addingTimeInterval(-86400), now: date, calendar: calendar, locale: locale) == "Yesterday")
        #expect(ActivityPresentation.shortHash(ActivityFixture.relay) == "4b1f…e2")
        #expect(ActivityPresentation.segments(of: "Relay 4b1f…e2 timed out").map(\.isCode) == [false, true, false])
        #expect(ActivityPresentation.stampedLine("Stopped", at: date, timeZone: ActivityFixture.zone) == "2026-12-14 09:40:33  Stopped")
    }

    @Test("Relay selection and the checks it stops are plain events, not warnings")
    func relaySelectionLines() throws {
        for (line, title) in [
            ("RELAY choice: off", "Relay selection set to Off"),
            ("RELAY choice: automatic, MagHop inboxes first", "Relay selection set to Automatic, MagHop inboxes first"),
            ("RELAY choice: automatic, any relay", "Relay selection set to Automatic"),
            ("INBOX check of \(ActivityFixture.relay) stopped: relay selection is Off", "Checks for messages stopped"),
        ] {
            let event = try #require(ActivityClassifier.classify(line))
            #expect(event.summary == title)
            #expect(event.severity == .info)
        }
    }
}
