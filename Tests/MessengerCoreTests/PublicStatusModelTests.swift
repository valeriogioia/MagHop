// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

/// The audience Everyone: what our announces say, and which text of a person counts.
@MainActor
@Suite("Public status in the app model")
struct PublicStatusModelTests {
    private typealias Harness = PersonalStatusModelTests.Harness
    private static let contact = PersonalStatusModelTests.contact
    private static let stranger = PersonalStatusModelTests.stranger
    private static let day: TimeInterval = 24 * 3600

    /// What the engine was told that our announces say, in order.
    private func announced(_ harness: Harness) async -> [AnnouncedStatus] {
        await harness.model.statusWork.announcedTask?.value
        return harness.engine.calls.compactMap { if case .announced(let status) = $0 { status } else { nil } }
    }

    /// The revision of a message made now by the test's clock.
    private func revision(_ harness: Harness, _ offset: TimeInterval = 0) -> UInt64 {
        UInt64((harness.clock.now.timeIntervalSince1970 + offset) * 1000)
    }

    // MARK: - Our status

    @Test("Everyone comes first, and only a new identity starts with it")
    func offered() {
        #expect(StatusAudience.offersEveryone)
        #expect(StatusAudience.choices == [.everyone, .contacts, .chats, .nobody])
        #expect(StartingStatus.audience == .everyone)
        #expect(OwnPersonalStatus().audience == .contacts, "for everybody else")
    }

    @Test("A choice in the editor shares nothing before Save, which commits both together")
    func choiceWaitsForSave() async throws {
        let harness = try await Harness()
        harness.model.saveOwnStatus(text: "At home", audience: .nobody)
        var draft = harness.model.makeStatusDraft()
        draft.audience = .everyone
        #expect(await announced(harness).isEmpty && harness.model.ownStatus.audience == .nobody)
        draft.text = "Away"
        #expect(harness.model.saveStatusDraft(draft))
        #expect(await announced(harness) == [.text("Away")])
        #expect(harness.model.ownStatus.text == "Away" && harness.model.ownStatus.audience == .everyone)
    }

    @Test("Only Everyone with a text is announced")
    func announcesOnlyForEveryone() async throws {
        let harness = try await Harness()
        for audience in [StatusAudience.contacts, .chats, .nobody] {
            harness.model.saveOwnStatus(text: "Busy", audience: audience)
        }
        harness.model.saveOwnStatus(text: "", audience: .everyone)
        #expect(await announced(harness).isEmpty)
        harness.model.saveOwnStatus(text: "Busy", audience: .everyone)
        harness.model.saveOwnStatus(text: "Away", audience: .everyone)
        #expect(await announced(harness) == [.text("Busy"), .text("Away")])
        // Before the engine starts after a relaunch.
        let relaunched = try await Harness(directory: harness.directory)
        #expect(await announced(relaunched) == [.text("Away")])
        let calls = relaunched.engine.calls
        let told = try #require(calls.firstIndex(of: .announced(.text("Away"))))
        #expect(told < (try #require(calls.firstIndex(of: .start))))
    }

    @Test("The clear stays for a day from the first announce with it, also across relaunches", arguments: [StatusAudience.everyone, .contacts, .chats, .nobody])
    func clears(audience: StatusAudience) async throws {
        let clock = StatusClock(PersonalStatusModelTests.start)
        var harness = try await Harness(clock: clock)
        harness.model.saveOwnStatus(text: "Busy", audience: .everyone)
        harness.model.saveOwnStatus(text: audience == .everyone ? "" : "Busy", audience: audience)
        #expect(await announced(harness) == [.text("Busy"), .cleared(until: nil)])
        // Closed for two days before any announce: the clear still waits.
        clock.advance(2 * Self.day)
        harness = try await Harness(directory: harness.directory, clock: clock)
        #expect(await announced(harness) == [.cleared(until: nil)])
        let first = clock.now
        harness.model.handle(.statusClearAnnounced(at: first))
        let until = first.addingTimeInterval(Self.day)
        #expect(await announced(harness).last == .cleared(until: until))
        // The later announces do not make it longer.
        clock.advance(Self.day - 60)
        harness.model.handle(.statusClearAnnounced(at: clock.now))
        harness = try await Harness(directory: harness.directory, clock: clock)
        #expect(await announced(harness) == [.cleared(until: until)])
        clock.advance(60)
        harness = try await Harness(directory: harness.directory, clock: clock)
        #expect(await announced(harness).isEmpty)
        #expect(harness.store.statusLedger.publicShare == nil)
        // The clear that the engine still holds ends by itself.
        #expect(AnnouncedStatus.cleared(until: until).element(at: until.addingTimeInterval(-1)) == .cleared)
        #expect(AnnouncedStatus.cleared(until: until).element(at: until) == .absent)
    }

    @Test("A clock set back starts the clear again, and a new public text ends it")
    func clearStartsAgain() async throws {
        let harness = try await Harness()
        harness.model.saveOwnStatus(text: "Busy", audience: .everyone)
        harness.model.clearOwnStatus()
        harness.model.handle(.statusClearAnnounced(at: harness.clock.now))
        harness.clock.advance(-7200)
        #expect(harness.store.statusLedger.announcedStatus(at: harness.clock.now) == .cleared(until: nil))
        harness.model.handle(.statusClearAnnounced(at: harness.clock.now))
        #expect(harness.store.statusLedger.publicShare?.clearedAt == harness.clock.now)
        harness.model.saveOwnStatus(text: "Back", audience: .everyone)
        #expect(await announced(harness).last == .text("Back"))
        // A late report of the clear that was on its way changes nothing.
        harness.model.handle(.statusClearAnnounced(at: harness.clock.now))
        #expect(harness.store.statusLedger.publicShare?.clearedAt == nil)
        harness.model.clearOwnStatus()
        #expect(await announced(harness).last == .cleared(until: nil))
    }

    @Test("Contacts and people one messaged get a copy that says it is public, others none")
    func copies() async throws {
        let harness = try await Harness()
        let chatted = Data(repeating: 0x33, count: 16)
        for peer in [Self.contact, chatted, Self.stranger] { harness.receiveMessage(from: peer, marker: true) }
        await harness.model.flushStatuses()
        _ = await harness.model.send("Hi", to: chatted)
        harness.model.saveOwnStatus(text: "Busy", audience: .everyone)
        await harness.model.flushStatuses()
        for peer in [Self.contact, chatted] {
            guard case .status(_, "Busy", true)? = harness.engine.payloads(to: peer).last else {
                Issue.record("no public copy")
                continue
            }
        }
        #expect(harness.engine.texts(to: Self.stranger).isEmpty)
        // Someone messaged later gets it then.
        _ = await harness.model.send("Hello", to: Self.stranger)
        await harness.model.flushStatuses()
        #expect(harness.engine.texts(to: Self.stranger) == ["Busy"])
    }

    @Test("A narrower audience withdraws the text from some and gives the others a private copy")
    func narrows() async throws {
        let harness = try await Harness()
        for peer in [Self.contact, Self.stranger] { harness.receiveMessage(from: peer, marker: true) }
        _ = await harness.model.send("Hi", to: Self.stranger)
        harness.model.saveOwnStatus(text: "Busy", audience: .contacts)
        await harness.model.flushStatuses()
        #expect(harness.engine.texts(to: Self.contact) == ["Busy"] && harness.engine.texts(to: Self.stranger).isEmpty)
        harness.model.saveOwnStatus(text: "Busy", audience: .everyone)
        await harness.model.flushStatuses()
        harness.model.saveOwnStatus(text: "Busy", audience: .contacts)
        await harness.model.flushStatuses()
        let flags = harness.engine.payloads(to: Self.contact).compactMap { if case .status(_, _, let isPublic) = $0 { isPublic } else { nil } }
        #expect(flags == [false, true, false])
        #expect(harness.engine.texts(to: Self.stranger) == ["Busy"] && harness.engine.removals(to: Self.stranger).count == 1)
        // Between two private audiences nobody gets the same text again.
        let count = harness.engine.payloads(to: Self.contact).count
        harness.contacts.save(Self.stranger)
        harness.model.saveOwnStatus(text: "Busy", audience: .chats)
        await harness.model.flushStatuses()
        #expect(harness.engine.payloads(to: Self.contact).count <= count + 1)
        #expect(harness.engine.texts(to: Self.contact).count == 3)
    }

    @Test("A pending public copy goes back identical after a relaunch")
    func resumesCopies() async throws {
        let harness = try await Harness()
        harness.receiveMessage(from: Self.contact, marker: true)
        harness.model.saveOwnStatus(text: "Busy", audience: .everyone)
        await harness.model.flushStatuses()
        let sent = try #require(harness.engine.statuses.first { if case .status = $0.payload { true } else { false } })
        let relaunched = try await Harness(directory: harness.directory)
        #expect(relaunched.engine.statuses.first { $0.id == sent.id }?.payload == sent.payload)
        #expect(sent.payload.fields?.last?.value.binaryValue?.last == 0x01)
    }

    // MARK: - Saved data

    @Test("A version without Everyone reads the file as My Contacts")
    func olderVersion() throws {
        /// The status as version 1.1.0 reads it.
        struct Earlier: Decodable {
            enum Audience: String, Decodable { case contacts, chats, nobody }
            let text: String
            let audience: Audience
        }
        let own = OwnPersonalStatus(text: "Busy", audience: .everyone, updatedAt: PersonalStatusModelTests.start)
        let data = try JSONEncoder().encode(own)
        let read = try JSONDecoder().decode(Earlier.self, from: data)
        #expect(read.text == "Busy" && read.audience == .contacts)
        #expect(try JSONDecoder().decode(OwnPersonalStatus.self, from: data) == own)
        // What that version saves is no longer public.
        let saved = Data(#"{"text":"Busy","audience":"contacts"}"#.utf8)
        #expect(try JSONDecoder().decode(OwnPersonalStatus.self, from: saved) == OwnPersonalStatus(text: "Busy", audience: .contacts))
    }

    @Test("An unknown audience keeps the file readable and shares with nobody")
    func unknownAudience() async throws {
        let harness = try await Harness()
        harness.receiveMessage(from: Self.contact, marker: true)
        harness.model.saveOwnStatus(text: "Busy", audience: .chats)
        harness.model.saveNow()
        let file = harness.directory.url.appendingPathComponent("statuses.json")
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(text.contains(#""audience":"chats""#) || text.contains(#""audience" : "chats""#))
        try text.replacingOccurrences(of: #""chats""#, with: #""neighbours""#).write(to: file, atomically: true, encoding: .utf8)
        let ledger = try MessengerStore(directory: harness.directory.url).statusLedger
        #expect(ledger.own.text == "Busy" && ledger.own.audience == .nobody && ledger.support.count == 1)
        #expect(ledger.announcedStatus(at: harness.clock.now) == .none)
    }

    @Test("A new identity that starts public is announced with its first announce")
    func startsPublic() async throws {
        let harness = try await Harness(launch: false)
        #expect(harness.store.setStartingStatus(at: harness.clock.now, audience: .everyone))
        try harness.store.flush()
        let launched = try await Harness(directory: harness.directory)
        #expect(await announced(launched) == [.text(StartingStatus.text)])
        launched.model.clearOwnStatus()
        #expect(await announced(launched).last == .cleared(until: nil))
    }

    // MARK: - The statuses of others

    @Test("The same text in both shows as public, also when the announces are missed")
    func sameText() async throws {
        let harness = try await Harness()
        harness.receiveStatus(.status(revision: revision(harness), text: "Busy"))
        #expect(harness.model.personalStatus(for: Self.contact)?.provenance == .privateContact)
        harness.clock.advance(60)
        harness.announce(Self.contact, status: .text("Busy"))
        #expect(harness.model.personalStatus(for: Self.contact)?.provenance == .publicAnnounce)
        // An announce made before the message has the same text: nothing to decide.
        let other = Self.stranger
        harness.receiveStatus(.status(revision: revision(harness), text: "Away", isPublic: true), from: other)
        #expect(harness.model.personalStatus(for: other)?.provenance == .publicAnnounce, "the copy says so itself")
        harness.announce(other, status: .text("Away"), ago: 600)
        #expect(harness.model.personalStatus(for: other)?.provenance == .publicAnnounce)
        // After a day without announces the copy stays, and the private one is private again.
        harness.clock.advance(Self.day)
        #expect(harness.model.personalStatus(for: other)?.text == "Away" && harness.model.personalStatus(for: other)?.isPublic == true)
        #expect(harness.model.personalStatus(for: Self.contact)?.isPublic == false)
        harness.model.saveNow()
        let relaunched = try await Harness(directory: harness.directory, clock: harness.clock)
        #expect(relaunched.model.personalStatus(for: other)?.isPublic == true)
    }

    /// One step of a person who changes the status: what arrives, and how many seconds before now it was made.
    enum Step: Sendable {
        case message(String, age: TimeInterval, isPublic: Bool = true)
        case removal(age: TimeInterval)
        case announce(PublicStatusExtension, age: TimeInterval)
    }

    @Test("The newer of a message and an announce counts, in any order of arrival", arguments: [
        ([Step.message("Old", age: 900), .announce(.text("Old"), age: 800), .announce(.text("New"), age: 60)], "New"),
        ([.announce(.text("Old"), age: 800), .message("New", age: 60)], "New"),
        ([.announce(.text("New"), age: 60), .message("Old", age: 900)], "New"),
        ([.message("New", age: 60), .announce(.text("Old"), age: 800)], "New"),
        // Only one of the clear and the removal arrives.
        ([.message("Old", age: 900), .announce(.text("Old"), age: 800), .announce(.cleared, age: 60)], nil),
        ([.message("Old", age: 900), .announce(.cleared, age: 60)], nil),
        ([.message("Old", age: 900), .announce(.text("Old"), age: 800), .removal(age: 60)], nil),
        ([.message("Old", age: 900), .removal(age: 60), .announce(.text("Old"), age: 800)], nil),
        // The old text arrives after them.
        ([.announce(.cleared, age: 60), .message("Old", age: 900)], nil),
        ([.announce(.cleared, age: 60), .announce(.text("Old"), age: 800)], nil),
        ([.announce(.text("Old"), age: 800), .announce(.cleared, age: 60), .announce(.text("Old"), age: 700)], nil),
        // A narrower audience: the private copy stays, whatever comes first.
        ([.message("Old", age: 900), .message("Old", age: 60, isPublic: false), .announce(.cleared, age: 10)], "Old"),
        ([.message("Old", age: 900), .announce(.cleared, age: 10), .message("Old", age: 60, isPublic: false)], "Old"),
        // The contact was removed while the text stays public.
        ([.message("Old", age: 900), .announce(.text("Old"), age: 30), .removal(age: 60)], "Old"),
        // Public again after a clear; an announce by radio says nothing.
        ([.announce(.text("Old"), age: 800), .announce(.cleared, age: 700), .announce(.text("New"), age: 60)], "New"),
        ([.announce(.text("Old"), age: 800), .announce(.absent, age: 60), .announce(.text("Old"), age: 800)], "Old"),
        ([.announce(.absent, age: 60), .announce(.text("Old"), age: 800)], "Old"),
    ] as [([Step], String?)])
    func newerCounts(steps: [Step], expected: String?) async throws {
        let harness = try await Harness()
        for step in steps {
            switch step {
            case .message(let text, let age, let isPublic):
                harness.receiveStatus(.status(revision: revision(harness, -age), text: text, isPublic: isPublic))
            case .removal(let age):
                harness.receiveStatus(.removal(revision: revision(harness, -age)))
            case .announce(let status, let age):
                // Every one arrives now: only its own time tells its age.
                harness.model.handle(.peer(PeerAnnouncement(
                    destination: Self.contact, displayName: "Peer", identityHash: Data(repeating: 0x55, count: 16),
                    heardAt: harness.clock.now, hops: 2, rawPacket: Data([0x01]) + Self.contact, publicStatus: status,
                    emittedAt: harness.clock.now.addingTimeInterval(-age)
                )))
            }
        }
        #expect(harness.model.personalStatus(for: Self.contact)?.text == expected)
        if expected != nil { harness.model.saveNow() }
        // The same after a relaunch, and once the announces are a day old no older text shows again.
        let relaunched = try await Harness(directory: harness.directory, clock: harness.clock)
        #expect(relaunched.model.personalStatus(for: Self.contact)?.text == expected)
        harness.clock.advance(Self.day + 1)
        let later = harness.model.personalStatus(for: Self.contact)?.text
        #expect(later == nil || later == expected)
    }

    @Test("The status of an older announce counts by its own time, without touching the contact")
    func olderAnnounce() async throws {
        let harness = try await Harness()
        harness.announce(Self.contact, status: .absent, name: "By radio")
        let peers = harness.model.peers
        harness.model.handle(.olderPublicStatus(PeerAnnouncement(
            destination: Self.contact, displayName: "By server", identityHash: Data(repeating: 0x55, count: 16),
            heardAt: harness.clock.now.addingTimeInterval(-600), hops: 3, rawPacket: Data([0x02]) + Self.contact,
            publicStatus: .text("Busy"), emittedAt: harness.clock.now.addingTimeInterval(-600)
        )))
        #expect(harness.model.personalStatus(for: Self.contact)?.text == "Busy")
        #expect(harness.model.peers == peers)
    }

    @Test("A blocked person's public status shows nowhere, and ours never goes to them in a message")
    func blocked() async throws {
        let harness = try await Harness()
        harness.receiveMessage(from: Self.contact, marker: true)
        await harness.model.flushStatuses()
        await harness.model.block(Self.contact)
        harness.model.saveOwnStatus(text: "Busy", audience: .everyone)
        await harness.model.flushStatuses()
        harness.announce(Self.contact, status: .text("Here"))
        #expect(harness.engine.payloads(to: Self.contact).allSatisfy { if case .request = $0 { true } else { false } })
        #expect(harness.model.personalStatus(for: Self.contact) == nil)
    }

    @Test("A time from a wrong clock does not win for ever")
    func wrongClock() {
        let arrival = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(StatusOrder.second(1_800_000_600.9, arrival: arrival) == 1_800_000_600)
        #expect(StatusOrder.second(1_900_000_000, arrival: arrival) == 1_800_000_000)
        #expect(StatusOrder.second(.nan, arrival: arrival) == 1_800_000_000)
        #expect(StatusOrder.second(-5, arrival: arrival) == 0)
        #expect(ReceivedStatusRecord(peer: Data(), revision: 3, text: nil, receivedAt: arrival).second == 1_800_000_000)
        #expect(ReceivedStatusRecord(peer: Data(), revision: LXMFPersonalStatus.maximumRevision, text: nil, receivedAt: arrival).second == 1_800_000_000)
    }
}
