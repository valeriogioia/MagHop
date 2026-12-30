// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit
import Testing

@Suite("Signature checks with the link identity and late keys")
struct LinkIdentityTests {
    let us = Identity()
    let sender = Identity()
    let linkID = Data(repeating: 0x11, count: 16)
    let otherLinkID = Data(repeating: 0x22, count: 16)
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    /// A message from `sender` to us, packed and signed.
    private func packed(_ content: String, timestamp: Double = 1_800_000_000) throws -> Data {
        let message = LXMFMessage(
            destinationHash: us.destinationHash(for: .lxmfDelivery),
            sourceHash: sender.destinationHash(for: .lxmfDelivery),
            timestamp: timestamp,
            content: content
        )
        return try message.pack(signer: sender).bytes
    }

    /// A valid `lxmf.delivery` announce of `identity`.
    private func announce(of identity: Identity, name: String, stamped: Bool = true) throws -> Announce {
        let raw = try AnnounceBuilder.build(
            identity: identity,
            fullName: KnownAspect.lxmfDelivery.rawValue,
            appData: AnnounceBuilder.lxmfDeliveryAppData(displayName: name),
            stamp: stamped ? cheapStamp(for: identity) : nil
        )
        return try Announce(packet: try Packet(raw: raw), requiredStampCost: Self.testStampCost)
    }

    /// Stamp cost the test announces are judged against: cheap, but a stamp is still required.
    private static let testStampCost = 6.0

    /// A destination stamp worth at least `testStampCost` for the identity's delivery destination.
    private func cheapStamp(for identity: Identity) -> Data {
        let material = AnnounceBuilder.stampMaterial(identity: identity, fullName: KnownAspect.lxmfDelivery.rawValue)
        var generator = SystemRandomNumberGenerator()
        while true {
            let stamp = Data((0 ..< Stamp.length).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
            if Stamp.isValid(stamp: stamp, cost: Self.testStampCost, material: material) {
                return stamp
            }
        }
    }

    /// Unpacks a delivery or records an issue.
    private func deliver(
        _ receiver: inout LinkLXMFReceiver,
        _ bytes: Data,
        link: Data? = nil,
        key: Data? = nil,
        at time: Date? = nil
    ) throws -> LinkLXMFDelivery {
        let result = receiver.receive(plaintext: bytes, linkID: link ?? linkID, linkIdentityPublicKey: key, at: time ?? start)
        return try result.get()
    }

    @Test("A tampered message is invalid with the link identity, at once and after a late identification")
    func tampered() throws {
        var receiver = LinkLXMFReceiver(destinationHash: us.destinationHash(for: .lxmfDelivery))
        var bytes = try packed("original")
        bytes[bytes.count - 3] ^= 0x01
        let atOnce = try deliver(&receiver, bytes, key: sender.publicKey)
        #expect(atOnce.signature == .invalid)
        #expect(atOnce.signatureKeySource == .linkIdentity)
        #expect(!atOnce.isPendingVerification)

        var late = LinkLXMFReceiver(destinationHash: us.destinationHash(for: .lxmfDelivery))
        #expect(try deliver(&late, bytes).signature == .sourceUnknown)
        let updates = late.linkIdentified(linkID: linkID, publicKey: sender.publicKey)
        #expect(updates.map(\.signature) == [.invalid])
        #expect(updates.map(\.keySource) == [.linkIdentity])
    }

    @Test("A key that is not the source's never makes a signature valid")
    func wrongKey() throws {
        var receiver = LinkLXMFReceiver(destinationHash: us.destinationHash(for: .lxmfDelivery))
        let bytes = try packed("hello")
        let stranger = Identity()
        let delivery = try deliver(&receiver, bytes, key: stranger.publicKey)
        #expect(delivery.signature == .sourceUnknown)
        #expect(receiver.linkIdentified(linkID: linkID, publicKey: stranger.publicKey).isEmpty)
        #expect(receiver.pendingMessageHashes.count == 1)
        #expect(try LXMFMessage.unpack(bytes).signatureStatus(senderPublicKey: stranger.publicKey) == .invalid)
        // Malformed keys are ignored, never trusted.
        #expect(receiver.linkIdentified(linkID: linkID, publicKey: Data(repeating: 1, count: 10)).isEmpty)
        #expect(try deliver(&receiver, try packed("again"), key: Data([1, 2, 3])).signature == .sourceUnknown)
    }

    @Test("An identification resolves only the waiting messages of its own link")
    func otherLink() throws {
        var receiver = LinkLXMFReceiver(destinationHash: us.destinationHash(for: .lxmfDelivery))
        let here = try deliver(&receiver, try packed("here"))
        let there = try deliver(&receiver, try packed("there"), link: otherLinkID)
        let updates = receiver.linkIdentified(linkID: linkID, publicKey: sender.publicKey)
        #expect(updates.map(\.messageHash) == [here.message.hash])
        #expect(updates.map(\.signature) == [.valid])
        #expect(receiver.pendingMessageHashes == [there.message.hash])
    }

    @Test("A later announce of the sender resolves the waiting messages")
    func laterAnnounce() throws {
        var receiver = LinkLXMFReceiver(destinationHash: us.destinationHash(for: .lxmfDelivery))
        let first = try deliver(&receiver, try packed("one"))
        let second = try deliver(&receiver, try packed("two"), link: otherLinkID)
        #expect(first.isPendingVerification && second.isPendingVerification)

        // An announce of somebody else resolves nothing.
        let unrelated = receiver.remember(try announce(of: Identity(), name: "Other"), at: start.addingTimeInterval(5))
        #expect(unrelated.remembered)
        #expect(unrelated.updates.isEmpty)

        let result = receiver.remember(try announce(of: sender, name: "Alice"), at: start.addingTimeInterval(10))
        #expect(result.remembered)
        #expect(result.updates.map(\.messageHash) == [first.message.hash, second.message.hash])
        #expect(result.updates.allSatisfy { $0.signature == .valid && $0.keySource == .announce && $0.senderDisplayName == "Alice" })
        #expect(receiver.pendingMessageHashes.isEmpty)

        // After the announce, messages are checked with it at once.
        let third = try deliver(&receiver, try packed("three"))
        #expect(third.signature == .valid)
        #expect(third.signatureKeySource == .announce)
    }

    @Test("An announce without a valid destination stamp is not remembered and resolves nothing")
    func unstampedAnnounceIgnored() throws {
        var receiver = LinkLXMFReceiver(destinationHash: us.destinationHash(for: .lxmfDelivery))
        let waiting = try deliver(&receiver, try packed("one"))
        #expect(waiting.isPendingVerification)

        let free = receiver.remember(try announce(of: sender, name: "Alice", stamped: false), at: start.addingTimeInterval(5))
        #expect(!free.remembered)
        #expect(free.updates.isEmpty)
        #expect(receiver.directory.entry(for: sender.destinationHash(for: .lxmfDelivery)) == nil)
        #expect(receiver.pendingMessageHashes == [waiting.message.hash])

        let stamped = receiver.remember(try announce(of: sender, name: "Alice"), at: start.addingTimeInterval(6))
        #expect(stamped.remembered)
        #expect(stamped.updates.map(\.messageHash) == [waiting.message.hash])
    }

    @Test("A duplicate is not added to the waiting messages twice")
    func duplicate() throws {
        var receiver = LinkLXMFReceiver(destinationHash: us.destinationHash(for: .lxmfDelivery))
        let bytes = try packed("once")
        #expect(try deliver(&receiver, bytes).isPendingVerification)
        let again = try deliver(&receiver, bytes)
        #expect(again.isDuplicate)
        #expect(!again.isPendingVerification)
        #expect(receiver.pendingMessageHashes.count == 1)
    }

    @Test("The waiting messages are bounded in number and in age")
    func bounded() throws {
        var receiver = LinkLXMFReceiver(destinationHash: us.destinationHash(for: .lxmfDelivery))
        var hashes: [Data] = []
        let total = LinkLXMFReceiver.pendingCapacity + 10
        for index in 0 ..< total {
            let delivery = try deliver(&receiver, try packed("message \(index)"), at: start.addingTimeInterval(Double(index)))
            hashes.append(delivery.message.hash)
        }
        #expect(receiver.pendingMessageHashes == Array(hashes.suffix(LinkLXMFReceiver.pendingCapacity)))

        // Nothing expires before the lifetime.
        #expect(receiver.expirePending(at: start.addingTimeInterval(LinkLXMFReceiver.pendingLifetime)).isEmpty)
        // The oldest kept messages expire first.
        let later = start.addingTimeInterval(LinkLXMFReceiver.pendingLifetime + 15)
        let expired = receiver.expirePending(at: later)
        #expect(expired == Array(hashes[10 ..< 15]))
        #expect(receiver.pendingMessageHashes == Array(hashes[15...]))
        // Expired messages are not resolved by a late key.
        let updates = receiver.linkIdentified(linkID: linkID, publicKey: sender.publicKey, at: later.addingTimeInterval(1000))
        #expect(updates.isEmpty)
        #expect(receiver.pendingMessageHashes.isEmpty)
    }

    @Test("The waiting messages are bounded in bytes, and one above the size limit never waits")
    func boundedInBytes() throws {
        var receiver = LinkLXMFReceiver(destinationHash: us.destinationHash(for: .lxmfDelivery))
        receiver.maximumPendingSize = 2_000_000
        let big = String(repeating: "x", count: 1_500_000)
        var hashes: [Data] = []
        for index in 0 ..< 20 {
            hashes.append(try deliver(&receiver, try packed("\(index)" + big), at: start.addingTimeInterval(Double(index))).message.hash)
        }
        #expect(receiver.pendingByteCount <= LinkLXMFReceiver.pendingByteCapacity)
        #expect(receiver.pendingMessageHashes == Array(hashes.suffix(19)))

        receiver.maximumPendingSize = 1000
        let large = try deliver(&receiver, try packed(String(repeating: "y", count: 2000)), at: start.addingTimeInterval(20))
        #expect(!large.isPendingVerification)
        #expect(large.signature == .sourceUnknown)
    }

    @Test("A saved waiting message is restored once, checked like a received one, and a later key verifies it")
    func restoreSaved() throws {
        var first = LinkLXMFReceiver(destinationHash: us.destinationHash(for: .lxmfDelivery))
        let bytes = try packed("saved")
        _ = try deliver(&first, bytes, at: start)
        let saved = try #require(first.pendingMessages.first)
        #expect(saved.packed == bytes)

        var second = LinkLXMFReceiver(destinationHash: us.destinationHash(for: .lxmfDelivery))
        let restored = second.restorePending(saved, at: start.addingTimeInterval(86_400))
        #expect(restored?.isPendingVerification == true)
        let again = second.restorePending(saved, at: start.addingTimeInterval(86_400))
        #expect(again == nil, "already waiting")
        // Mismatched or expired saved messages are refused.
        var otherHash = LinkLXMFPendingMessage(
            messageHash: Data(repeating: 1, count: 32), sourceHash: saved.sourceHash, packed: saved.packed,
            linkID: saved.linkID, receivedAt: saved.receivedAt
        )
        var third = LinkLXMFReceiver(destinationHash: us.destinationHash(for: .lxmfDelivery))
        let mismatched = third.restorePending(otherHash, at: start)
        #expect(mismatched == nil)
        otherHash = LinkLXMFPendingMessage(
            messageHash: saved.messageHash, sourceHash: saved.sourceHash, packed: saved.packed,
            linkID: saved.linkID, receivedAt: start.addingTimeInterval(-LinkLXMFReceiver.pendingLifetime - 1)
        )
        let expired = third.restorePending(otherHash, at: start)
        #expect(expired == nil)
        var notOurs = LinkLXMFReceiver(destinationHash: Data(repeating: 7, count: 16))
        let foreign = notOurs.restorePending(saved, at: start)
        #expect(foreign == nil)

        let updates = second.linkIdentified(linkID: linkID, publicKey: sender.publicKey, at: start.addingTimeInterval(86_401))
        #expect(updates.map(\.signature) == [.valid])
        #expect(second.pendingMessageHashes.isEmpty)
        let leftover = second.removePending { _ in true }
        #expect(leftover.isEmpty)
    }

    @Test("LXMF fields are printed compactly")
    func compactFields() {
        let fields = MsgPackValue.map([
            MsgPackPair(key: .uint(12), value: .array([.double(1_798_715_625.39), .binary(Data(repeating: 0, count: 16))])),
            MsgPackPair(key: .int(-1), value: .string("hi\u{07}")),
        ])
        #expect(fields.compactDescription == "{12: [1798715625.39, <16 bytes>], -1: \"hi?\"}")
        #expect(MsgPackValue.map([]).compactDescription == "{}")
        #expect(MsgPackValue.double(2).compactDescription == "2.0")
        let long = MsgPackValue.array((0 ..< 20).map { .int(Int64($0)) })
        #expect(long.compactDescription == "[0, 1, 2, 3, 4, 5, 6, 7, … 12 more]")
        var deep = MsgPackValue.null
        for _ in 0 ..< 10 {
            deep = .array([deep])
        }
        #expect(deep.compactDescription == "[[[[[…]]]]]")
        #expect(MsgPackValue.string(String(repeating: "a", count: 50)).compactDescription == "\"" + String(repeating: "a", count: 40) + "…\"")
    }
}

@Suite("Announce schedule")
struct AnnounceScheduleTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("Intervals below the minimum are refused; 0 means once")
    func validation() throws {
        #expect(try AnnounceSchedule.validated(interval: 0) == nil)
        #expect(try AnnounceSchedule.validated(interval: 600) == 600)
        #expect(try AnnounceSchedule.validated(interval: 900) == 900)
        for bad in [-1, 1, 599.9, .infinity, .nan] as [Double] {
            #expect(throws: AnnounceSchedule.IntervalError.self) {
                _ = try AnnounceSchedule.validated(interval: bad)
            }
        }
        #expect(AnnounceSchedule.defaultInterval >= AnnounceSchedule.minimumInterval)
    }

    @Test("The first announce comes after the delay, then one every interval")
    func periodic() {
        var schedule = AnnounceSchedule(interval: 900, start: start, initialDelay: 2)
        #expect(schedule.takeDue(at: start) == nil)
        #expect(schedule.takeDue(at: start.addingTimeInterval(1.9)) == nil)
        #expect(schedule.takeDue(at: start.addingTimeInterval(2.5)) == .initial)
        #expect(schedule.takeDue(at: start.addingTimeInterval(3)) == nil)
        #expect(schedule.nextDue == start.addingTimeInterval(902))
        #expect(schedule.takeDue(at: start.addingTimeInterval(901)) == nil)
        #expect(schedule.takeDue(at: start.addingTimeInterval(902.4)) == .periodic(1))
        #expect(schedule.takeDue(at: start.addingTimeInterval(1802.3)) == .periodic(2))
        #expect(schedule.periodicCount == 2)
    }

    @Test("After a clock jump only one announce is due, and the next one is a full interval later")
    func noBurst() {
        var schedule = AnnounceSchedule(interval: 900, start: start, initialDelay: 2)
        #expect(schedule.takeDue(at: start.addingTimeInterval(2)) == .initial)
        let late = start.addingTimeInterval(10_000)
        #expect(schedule.takeDue(at: late) == .periodic(1))
        #expect(schedule.takeDue(at: late) == nil)
        #expect(schedule.nextDue == late.addingTimeInterval(900))
    }

    @Test("After the clock was set back, the next announce comes at most one interval later")
    func clockSetBack() {
        var schedule = AnnounceSchedule(interval: 900, start: start, initialDelay: 2)
        #expect(schedule.takeDue(at: start.addingTimeInterval(2)) == .initial)
        let early = start.addingTimeInterval(-3600)
        #expect(schedule.takeDue(at: early) == nil)
        #expect(schedule.nextDue == early.addingTimeInterval(900))
        #expect(schedule.takeDue(at: early.addingTimeInterval(900)) == .periodic(1))
    }

    @Test("With no interval the announce is sent once")
    func once() {
        var schedule = AnnounceSchedule(interval: nil, start: start, initialDelay: 2)
        #expect(schedule.takeDue(at: start.addingTimeInterval(2)) == .initial)
        #expect(schedule.nextDue == nil)
        #expect(schedule.takeDue(at: start.addingTimeInterval(100_000)) == nil)
    }

    @Test("The default interval stays within the grace of a reference node for the first hour")
    func rateLimit() {
        // A reference node blocks rebroadcasts after more than `referenceRateGrace`
        // announces closer together than `referenceRateTarget`.
        let perTarget = Int(AnnounceSchedule.referenceRateTarget / AnnounceSchedule.defaultInterval)
        #expect(perTarget <= AnnounceSchedule.referenceRateGrace)
        #expect(AnnounceSchedule.minimumInterval * Double(AnnounceSchedule.referenceRateGrace + 1) >= AnnounceSchedule.referenceRateTarget)
    }
}
