// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

@MainActor
@Suite("Contact cards in the app model")
struct SharedContactModelTests {
    typealias Harness = BlockingModelTests.Harness

    nonisolated static let now = BlockingModelTests.now
    nonisolated static let own = BlockingModelTests.own
    nonisolated static let eli = Data(hex: "21c45d3883d3cc96d2102278c1ffa8dc")!
    nonisolated static let maya = Data(hex: "ee1475a82264881531d6b3ecfe264670")!
    nonisolated static let twin = Data(hex: "f20b857946dcf3ab310955a931238d01")!
    nonisolated static let card = SharedContact(destination: eli, name: "Eli Brooks")

    /// Reports an announce with a name.
    func hear(_ destination: Data, _ name: String?, in harness: Harness) {
        harness.model.handle(.peer(PeerAnnouncement(
            destination: destination, displayName: name, identityHash: destination, heardAt: Self.now, hops: 2,
            rawPacket: Data([0x01]) + destination
        )))
    }

    /// A message from Maya with a card, stored and returned.
    @discardableResult
    func receive(
        _ card: SharedContact?, title: String = "", text: String? = nil, hash: UInt8 = 1, signature: MessageSignature = .valid,
        in harness: Harness
    ) throws -> StoredMessage {
        let messageHash = Data(repeating: hash, count: 32)
        harness.model.handle(.received(InboundMessage(
            messageHash: messageHash, source: Self.maya, sentAt: Self.now, receivedAt: Self.now, title: title,
            content: text ?? card?.fallbackText ?? "", signature: signature, route: .direct, sharedContact: card
        )))
        return try #require(harness.model.messages(with: Self.maya).last { $0.messageHash == messageHash })
    }

    /// The cards handed to the engine.
    func sentCards(_ harness: Harness) -> [(id: UUID, to: Data, content: String, contact: SharedContact, resumed: Bool)] {
        harness.engine.calls.compactMap {
            if case .sendContact(let id, let to, let content, let contact, let resumed) = $0 {
                return (id, to, content, contact, resumed)
            }
            return nil
        }
    }

    // MARK: - Sharing

    @Test("An offer has the address and the announced name, never the local label")
    func offer() async throws {
        let harness = try await Harness()
        let contacts = harness.contacts
        contacts.save(Self.eli, alias: "Secret label")
        #expect(contacts.shareOffer(for: Self.eli)?.card == SharedContact(destination: Self.eli))
        #expect(contacts.shareOffer(for: Self.eli)?.card.title == "LXMF contact")
        hear(Self.eli, "Eli \u{202E}Brooks", in: harness)
        #expect(contacts.shareOffer(for: Self.eli)?.card == Self.card)
        // Not saved, our own address, and blocked contacts are not shared.
        #expect(contacts.shareOffer(for: Self.maya) == nil && contacts.shareOffer(for: Self.own) == nil)
        #expect(await harness.model.block(Self.eli) == .changed)
        #expect(contacts.shareOffer(for: Self.eli) == nil)
    }

    @Test("A card is an ordinary message of the recipient's chat and leaves the draft and the reply alone")
    func shares() async throws {
        let harness = try await Harness(saved: [Self.eli, Self.maya])
        let model = harness.model
        hear(Self.eli, "Eli Brooks", in: harness)
        let original = try receive(nil, text: "Who drives?", in: harness)
        model.setDraft("Half a thought", for: Self.maya)
        #expect(model.setReplyTarget(original.id, in: Self.maya))
        let offer = try #require(harness.contacts.shareOffer(for: Self.eli))
        let id = try await harness.contacts.share(offer, with: Self.maya).get()

        let sent = try #require(sentCards(harness).first)
        #expect(sentCards(harness).count == 1)
        #expect(sent.id == id && sent.to == Self.maya && sent.contact == Self.card && sent.content == Self.card.fallbackText)
        let stored = try #require(model.message(id, with: Self.maya))
        #expect(stored.sharedContact == Self.card && stored.delivery == .queued && stored.reply == nil)
        #expect(stored.retryUntil == Self.now.addingTimeInterval(24 * 3600))
        #expect(stored.visibleText == Self.card.fallbackText)
        #expect(model.draft(for: Self.maya) == "Half a thought" && model.replyTarget(for: Self.maya) != nil)
        #expect(model.messages(with: Self.eli).isEmpty && !harness.contacts.startedConversations.contains(Self.eli))
        // The usual states follow.
        model.handle(.outbound(id: id, status: .storedForDelivery(at: Self.now, node: Self.twin)))
        model.handle(.outbound(id: id, status: .delivered(at: Self.now)))
        #expect(model.message(id, with: Self.maya)?.delivery == .delivered(at: Self.now))
    }

    @Test("Both people are checked again when the card is sent")
    func rechecks() async throws {
        let harness = try await Harness(saved: [Self.eli, Self.maya, Self.twin])
        let contacts = harness.contacts
        let offer = try #require(contacts.shareOffer(for: Self.eli))
        #expect(await contacts.share(offer, with: Self.eli) == .failure(.recipientUnavailable))
        #expect(await contacts.share(offer, with: Self.own) == .failure(.recipientUnavailable))
        #expect(await contacts.share(offer, with: Data([1, 2])) == .failure(.recipientUnavailable))
        contacts.remove(Self.twin)
        #expect(await contacts.share(offer, with: Self.twin) == .failure(.recipientUnavailable))
        #expect(await harness.model.block(Self.maya) == .changed)
        #expect(await contacts.share(offer, with: Self.maya) == .failure(.recipientUnavailable))
        #expect(await harness.model.unblock(Self.maya) == .changed)
        #expect(await harness.model.block(Self.eli) == .changed)
        #expect(await contacts.share(offer, with: Self.maya) == .failure(.contactUnavailable))
        #expect(await harness.model.unblock(Self.eli) == .changed)
        contacts.remove(Self.eli)
        #expect(await contacts.share(offer, with: Self.maya) == .failure(.contactUnavailable))
        #expect(sentCards(harness).isEmpty && harness.model.messages(with: Self.maya).isEmpty)
    }

    @Test("Try again and a relaunch send the same card, also when the name changed")
    func retries() async throws {
        let directory = try TemporaryDirectory()
        let harness = try await Harness(directory: directory, saved: [Self.eli, Self.maya])
        hear(Self.eli, "Eli Brooks", in: harness)
        let offer = try #require(harness.contacts.shareOffer(for: Self.eli))
        let id = try await harness.contacts.share(offer, with: Self.maya).get()
        hear(Self.eli, "Somebody else", in: harness)
        harness.model.handle(.outbound(id: id, status: .failed(reason: "No path")))
        #expect(await harness.model.retry(messageID: id))
        #expect(sentCards(harness).map(\.id) == [id, id] && sentCards(harness).last?.contact == Self.card)
        harness.model.saveNow()

        let relaunched = try await Harness(directory: directory)
        let resumed = try #require(sentCards(relaunched).first)
        #expect(resumed.id == id && resumed.contact == Self.card && resumed.content == Self.card.fallbackText && resumed.resumed)
        // Blocked before the next launch: the pending card is never sent.
        #expect(await relaunched.model.block(Self.maya) == .changed)
        relaunched.model.saveNow()
        #expect(sentCards(try await Harness(directory: directory)).isEmpty)
    }

    @Test("An engine without cards sends the text")
    func plainEngine() async throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        let engine = ReferenceRecordingEngine()
        let model = MessengerModel(engine: engine, store: store, now: { Self.now })
        let contacts = ContactsModel.shared(for: model)
        contacts.save(Self.eli)
        contacts.save(Self.maya)
        let offer = try #require(contacts.shareOffer(for: Self.eli))
        let id = try await contacts.share(offer, with: Self.maya).get()
        #expect(engine.calls == [.send(id: id, content: "LXMF contact: \(Self.eli.hex)")])
    }

    // MARK: - Picker

    @Test("The picker lists who can get the card, tells namesakes apart and sends once")
    func picker() async throws {
        let harness = try await Harness()
        let contacts = harness.contacts
        contacts.save(Self.eli, alias: "Maya Chen")
        contacts.save(Self.maya, alias: "Maya Chen")
        contacts.save(Self.twin, alias: "Alex Park")
        let blocked = Data(repeating: 0x33, count: 16)
        contacts.save(blocked, alias: "Luca")
        #expect(await harness.model.block(blocked) == .changed)
        #expect(ContactShareModel(sharing: blocked, contacts: contacts) == nil)

        let picker = try #require(ContactShareModel(sharing: Self.eli, contacts: contacts, locale: Locale(identifier: "en")))
        #expect(picker.results().destinations == [Self.twin, Self.maya])
        // The namesake is the shared contact, which is not in the list.
        #expect(picker.results().contact(Self.maya)?.shortAddress == "ee1475…4670")
        #expect(picker.results().contact(Self.twin)?.shortAddress == nil)
        #expect(picker.recipient == nil)
        #expect(await picker.send() == .failure(.recipientUnavailable))
        picker.select(Self.eli)
        picker.select(blocked)
        #expect(picker.recipient == nil)
        picker.select(Self.maya)
        picker.text = "F20B8579"
        // Out of sight is not chosen any more.
        #expect(picker.results().destinations == [Self.twin] && picker.recipient == nil)
        picker.text = "nobody"
        #expect(picker.results().state == .noMatch)
        picker.text = "chen"
        picker.select(Self.maya)
        picker.text = "maya"
        #expect(picker.recipient == Self.maya)
        #expect(picker.sendTitle(on: .phone) == "Send to \u{2068}Maya Chen\u{2069} · 4670")
        #expect(picker.sendTitle(on: .wide) == "Send to \u{2068}Maya Chen\u{2069} · ee1475…4670")
        #expect(picker.spokenSendTitle.hasSuffix("address ending in 4 6 7 0"))
        // The choice goes away with the contact, is reported once, and does not come back by itself.
        #expect(!picker.dropUnavailableRecipient() && picker.recipient == Self.maya)
        contacts.remove(Self.maya)
        #expect(picker.recipient == nil)
        #expect(picker.dropUnavailableRecipient() && !picker.dropUnavailableRecipient())
        contacts.save(Self.maya, alias: "Maya Chen")
        #expect(picker.recipient == nil)
        picker.select(Self.maya)
        contacts.remove(Self.maya)
        #expect(await picker.send() == .failure(.recipientUnavailable))
        #expect(!picker.isSending && !picker.dropUnavailableRecipient())
        contacts.save(Self.maya, alias: "Maya Chen")
        #expect(picker.recipient == nil)
        picker.select(Self.maya)
        guard case .success? = await picker.send() else {
            Issue.record("not sent")
            return
        }
        #expect(await picker.send() == nil)
        #expect(sentCards(harness).count == 1)
        // Without anybody else there is nobody to choose.
        contacts.remove(Self.maya)
        contacts.remove(Self.twin)
        picker.text = ""
        #expect(picker.results().state == .noContacts)
    }

    @Test("A chosen person whom a new name takes out of the search result is not chosen any more")
    func renamedWhileChosen() async throws {
        let harness = try await Harness()
        harness.contacts.save(Self.eli)
        harness.contacts.save(Self.maya)
        hear(Self.maya, "Maya Chen", in: harness)
        let picker = try #require(ContactShareModel(sharing: Self.eli, contacts: harness.contacts))
        picker.text = "maya"
        picker.select(Self.maya)
        #expect(!picker.dropUnavailableRecipient() && picker.recipient == Self.maya)
        hear(Self.maya, "Somebody else", in: harness)
        #expect(picker.results().state == .noMatch)
        // Send refuses by itself, also before the screen noticed.
        #expect(await picker.send() == .failure(.recipientUnavailable))
        #expect(picker.recipient == nil && !picker.isSending && sentCards(harness).isEmpty)
        // The new name is no reason while the person is still listed.
        picker.text = ""
        picker.select(Self.maya)
        hear(Self.maya, "Maya Chen", in: harness)
        #expect(!picker.dropUnavailableRecipient() && picker.recipient == Self.maya)
        picker.text = "maya"
        hear(Self.maya, "Somebody else", in: harness)
        #expect(picker.dropUnavailableRecipient() && !picker.dropUnavailableRecipient() && picker.recipient == nil)
    }

    @Test("A Send whose picker was closed in the meantime opens no chat")
    func closedWhileSending() async throws {
        let harness = try await Harness()
        harness.contacts.save(Self.eli)
        harness.contacts.save(Self.maya)
        let picker = try #require(ContactShareModel(sharing: Self.eli, contacts: harness.contacts))
        picker.select(Self.maya)
        // Cancel comes while Send hands the card over.
        withObservationTracking { _ = picker.isSending } onChange: {
            MainActor.assumeIsolated { picker.close() }
        }
        #expect(await picker.send() == nil)
        #expect(sentCards(harness).count == 1)
        // A picker that comes back on screen, after a swipe back that was not finished, works as before.
        let covered = try #require(ContactShareModel(sharing: Self.eli, contacts: harness.contacts))
        covered.select(Self.maya)
        covered.close()
        covered.open()
        guard case .success? = await covered.send() else {
            Issue.record("not sent")
            return
        }
    }

    @Test("Recent lists the last three people written with, once, and stays as it was")
    func recentRecipients() async throws {
        let harness = try await Harness()
        let contacts = harness.contacts
        contacts.save(Self.eli, alias: "Eli Brooks")
        let people = (1...5).map { Data(repeating: UInt8($0), count: 16) }
        for (person, name) in zip(people, ["Ada", "Ben", "Cleo", "Dan", "Eve"]) { contacts.save(person, alias: name) }
        let offer = try #require(contacts.shareOffer(for: Self.eli))
        for person in people.dropLast() { _ = await contacts.share(offer, with: person) }
        let picker = try #require(ContactShareModel(sharing: Self.eli, contacts: contacts, locale: Locale(identifier: "en")))
        let results = picker.results()
        #expect(results.sections.first?.letter == "Recent" && results.sections.first?.rows.count == 3)
        #expect(results.destinations.count == 5 && Set(results.destinations) == Set(people))
        let recent = results.sections[0].rows.map(\.destination)
        _ = await contacts.share(offer, with: people[4])
        #expect(picker.results().sections[0].rows.map(\.destination) == recent)
        // A search has only letters, and somebody removed leaves.
        picker.text = "e"
        #expect(!picker.results().sections.contains { $0.letter == "Recent" })
        picker.text = ""
        contacts.remove(recent[0])
        #expect(picker.results().sections[0].rows.map(\.destination) == Array(recent.dropFirst()))
    }

    @Test("A second tap takes the choice back on iPad and Mac, and the arrows walk the list")
    func choiceAndKeys() async throws {
        let harness = try await Harness()
        let contacts = harness.contacts
        for contact in [Self.eli, Self.maya, Self.twin] { contacts.save(contact) }
        contacts.save(Self.twin, alias: "Alex Park")
        let picker = try #require(ContactShareModel(sharing: Self.eli, contacts: contacts, locale: Locale(identifier: "en")))
        picker.choose(Self.maya, on: .phone)
        picker.choose(Self.maya, on: .phone)
        #expect(picker.recipient == Self.maya)
        picker.choose(Self.maya, on: .wide)
        #expect(picker.recipient == nil && picker.sendTitle(on: .wide) == "Send")
        let results = picker.results()
        let (first, last) = (results.destinations[0], results.destinations[1])
        #expect(picker.press(.down, focus: .field, on: .wide, in: results) == .focus(.row(first)))
        #expect(picker.press(.down, focus: .row(first), on: .wide, in: results) == .focus(.row(last)))
        #expect(picker.press(.down, focus: .row(last), on: .wide, in: results) == .handled)
        #expect(picker.press(.up, focus: .row(first), on: .wide, in: results) == .focus(.field))
        #expect(picker.press(.confirm, focus: .row(last), on: .wide, in: results) == .open(last))
        #expect(picker.press(.confirm, focus: .field, on: .wide, in: results) == .open(first))
        #expect(picker.press(.confirm, focus: .field, on: .phone, in: results) == .focus(.screen))
        #expect(picker.press(.escape, focus: .field, on: .wide, in: results) == .close)
        picker.text = "nobody"
        let none = picker.results()
        #expect(picker.press(.down, focus: .field, on: .wide, in: none) == .focus(.offer))
        #expect(picker.press(.confirm, focus: .offer, on: .wide, in: none) == .focus(.field) && picker.text.isEmpty)
    }

    @Test("The words name the person only when the card does")
    func words() {
        let named = SharedContact(destination: Self.eli, name: "Eli Brooks")
        let unnamed = SharedContact(destination: Self.eli)
        #expect(ContactShareText.note(named) == "Only the public name and LXMF address will be sent.")
        #expect(ContactShareText.note(unnamed) == "Only the LXMF address will be sent.")
        #expect(ContactShareText.advice(named) == "Check the address with \u{2068}Eli\u{2069} before sharing sensitive information.")
        #expect(ContactShareText.advice(unnamed) == "Check the address with this person before sharing sensitive information.")
        #expect(ContactShareText.sharedBy(nil) == "Shared by you")
        #expect(ContactShareText.spokenCard(unnamed) == "Contact card, LXMF contact, address ending in a 8 d c")
        #expect(ContactShareText.spokenCard(named, isOwn: true) == "Contact card, This is your address, address ending in a 8 d c")
        #expect(ContactShareText.refusal(.contactUnavailable) == "You can no longer share this contact.")
        #expect(ContactShareText.refusal(.recipientUnavailable) == "This recipient is unavailable. Choose someone else.")
    }

    // MARK: - Receiving

    @Test("A card is new, saved, blocked or our own by its full address")
    func states() async throws {
        let harness = try await Harness()
        let contacts = harness.contacts
        let first = try receive(Self.card, hash: 1, in: harness)
        let second = try receive(SharedContact(destination: Self.eli), hash: 2, in: harness)
        var close = Self.eli
        close[15] ^= 1
        let other = try receive(SharedContact(destination: close, name: "Eli Brooks"), hash: 3, in: harness)
        let mine = try receive(SharedContact(destination: Self.own, name: "Me"), hash: 4, in: harness)
        let plain = try receive(nil, text: "Hi", hash: 5, in: harness)
        // Receiving saves nobody.
        #expect(contacts.contacts.isEmpty)
        #expect(contacts.sharedContactState(of: first) == .new && contacts.sharedContactState(of: second) == .new)
        #expect(contacts.sharedContactState(of: mine) == .ownAddress && contacts.sharedContactState(of: plain) == nil)
        contacts.save(Self.eli)
        #expect(contacts.sharedContactState(of: first) == .saved && contacts.sharedContactState(of: second) == .saved)
        #expect(contacts.sharedContactState(of: other) == .new)
        #expect(await harness.model.block(Self.eli) == .changed)
        #expect(contacts.sharedContactState(of: first) == .blocked)
        contacts.remove(Self.eli)
        #expect(contacts.sharedContactState(of: first) == .blocked)
        #expect(contacts.saveSharedContact(from: first) == .refused)
        #expect(contacts.saveSharedContact(from: mine) == .refused && contacts.saveSharedContact(from: plain) == .refused)
        #expect(harness.model.isBlocked(Self.eli) && contacts.contacts.isEmpty)
    }

    @Test("Saving keeps an existing label, and the card keeps its own name")
    func saves() async throws {
        let harness = try await Harness()
        let contacts = harness.contacts
        let message = try receive(Self.card, in: harness)
        let calls = harness.engine.calls.count
        guard case .saved(let contact) = contacts.saveSharedContact(from: message, label: "  Eli from the hike ") else {
            Issue.record("not saved")
            return
        }
        #expect(contact.destination == Self.eli && contact.alias == "Eli from the hike")
        #expect(contacts.saveSharedContact(from: message, label: "Another") == .alreadySaved(contact))
        #expect(contacts.contact(Self.eli)?.alias == "Eli from the hike")
        #expect(harness.model.message(message.id, with: Self.maya)?.sharedContact == Self.card)
        // Nothing is sent and no chat starts.
        #expect(!harness.engine.calls.dropFirst(calls).contains { if case .send = $0 { true } else { false } })
        #expect(harness.model.messages(with: Self.eli).isEmpty)
        // Removed, it can be saved again, without a label.
        contacts.remove(Self.eli)
        guard case .saved(let again) = contacts.saveSharedContact(from: message) else {
            Issue.record("not saved again")
            return
        }
        #expect(again.destination == Self.eli && again.alias == nil)
    }

    @Test("A contact that cannot be written is not shown as saved")
    func saveFails() async throws {
        let harness = try await Harness()
        let message = try receive(Self.card, in: harness)
        // A folder in place of the file refuses the write.
        let file = harness.directory.url.appendingPathComponent("contacts-\(Self.own.hex).json")
        try FileManager.default.createDirectory(at: file.appendingPathComponent("x"), withIntermediateDirectories: true)
        #expect(harness.contacts.saveSharedContact(from: message) == .failed)
        #expect(harness.contacts.sharedContactState(of: message) == .new && harness.contacts.storageError != nil)
        try FileManager.default.removeItem(at: file)
        guard case .saved = harness.contacts.saveSharedContact(from: message) else {
            Issue.record("not saved after the error")
            return
        }
        #expect(harness.contacts.storageError == nil)
    }

    @Test("A card offers nothing until its message is verified")
    func signatures() async throws {
        let harness = try await Harness()
        let contacts = harness.contacts
        let pending = try receive(Self.card, title: "Driver", hash: 1, signature: .unknownSender, in: harness)
        let forged = try receive(Self.card, hash: 2, signature: .invalid, in: harness)
        #expect(contacts.sharedContactState(of: pending) == .unverified && contacts.sharedContactState(of: forged) == .unverified)
        #expect(contacts.saveSharedContact(from: pending) == .refused && contacts.saveSharedContact(from: forged) == .refused)
        // An invalid card shows and finds nothing.
        #expect(ChatSummary(peer: StoredPeer(destination: Self.maya), lastMessage: forged).preview == SignatureNotice.invalidPreview)
        #expect(MessageNotification(message: forged, senderName: "Maya", badge: 1).body == MessageNotification.unverifiedBody)
        #expect(ChatSearch.matches("Eli", in: [forged]) { _ in nil }.isEmpty)
        // Until the check, the card says nothing about the person or the text, anywhere.
        #expect(pending.withheldContactReason == "Message not verified yet" && pending.sharedContactNote == nil)
        #expect(forged.withheldContactReason == nil, "hidden like any message with an invalid signature")
        #expect(ChatSummary(peer: StoredPeer(destination: Self.maya), lastMessage: pending).preview == "Contact details hidden · Message not verified yet")
        #expect(MessageNotification(message: pending, senderName: "Maya", badge: 1).body == "Contact details hidden · Message not verified yet")
        #expect(MessageAction.actions(for: pending) == [.info])
        #expect(pending.infoText == "Contact details hidden" && forged.infoText == SignatureNotice.invalidPreview)
        #expect(ChatSearch.matches("Eli", in: [pending]) { _ in nil }.isEmpty)
        #expect(ChatSearch.matches("Driver", in: [pending]) { _ in nil }.isEmpty)
        let index = MessageSearchIndex()
        index.update(Self.maya, messages: harness.model.messages(with: Self.maya))
        #expect(index.search("Eli").isEmpty && index.search("Driver").isEmpty)
        // The stored verdict counts, not the one the screen still has.
        harness.model.handle(.signatureUpdated(messageHash: Data(repeating: 1, count: 32), signature: .valid))
        let verified = try #require(harness.model.message(pending.id, with: Self.maya))
        #expect(verified.withheldContactReason == nil)
        index.update(Self.maya, messages: harness.model.messages(with: Self.maya))
        #expect(index.search("Eli").map(\.messageID) == [verified.id])
        #expect(index.search("Driver").map(\.messageID) == [verified.id])
        #expect(verified.sharedContactNote == "Driver" && verified.infoText == Self.card.fallbackText)
        #expect(contacts.sharedContactState(of: verified) == .new)
        guard case .saved = contacts.saveSharedContact(from: pending) else {
            Issue.record("not saved once verified")
            return
        }
    }

    @Test("A card whose check can no longer happen stays hidden, with no way to try again")
    func checkEnded() async throws {
        let harness = try await Harness()
        var ended = try receive(Self.card, title: "Driver", signature: .unknownSender, in: harness)
        ended.signatureCheckEnded = true
        #expect(ended.withheldContactReason == "Couldn’t verify message" && ended.sharedContactNote == nil)
        #expect(ended.infoText == "Contact details hidden" && SignatureNotice(ended).infoValue == "Couldn’t verify")
        #expect(MessageAction.actions(for: ended) == [.info])
        #expect(harness.contacts.sharedContactState(of: ended) == .unverified)
        let peer = StoredPeer(destination: Self.maya)
        let shown = [
            ChatSummary(peer: peer, lastMessage: ended).preview,
            MessageNotification(message: ended, senderName: "Maya", badge: 1).body,
            MessengerModel.excerpt(of: ended),
        ]
        for text in shown {
            #expect(text == "Contact details hidden · Couldn’t verify message")
        }
        #expect(ended.searchText.isEmpty && ended.canBeEvidence == false)
    }

    // MARK: - Reports

    /// What of the card must never be in a report: the name, the address, whole or in part, and the text
    /// the sender added.
    nonisolated static let secrets = ["Eli", "Brooks", eli.hex, String(eli.hex.prefix(6)), "Driver", "seats"]

    @Test("A hidden card never gets into a report, not even as its plain text", arguments: [false, true])
    func hiddenEvidence(isEnded: Bool) async throws {
        let harness = try await Harness()
        let model = harness.model
        let plain = try receive(nil, text: "Hello", hash: 2, in: harness)
        let hidden = try receive(
            Self.card, title: "Driver", text: "Ask him about the seats", hash: 1, signature: .unknownSender, in: harness
        )
        let fallback = try receive(Self.card, hash: 3, signature: .unknownSender, in: harness)
        #expect(!hidden.canBeEvidence && !fallback.canBeEvidence && plain.canBeEvidence)
        // The builder refuses it, whoever chose it.
        var draft = ReportDraft(destination: Self.maya, highlightedMessageID: hidden.id)
        draft.reason = .spam
        draft.includeHighlightedMessage()
        draft.selectedMessageIDs.formUnion([plain.id, fallback.id])
        var conversation = model.messages(with: Self.maya)
        if isEnded {
            for index in conversation.indices where conversation[index].signature == .unknownSender {
                conversation[index].signatureCheckEnded = true
            }
        }
        #expect(throws: ReportBuildError.hiddenMessage) {
            try ReportBuilder.build(draft, conversation: conversation, createdAt: Self.now)
        }
        // The draft does not keep it, and the rest goes on.
        _ = model.startReport(about: Self.maya, message: hidden.id)
        #expect(!model.updateReportDraft(draft))
        guard case .success(let report) = model.reviewReport(about: Self.maya) else {
            Issue.record("the other message can still be reported")
            return
        }
        #expect(report.messages.map(\.text) == ["Hello"])
        let body = String(decoding: try report.canonicalBody(), as: UTF8.self)
        let preview = try #require(model.reportPreviewText(about: Self.maya))
        for secret in Self.secrets {
            #expect(!body.contains(secret) && !preview.contains(secret), "\(secret) leaves the device")
        }
        // Without any message the sender can be reported too.
        draft.selectedMessageIDs = []
        #expect(model.updateReportDraft(draft))
        guard case .success(let empty) = model.reviewReport(about: Self.maya) else {
            Issue.record("the sender can be reported without a message")
            return
        }
        #expect(empty.messages.isEmpty)
    }

    @Test("A card verified later is not chosen by itself, and can then be chosen")
    func verifiedEvidence() async throws {
        let harness = try await Harness()
        let model = harness.model
        let hidden = try receive(Self.card, hash: 1, signature: .unknownSender, in: harness)
        var draft = model.startReport(about: Self.maya, message: hidden.id)
        draft.reason = .spam
        draft.includeHighlightedMessage()
        #expect(!model.updateReportDraft(draft))
        model.handle(.signatureUpdated(messageHash: Data(repeating: 1, count: 32), signature: .valid))
        guard case .success(let before) = model.reviewReport(about: Self.maya) else {
            Issue.record("no report")
            return
        }
        #expect(before.messages.isEmpty, "it needs a new choice")
        #expect(model.updateReportDraft(draft))
        guard case .success(let after) = model.reviewReport(about: Self.maya) else {
            Issue.record("no report after the choice")
            return
        }
        #expect(after.messages.map(\.text) == [Self.card.fallbackText])
    }

    @Test("A chosen message that gets hidden after the review stops the report until a new review")
    func hiddenAfterReview() async throws {
        let harness = try await Harness()
        let model = harness.model
        let plain = try receive(nil, text: "Hello", hash: 2, in: harness)
        let card = try receive(Self.card, hash: 1, in: harness)
        var draft = model.startReport(about: Self.maya, message: card.id)
        draft.reason = .spam
        draft.alsoBlock = false
        draft.selectedMessageIDs = [card.id, plain.id]
        #expect(model.updateReportDraft(draft))
        // Hidden behind the back of the screens.
        model.handle(.signatureUpdated(messageHash: Data(repeating: 1, count: 32), signature: .unknownSender))
        #expect(model.message(card.id, with: Self.maya)?.canBeEvidence == false)
        #expect(await model.submitReport(about: Self.maya) == .idle, "nothing goes out")
        guard case .success(let rest) = model.reviewReport(about: Self.maya) else {
            Issue.record("the rest can be reviewed")
            return
        }
        #expect(rest.messages.map(\.text) == ["Hello"])
        #expect(rest.id != draft.submissionID.uuidString.lowercased(), "another report than the one reviewed")
    }

    // MARK: - Text

    @Test("Previews, notifications and quotes name the contact")
    func previews() async throws {
        let harness = try await Harness()
        let message = try receive(Self.card, in: harness)
        var mine = message
        mine.direction = .outbound
        let peer = StoredPeer(destination: Self.maya)
        #expect(message.visibleText == Self.card.fallbackText && message.sharedContactNote == nil)
        #expect(ChatSummary(peer: peer, lastMessage: message).preview == "Contact · Eli Brooks")
        #expect(ChatSummary(peer: peer, lastMessage: mine).preview == "You: Contact · Eli Brooks")
        #expect(MessengerModel.excerpt(of: message) == "Contact · Eli Brooks")
        #expect(MessageNotification(message: message, senderName: "Maya", badge: 1).body == "Contact · Eli Brooks")
        #expect(MessageNotification(message: message, senderName: "Maya", badge: 1, preview: .nameOnly).body == "New message")
        let unnamed = try receive(SharedContact(destination: Self.eli), hash: 2, in: harness)
        #expect(ChatSummary(peer: peer, lastMessage: unnamed).preview == "Contact")
        // A reply quotes the short form.
        #expect(harness.model.setReplyTarget(message.id, in: Self.maya))
        #expect(await harness.model.send("Thanks", to: Self.maya))
        #expect(harness.engine.calls.contains {
            if case .sendReply(_, _, _, let reply) = $0 { reply.quote == "Contact · Eli Brooks" } else { false }
        })
    }

    @Test("Text the sender added to a card is never hidden")
    func note() async throws {
        let harness = try await Harness()
        let message = try receive(Self.card, text: "Ask him about the seats", in: harness)
        #expect(message.sharedContactNote == "Ask him about the seats")
        #expect(ChatSummary(peer: StoredPeer(destination: Self.maya), lastMessage: message).preview == "Contact · Eli Brooks")
        #expect(MessageNotification(message: message, senderName: "Maya", badge: 1).body == "Contact · Eli Brooks")
        // A text for another address than the card's is shown too.
        let swapped = try receive(Self.card, text: SharedContact(destination: Self.twin, name: "Eli Brooks").fallbackText, hash: 2, in: harness)
        #expect(swapped.sharedContactNote == swapped.text)
        // So is the title of the message, over the text.
        let titled = try receive(Self.card, title: "Saturday", text: "Ask him about the seats", hash: 3, in: harness)
        #expect(titled.sharedContactNote == "Saturday\nAsk him about the seats")
    }

    @Test("Search finds a card by its name and its full address")
    func search() async throws {
        let harness = try await Harness()
        let card = try receive(Self.card, hash: 1, in: harness)
        let noted = try receive(Self.card, text: "Here", hash: 2, in: harness)
        try receive(nil, text: "Hello", hash: 3, in: harness)
        for query in ["eli brooks", "ÉLI", Self.eli.hex.uppercased(), "ffa8dc"] {
            #expect(Set(ChatSearch.matches(query, in: [card, noted]) { _ in nil }.map(\.messageID)) == [card.id, noted.id], "\(query)")
            let index = MessageSearchIndex()
            index.update(Self.maya, messages: harness.model.messages(with: Self.maya))
            #expect(Set(index.search(query).map(\.messageID)) == [card.id, noted.id], "\(query)")
        }
        // The name is no link of Shared in chat.
        let link = try receive(SharedContact(destination: Self.eli, name: "https://example.com"), hash: 4, in: harness)
        #expect(SharedCollection.build([link]) { _, _ in true }.items.isEmpty)
    }

    // MARK: - Store

    @Test("Cards survive a relaunch, duplicates are dropped and earlier stores open")
    func store() async throws {
        let directory = try TemporaryDirectory()
        let harness = try await Harness(directory: directory)
        let message = try receive(Self.card, in: harness)
        try receive(Self.card, in: harness)
        #expect(harness.model.messages(with: Self.maya).count == 1)
        harness.model.saveNow()
        let reopened = try MessengerStore(directory: directory.url)
        #expect(reopened.messages(with: Self.maya) == [message])

        let json = #"{"id":"6E0F3C1A-5B2D-4C8E-9A71-2F4D6B8C0E13","peer":"EREREREREREREREREREREQ==","direction":"inbound","title":"","text":"Hi","date":0}"#
        let old = try JSONDecoder().decode(StoredMessage.self, from: Data(json.utf8))
        #expect(old.sharedContact == nil && old.sharedContactNote == nil && old.previewText == "Hi")
        // An earlier version, which does not know the key, reads the text with the address.
        let object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(message)) as? [String: Any])
        #expect(object["sharedContact"] != nil && object["text"] as? String == Self.card.fallbackText)
    }

    // MARK: - Demo boards

    @Test("Each demo board shows its card or its picker", arguments: SharedContactBoard.allCases)
    func boards(_ board: SharedContactBoard) async throws {
        #expect(SharedContactBoard(screen: board.rawValue) == board && SharedContactBoard(screen: "contact") == nil)
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        let own = Data(repeating: 0x0F, count: 16)
        board.seed(store, own: own, now: Date())
        guard let peer = board.peer else {
            #expect(board.isPicker && store.peers.count == (board == .nobody ? 0 : 3))
            return
        }
        let cards = store.messages(with: peer).filter { $0.sharedContact != nil }
        #expect(cards.count == (board == .states ? 8 : [.received, .review, .saved].contains(board) ? 3 : 1))
        // The states show a card that waits for its check, and one whose check has ended.
        let hidden = Set(cards.compactMap(\.withheldContactReason))
        #expect(hidden.count == (board == .states ? 2 : [.received, .review, .saved].contains(board) ? 1 : 0))
        #expect(cards.count { $0.direction == .outbound } == (board == .sent || board == .states ? 1 : 0))
    }
}
