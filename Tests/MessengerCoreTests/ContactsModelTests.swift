// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import RNSKit
import Testing

@MainActor
@Suite("Contacts model")
struct ContactsModelTests {
    /// The time the tests run at.
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// A contacts model over a fresh store, a contact file, and a recording mock engine.
    struct Harness {
        let directory: TemporaryDirectory
        let store: MessengerStore
        let engine: MockMessengerEngine
        let messenger: MessengerModel
        let contacts: ContactsModel

        /// The contact file of the harness.
        var contactFile: URL {
            directory.url.appendingPathComponent("contacts.json")
        }

        /// Creates the harness; `peers` are recorded before the app model loads.
        @MainActor
        init(peers: [PeerAnnouncement] = [], directory: TemporaryDirectory? = nil) throws {
            self.directory = try directory ?? TemporaryDirectory()
            store = try MessengerStore(directory: self.directory.url)
            for peer in peers {
                store.recordAnnouncement(peer)
            }
            engine = MockMessengerEngine(ownDestination: Fixture.destination(0x99))
            messenger = MessengerModel(engine: engine, store: store, now: { ContactsModelTests.now })
            contacts = ContactsModel(
                messenger: messenger,
                store: ContactStore(file: self.directory.url.appendingPathComponent("contacts.json")),
                now: { ContactsModelTests.now }
            )
        }

        /// A second contacts model reading the same file, as after a relaunch.
        @MainActor
        func reloaded() -> ContactsModel {
            ContactsModel(messenger: messenger, store: ContactStore(file: contactFile))
        }
    }

    /// An announce heard `minutes` before `now`.
    static func heard(_ destination: Data, _ name: String?, minutesAgo minutes: Double, hops: Int = 1) -> PeerAnnouncement {
        Fixture.announce(destination, name: name, heardAt: now.addingTimeInterval(-minutes * 60), hops: hops)
    }

    @Test("Peer lookups and shown-name counts stay correct and fast with 5,000 known peers")
    func manyPeers() throws {
        func destination(_ index: Int) -> Data {
            var bytes = Data(repeating: 0x40, count: 16)
            bytes[14] = UInt8(index >> 8)
            bytes[15] = UInt8(index & 0xFF)
            return bytes
        }
        // 5,000 peers: "Peer 0" … "Peer 4997" once each, and "Twin" twice.
        var announcements = (0..<4_998).map { Self.heard(destination($0), "Peer \($0)", minutesAgo: 1) }
        announcements.append(Self.heard(destination(4_998), "Twin", minutesAgo: 1))
        announcements.append(Self.heard(destination(4_999), " Twin ", minutesAgo: 2))
        let harness = try Harness(peers: announcements)
        let messenger = harness.messenger
        let contacts = harness.contacts
        try #require(messenger.peers.count == 5_000)

        #expect(messenger.knownPeer(destination(1_234))?.trimmedName == "Peer 1234")
        #expect(messenger.knownPeer(Fixture.destination(0x07)) == nil)
        #expect(messenger.peer(Fixture.destination(0x07)).destination == Fixture.destination(0x07))
        #expect(contacts.shownNameCount("Twin") == 2)
        #expect(contacts.shownNameCount("Peer 17") == 1)
        #expect(contacts.shownNameCount("Nobody") == 0)
        // A name that only looks the same counts: zero width space, word joiner, soft hyphen.
        for disguised in ["Twi\u{200B}n", "Twin\u{2060}", "T\u{AD}win"] {
            #expect(contacts.shownNameCount(disguised) == 2)
        }

        // An alias moves a peer to its new name.
        contacts.save(destination(17), alias: "Tw\u{200B}in")
        #expect(contacts.shownNameCount("Twin") == 3)
        #expect(contacts.shownNameCount("Peer 17") == 0)

        // Thousands of title lookups, as a long chat list renders, stay well under a frame
        // budget per call (the old scan copied every peer for each one).
        let clock = ContinuousClock()
        let elapsed = clock.measure {
            for index in 0..<5_000 {
                _ = messenger.knownPeer(destination(index))
                _ = contacts.shownNameCount("Peer \(index)")
                _ = contacts.name(for: destination(index))
            }
        }
        #expect(elapsed < .seconds(2))
    }

    @Test("A saved contact keeps its trimmed alias across a reload; a blank alias is nil")
    func persistence() throws {
        let harness = try Harness()
        let alice = Fixture.destination(0x01)
        let bob = Fixture.destination(0x02)
        guard case .saved(let saved) = harness.contacts.save(alice, alias: "  Ally \n") else {
            Issue.record("Alice was not saved")
            return
        }
        #expect(saved.alias == "Ally")
        #expect(saved.savedAt == Self.now)
        harness.contacts.save(bob, alias: "   ")
        #expect(harness.contacts.storageError == nil)

        let reloaded = harness.reloaded()
        #expect(reloaded.contacts.map(\.destination) == [alice, bob])
        #expect(reloaded.contact(alice)?.alias == "Ally")
        #expect(reloaded.contact(bob)?.alias == nil)
        #expect(reloaded.label(for: alice) == "Ally")
        #expect(reloaded.label(for: bob) == "Unnamed · 0202")
    }

    @Test("Saving an existing address returns the saved contact unchanged")
    func deduplication() throws {
        let harness = try Harness()
        let address = try #require(Data(hex: ContactAddressTests.sample))
        harness.contacts.save(address, alias: "Zoë")
        let parsed = try harness.contacts.parseAddress("  E3D185ED67FD403DA17679540299474E ").get()
        #expect(parsed == address)
        guard case .alreadySaved(let existing) = harness.contacts.save(parsed, alias: "Other") else {
            Issue.record("The duplicate was saved again")
            return
        }
        #expect(existing.alias == "Zoë")
        #expect(harness.contacts.contacts.count == 1)
        #expect(harness.reloaded().contacts.count == 1)
    }

    @Test("Our own address and malformed destinations are not saved")
    func rejectedSaves() throws {
        let harness = try Harness()
        #expect(harness.contacts.save(Fixture.destination(0x99)) == .rejected)
        #expect(harness.contacts.save(Data(repeating: 1, count: 15)) == .rejected)
        #expect(harness.contacts.contacts.isEmpty)
        #expect(harness.contacts.parseAddress(Fixture.destination(0x99).hex) == .failure(.ownAddress))
    }

    @Test("Alias changes and removal are saved")
    func aliasAndRemoval() async throws {
        let harness = try Harness(peers: [Self.heard(Fixture.destination(0x01), "Alice", minutesAgo: 4)])
        let alice = Fixture.destination(0x01)
        harness.contacts.save(alice)
        #expect(harness.contacts.label(for: alice) == "Alice")
        harness.contacts.setAlias("Work Alice", for: alice)
        #expect(harness.reloaded().label(for: alice) == "Work Alice")
        harness.contacts.setAlias(" ", for: alice)
        #expect(harness.contacts.label(for: alice) == "Alice")
        harness.contacts.remove(alice)
        #expect(harness.reloaded().contacts.isEmpty)
        let engine = harness.engine
        #expect(await eventually { engine.calls.contains(.forgetRoutes([alice])) })
    }

    @Test("An undecodable contact file is moved aside")
    func corruptFile() throws {
        let directory = try TemporaryDirectory()
        let file = directory.url.appendingPathComponent("contacts.json")
        try Data("not json".utf8).write(to: file)
        let store = ContactStore(file: file)
        #expect(store.contacts.isEmpty)
        #expect(FileManager.default.fileExists(atPath: file.appendingPathExtension("corrupt").path))
    }

    @Test("Scanning tells apart a valid address, our own, and anything else")
    func scanning() throws {
        let harness = try Harness()
        let sample = try #require(Data(hex: ContactAddressTests.sample))
        #expect(harness.contacts.scan(ContactAddressTests.sample) == .destination(sample))
        #expect(harness.contacts.scan("lxmf://" + Fixture.destination(0x99).hex) == .ownAddress)
        #expect(harness.contacts.scan("WIFI:S:home;T:WPA;P:secret;;") == .unsupported)
    }

    @Test("Find by name tells apart duplicate names by address and last announce")
    func duplicateNames() throws {
        let recent = try #require(Data(hex: "a1c3e5f71122334455667788999bbdcf"))
        let older = try #require(Data(hex: "260aa8b323a08ba6afec41262701077e"))
        let harness = try Harness(peers: [
            Self.heard(older, "Alice", minutesAgo: 130),
            Self.heard(recent, "Alice", minutesAgo: 4),
            Self.heard(Fixture.destination(0x03), "Bob", minutesAgo: 1),
        ])
        let found = harness.contacts.candidates(matching: "alice")
        #expect(found.map(\.destination) == [recent, older])
        #expect(found.map { $0.subtitle(now: Self.now) } == [
            "a1c3e5f7…99bbdcf · 4 min ago",
            "260aa8b3…701077e · 2 h ago",
        ])
        #expect(harness.contacts.candidates(matching: "ÁLICE").count == 2)
        #expect(harness.contacts.candidates(matching: "701077").map(\.destination) == [older])
        #expect(harness.contacts.candidates(matching: "Carol").isEmpty)
        #expect(harness.contacts.candidates(matching: "").count == 3)
    }

    @Test("Find by name includes saved contacts that were never heard, by alias")
    func savedUnheardFound() throws {
        let harness = try Harness()
        let unheard = Fixture.destination(0x05)
        harness.contacts.save(unheard, alias: "Relay")
        let found = harness.contacts.candidates(matching: "rel")
        #expect(found.map(\.destination) == [unheard])
        #expect(found.first?.isSaved == true)
        #expect(found.first?.subtitle(now: Self.now) == "05050505…5050505 · Never heard")
    }

    @Test("New chat rows count from the last announce or valid message, and only the group keeps the 30 minutes")
    func newChatElapsed() throws {
        let quiet = Fixture.destination(0x02)
        let writing = Fixture.destination(0x03)
        let saved = Fixture.destination(0x04)
        let harness = try Harness(peers: [
            Self.heard(quiet, "Eli", minutesAgo: 45),
            Self.heard(writing, "Noor", minutesAgo: 45),
            Self.heard(saved, "Zed", minutesAgo: 45),
        ])
        harness.contacts.save(saved)
        harness.messenger.handle(.received(Fixture.inbound(Fixture.hash(1), from: writing, at: Self.now.addingTimeInterval(-600))))
        harness.messenger.handle(.received(Fixture.inbound(Fixture.hash(2), from: saved, at: Self.now.addingTimeInterval(-300))))
        harness.messenger.handle(.received(Fixture.inbound(
            Fixture.hash(3), from: quiet, at: Self.now.addingTimeInterval(-60), signature: .invalid
        )))
        /// The time shown in the rows of `candidates`.
        func times(_ candidates: [ContactCandidate]) -> [String] {
            candidates.map { ContactFormatting.elapsed(since: $0.lastHeard, now: Self.now) }
        }
        let sections = harness.contacts.newChatSections(matching: "", now: Self.now)
        #expect(sections.active.map(\.destination) == [writing])
        #expect(times(sections.active) == ["10 min ago"])
        #expect(sections.earlier.map(\.destination) == [quiet])
        #expect(times(sections.earlier) == ["45 min ago"])
        #expect(times(sections.saved) == ["5 min ago"])
        // The header still reads Active for two hours.
        #expect(harness.messenger.activity(of: quiet, now: Self.now) == .active)
    }

    @Test("New chat groups saved contacts, active peers, and peers heard earlier")
    func newChatGrouping() throws {
        let saved = Fixture.destination(0x01)
        let active = Fixture.destination(0x02)
        let boundary = Fixture.destination(0x03)
        let earlier = Fixture.destination(0x04)
        let unheardSaved = Fixture.destination(0x05)
        let messageOnly = Fixture.destination(0x06)
        let harness = try Harness(peers: [
            Self.heard(saved, "Zed", minutesAgo: 2),
            Self.heard(active, "Alice", minutesAgo: 4),
            Self.heard(boundary, "Bea", minutesAgo: 30),
            Self.heard(earlier, nil, minutesAgo: 31),
        ])
        harness.messenger.handle(.received(Fixture.inbound(Fixture.hash(1), from: messageOnly)))
        harness.contacts.save(saved)
        harness.contacts.save(unheardSaved, alias: "Anna")

        let sections = harness.contacts.newChatSections(matching: "", now: Self.now)
        #expect(sections.saved.map(\.destination) == [unheardSaved, saved])
        #expect(sections.active.map(\.destination) == [active, boundary])
        #expect(sections.earlier.map(\.destination) == [earlier])
        #expect(sections.earlier.first?.label == "Unnamed · 0404")

        let filtered = harness.contacts.newChatSections(matching: "a", now: Self.now)
        #expect(filtered.saved.map(\.destination) == [unheardSaved])
        #expect(filtered.active.map(\.destination) == [active, boundary])
        #expect(harness.contacts.newChatSections(matching: "nobody", now: Self.now).isEmpty)
    }

    @Test("New chat sections stay fast with 5,000 heard peers and cap the heard groups")
    func newChatSectionsManyPeers() throws {
        func destination(_ index: Int) -> Data {
            var bytes = Data(repeating: 0x41, count: 16)
            bytes[14] = UInt8(index >> 8)
            bytes[15] = UInt8(index & 0xFF)
            return bytes
        }
        // 5,000 peers heard in bursts (100 share each minute, as after a reconnect), 300 of them
        // in the active window, some unnamed, a duplicate name or two.
        let announcements = (0..<5_000).map { index in
            Self.heard(destination(index), index % 7 == 0 ? nil : "Peer \(index % 4_000)", minutesAgo: Double(index / 100) * 10 + 1)
        }
        let harness = try Harness(peers: announcements)
        for index in stride(from: 0, to: 5_000, by: 100) {
            harness.contacts.save(destination(index))
        }
        try #require(harness.messenger.peers.count == 5_000)

        func milliseconds(_ body: () -> Void) -> Double {
            let start = DispatchTime.now().uptimeNanoseconds
            body()
            return Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        }
        var sections = NewChatSections(saved: [], active: [], earlier: [])
        var searched = NewChatSections(saved: [], active: [], earlier: [])
        _ = harness.contacts.newChatSections(matching: "", now: Self.now)
        // Interleaved runs against Find by name on the same peers: it orders every candidate in
        // full, comparing names on each tie, which is what New chat did before the fix. Both
        // slow down together on a loaded machine, so the ratio holds where a wall-clock budget
        // fails; the best of five drops a run that lost the CPU.
        var allRuns: [Double] = []
        var searchRuns: [Double] = []
        var fullOrderRuns: [Double] = []
        for _ in 0 ..< 5 {
            allRuns.append(milliseconds { sections = harness.contacts.newChatSections(matching: "", now: Self.now) })
            searchRuns.append(milliseconds { searched = harness.contacts.newChatSections(matching: "peer 12", now: Self.now) })
            fullOrderRuns.append(milliseconds { _ = harness.contacts.candidates(matching: "") })
        }
        let all = allRuns.min() ?? .infinity
        let search = searchRuns.min() ?? .infinity
        let fullOrder = fullOrderRuns.min() ?? .infinity
        print("newChatSections with 5,000 peers: \(String(format: "%.1f", all)) ms, searched \(String(format: "%.1f", search)) ms,"
            + " full ordering \(String(format: "%.1f", fullOrder)) ms")

        #expect(sections.saved.count == 50)
        let limit = ContactsModel.newChatHeardLimit
        #expect(sections.active.count == limit)
        #expect(sections.earlier.count == limit)
        #expect(sections.activeHiddenCount == 300 - 3 - limit)
        #expect(sections.earlierHiddenCount == 5_000 - 50 - (300 - 3) - limit)
        // Newest first within each group, saved contacts never repeated.
        let heardTimes = sections.earlier.compactMap(\.lastHeard)
        #expect(heardTimes == heardTimes.sorted(by: >))
        #expect(Set(sections.earlier.map(\.destination)).isDisjoint(with: sections.saved.map(\.destination)))
        // A search reaches peers beyond the cap.
        #expect(searched.earlier.contains { $0.destination == destination(4_012) } || searched.earlierHiddenCount > 0)
        // At most a third of the full ordering: before the fix New chat cost about as much
        // (287 ms on a quiet Mac). The absolute 50 ms budget holds only on a quiet Mac, so it
        // runs with MAGHOP_STRICT_TIMING=1, as a benchmark.
        #expect(all * 3 < fullOrder)
        if ProcessInfo.processInfo.environment["MAGHOP_STRICT_TIMING"] != nil {
            #expect(all < 50)
            #expect(search < 50)
        }
    }

    @Test("Details of an unheard address say so explicitly")
    func unheardDetail() throws {
        let harness = try Harness()
        let address = try #require(Data(hex: "b04aba23212897fea2af1011dc2418ce"))
        let detail = harness.contacts.detail(for: address)
        #expect(detail.title == "Unnamed · 18ce")
        #expect(detail.lastAnnounceText(now: Self.now) == "Never heard")
        #expect(detail.hopsText == "Unknown")
        #expect(detail.latestSignature == .noReceivedMessages)
        #expect(detail.latestSignature.text == "No received messages")
        #expect(detail.isSaved == false)
        #expect(ContactFormatting.wrappingAddress(address) == "b04aba23212897fe\u{200B}a2af1011dc2418ce")
    }

    @Test("Details keep zero hops, an alias over the announced name, and the latest signature")
    func knownDetail() throws {
        let peer = Fixture.destination(0x07)
        let harness = try Harness(peers: [Self.heard(peer, "Zoë Åström", minutesAgo: 12, hops: 0)])
        harness.messenger.handle(.received(Fixture.inbound(Fixture.hash(1), from: peer, signature: .valid)))
        harness.messenger.handle(.received(Fixture.inbound(
            Fixture.hash(2), from: peer, at: Self.now.addingTimeInterval(1), signature: .unknownSender
        )))
        harness.contacts.save(peer, alias: "Zoë")

        let detail = harness.contacts.detail(for: peer)
        #expect(detail.title == "Zoë")
        #expect(detail.announcedNameIfDifferent == "Zoë Åström")
        #expect(detail.isSaved)
        #expect(detail.hopsText == "0 hops")
        #expect(detail.lastAnnounceText(now: Self.now) == "12 min ago")
        #expect(detail.latestSignature == .notVerifiedYet)

        harness.messenger.handle(.signatureUpdated(messageHash: Fixture.hash(2), signature: .invalid))
        #expect(harness.contacts.detail(for: peer).latestSignature == .invalid)
        #expect(ContactFormatting.hops(1) == "1 hop")
        #expect(ContactFormatting.lastAnnounce(Self.now.addingTimeInterval(-30), now: Self.now) == "Just now")
        #expect(ContactFormatting.lastAnnounce(Self.now.addingTimeInterval(-2 * 86_400), now: Self.now) == "2 d ago")
    }

    @Test("A sender first seen through an unverified message gets its name and a verified signature from its announce")
    func unknownSenderAnnouncesLater() throws {
        let harness = try Harness()
        let peer = Fixture.destination(0x0C)
        harness.messenger.handle(.received(Fixture.inbound(Fixture.hash(4), from: peer, signature: .unknownSender)))
        #expect(harness.contacts.detail(for: peer).title.hasPrefix("Unnamed"))
        #expect(harness.contacts.detail(for: peer).latestSignature == .notVerifiedYet)

        // The engine reports the announce, then the late verdict.
        harness.messenger.handle(.peer(Self.heard(peer, "Alice", minutesAgo: 0)))
        harness.messenger.handle(.signatureUpdated(messageHash: Fixture.hash(4), signature: .valid))
        let detail = harness.contacts.detail(for: peer)
        #expect(detail.title == "Alice")
        #expect(detail.latestSignature == .valid)
    }

    @Test("Starting a conversation reuses the destination and remembers an empty thread")
    func startConversation() throws {
        let harness = try Harness()
        let fresh = Fixture.destination(0x0A)
        let existing = Fixture.destination(0x0B)
        harness.messenger.handle(.received(Fixture.inbound(Fixture.hash(3), from: existing)))
        #expect(harness.contacts.startConversation(with: fresh) == fresh)
        #expect(harness.contacts.startConversation(with: existing) == existing)
        #expect(harness.contacts.startedConversations == [fresh])
    }
}
