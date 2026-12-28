// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CoreGraphics
import Foundation
import ImageIO
@testable import MessengerCore
import RNSKit
import Testing
import UniformTypeIdentifiers

/// Test images and voice notes.
enum AttachmentSamples {
    /// A JPEG of `width` by `height` pixels with a gradient and noise, so that it compresses
    /// like a photo.
    static func jpeg(width: Int = 2000, height: Int = 1500, quality: Double = 0.92) -> Data {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        var generator = SeededGenerator(seed: 7)
        for row in stride(from: 0, to: height, by: 10) {
            for column in stride(from: 0, to: width, by: 10) {
                let red = CGFloat(column) / CGFloat(width)
                let green = CGFloat(row) / CGFloat(height)
                let blue = CGFloat(UInt8.random(in: 0 ... 255, using: &generator)) / 255
                context.setFillColor(red: red, green: green, blue: blue, alpha: 1)
                context.fill(CGRect(x: column, y: row, width: 10, height: 10))
            }
        }
        let image = context.makeImage()!
        let output = NSMutableData()
        let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        CGImageDestinationFinalize(destination)
        return output as Data
    }

    /// An Ogg Opus voice note of `packets` 20 ms packets of fake Opus data.
    static func voiceNote(packets: Int = 300) -> Data {
        OggOpusStream.write(packets: (0 ..< packets).map { index in
            (Data(repeating: UInt8(index % 251), count: 40 + index % 30), 960)
        })
    }
}

/// A reproducible random number generator (SplitMix64).
struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}

@Suite("Attachment sizes and limits")
struct AttachmentLimitTests {
    @Test("Sizes read as the boards show them")
    func sizeText() {
        #expect(AttachmentSizeText.item(2_400) == "2.4 KB")
        #expect(AttachmentSizeText.item(38_000) == "38 KB")
        #expect(AttachmentSizeText.item(92_300) == "92 KB")
        #expect(AttachmentSizeText.item(1_200_000) == "1.2 MB")
        #expect(AttachmentSizeText.item(1_000_000) == "1 MB")
        #expect(AttachmentSizeText.item(512) == "512 B")
        #expect(AttachmentSizeText.amount(92_300) == "92.3 KB")
        #expect(AttachmentSizeText.amount(132_800) == "132.8 KB")
        #expect(AttachmentSizeText.amount(12_000) == "12 KB")
        #expect(AttachmentSizeText.amount(1_234_567) == "1.2 MB")
        #expect(AttachmentSizeText.limit(kilobytes: 256) == "256 KB")
        #expect(AttachmentSizeText.limit(kilobytes: 1000) == "1 MB")
    }

    @Test("The total is the exact packed length of the message with every field")
    func exactTotal() throws {
        var draft = AttachmentDraft()
        draft.addFile(name: "Trail notes.txt", data: Data(repeating: 0x41, count: 2_400))
        draft.setVoice(VoiceNoteDraft(data: AttachmentSamples.voiceNote(), duration: 6))
        let caption = "Here’s the route."
        let sender = Identity()
        let message = LXMFMessage(
            destinationHash: Identity().destinationHash(for: .lxmfDelivery), sourceHash: sender.destinationHash(for: .lxmfDelivery),
            timestamp: 1_796_900_000.123, content: caption, attachments: draft.fields()
        )
        let packed = try message.pack(signer: sender)
        #expect(draft.total(caption: caption) == packed.bytes.count)
        // The caption counts too.
        #expect(draft.total(caption: caption + "!") == packed.bytes.count + 1)
    }

    @Test("A relay limit is compared with the exact deposit length, one byte either side")
    func relayLimitEdge() {
        let relay = RelaySelection(destination: Data(count: 16), name: "North Ridge", hops: 1, transferLimit: 256, syncLimit: 10_240)
        // The largest packed length whose deposit fits 256 KB with the node's 16-byte overhead.
        var fitting = 200_000
        while relay.accepts(depositLength: MessageSizing.depositLength(packedLength: fitting + 1)) {
            fitting += 1
        }
        #expect(MessageSizing.depositLength(packedLength: fitting) + 16 <= 256_000)
        #expect(MessageSizing.depositLength(packedLength: fitting + 1) + 16 > 256_000)
        let fits = AttachmentLimitDecision(total: fitting, smallTotal: nil, relay: relay)
        #expect(!fits.exceedsRelayLimit)
        #expect(!fits.needsDirectConfirmation)
        #expect(!fits.showsNotice)
        let over = AttachmentLimitDecision(total: fitting + 1, smallTotal: 90_000, relay: relay)
        #expect(over.exceedsRelayLimit)
        #expect(over.smallFitsRelay)
        #expect(over.needsDirectConfirmation)
        #expect(over.noticeTitle == "Over the 256 KB relay limit")
        #expect(over.noticeDetail == "Send directly when a link is available.")
        let noSmall = AttachmentLimitDecision(total: 300_000, smallTotal: 280_000, relay: relay)
        #expect(noSmall.exceedsRelayLimit && !noSmall.smallFitsRelay)
        // Unknown limits do not block.
        let unknown = RelaySelection(destination: Data(count: 16), name: nil, hops: 1)
        #expect(!AttachmentLimitDecision(total: 900_000, smallTotal: nil, relay: unknown).exceedsRelayLimit)
    }

    @Test("Above 1 MB the recipient may refuse: a warning and a confirmation; above the send limit nothing goes")
    func directLimit() {
        let atLimit = AttachmentLimitDecision(total: 1_000_000, smallTotal: nil, relay: nil)
        #expect(!atLimit.exceedsTypicalDirectLimit && !atLimit.needsDirectConfirmation)
        let over = AttachmentLimitDecision(total: 1_000_001, smallTotal: nil, relay: nil)
        #expect(over.exceedsTypicalDirectLimit && over.needsDirectConfirmation)
        #expect(over.noticeTitle == "Over 1 MB")
        let relay = RelaySelection(destination: Data(count: 16), name: nil, hops: 1, transferLimit: 256, syncLimit: 10_240)
        let both = AttachmentLimitDecision(total: 1_200_000, smallTotal: nil, relay: relay)
        #expect(both.confirmationText() == "1.2 MB total. Messages over 1 MB may be refused with default settings."
            + " This exceeds the 256 KB relay limit. We’ll wait up to 24 hours for a direct link.")
        #expect(both.noticeDetail == "Over 1 MB. The recipient’s default settings may block this message. Send directly when a link is available.")
        #expect(!AttachmentLimitDecision(total: 25_000_000, smallTotal: nil, relay: nil).exceedsSendLimit)
        let huge = AttachmentLimitDecision(total: 25_000_001, smallTotal: nil, relay: nil)
        #expect(huge.exceedsSendLimit && !huge.needsDirectConfirmation)
        #expect(huge.noticeTitle == "Too large to send")
        #expect(huge.noticeDetail == "Messages can be up to 25 MB. Remove an item or send files in separate messages.")
    }

    @Test("Above 1 MB, a message the relay takes needs no confirmation and keeps the relay; the warning stays")
    func largeMessageOnRelay() {
        let relay = RelaySelection(destination: Data(count: 16), name: nil, hops: 1, transferLimit: 25_000, syncLimit: 26_000)
        let fits = AttachmentLimitDecision(total: 20_000_000, smallTotal: nil, relay: relay)
        #expect(fits.fitsRelay && fits.exceedsTypicalDirectLimit)
        #expect(!fits.needsDirectConfirmation && fits.showsNotice)
        #expect(fits.noticeTitle == "Over 1 MB")
        #expect(fits.noticeDetail == "Over 1 MB. The recipient’s default settings may block this message.")
        // The envelope takes the largest message over the relay's limit: it goes directly.
        let over = AttachmentLimitDecision(total: 25_000_000, smallTotal: nil, relay: relay)
        #expect(!over.fitsRelay && over.exceedsRelayLimit && over.needsDirectConfirmation)
        #expect(over.noticeTitle == "Over the 25 MB relay limit")
        // A relay whose limit is unknown promises nothing.
        let unknown = RelaySelection(destination: Data(count: 16), name: nil, hops: 1)
        #expect(AttachmentLimitDecision(total: 1_000_001, smallTotal: nil, relay: unknown).needsDirectConfirmation)
    }
}

@Suite("Attachment drafts")
struct AttachmentDraftTests {
    @Test("A photo defaults to Small; Medium and Original recalculate the size and the total")
    func photoQualities() throws {
        let source = AttachmentSamples.jpeg()
        var draft = AttachmentDraft()
        #expect(draft.photoReplacement == .none)
        try draft.setPhoto(source, name: "Lake cabin.heic")
        let photo = try #require(draft.photo)
        #expect(photo.quality == .small)
        #expect(photo.displayName == "Lake cabin.jpg")
        let small = try #require(draft.photoSize(at: .small))
        let totalSmall = draft.total(caption: "This is the cabin by the lake.")
        try draft.setPhotoQuality(.medium)
        let medium = try #require(draft.photoSize(at: .medium))
        #expect(medium > small)
        #expect(draft.total(caption: "This is the cabin by the lake.") - totalSmall == medium - small)
        try draft.setPhotoQuality(.original)
        #expect(draft.fields().image?.data == source)
        #expect(draft.photoSize(at: .original) == source.count)
        // Small and Medium are at most their pixel size on the long side.
        let smallData = try #require(draft.photo?.encodings[.small]?.data)
        let size = try #require(PhotoEncoder.validate(smallData))
        #expect(max(size.width, size.height) <= 640)
        // A second photo replaces the first after a confirmation.
        #expect(draft.photoReplacement == .photo)
        #expect(draft.countText == "1 attachment")
    }

    @Test("Removing one item leaves the rest; a voice note asks before it replaces another")
    func removeAndReplace() throws {
        var draft = AttachmentDraft()
        try draft.setPhoto(AttachmentSamples.jpeg(width: 400, height: 300), name: nil)
        draft.addFile(name: "Trail notes.txt", data: Data("notes".utf8))
        draft.addFile(name: "../North ridge.gpx", data: Data("gpx".utf8))
        #expect(draft.files.map(\.name) == ["Trail notes.txt", "_North ridge.gpx"])
        #expect(draft.countText == "3 attachments")
        draft.removeFile(id: draft.files[0].id)
        #expect(draft.files.map(\.name) == ["_North ridge.gpx"])
        #expect(draft.photo != nil)
        #expect(draft.voiceReplacement == .none)
        draft.setVoice(VoiceNoteDraft(data: Data([1]), duration: 1))
        #expect(draft.voiceReplacement == .voiceNote)
        draft.removePhoto()
        #expect(draft.count == 2)
        #expect(throws: PhotoEncoder.EncodeError.unreadable) { try draft.setPhoto(Data("not an image".utf8), name: nil) }
        #expect(draft.count == 2)
    }

    @Test("After a send only what was sent leaves the draft, also with another photo quality by then")
    func removeSent() throws {
        var draft = AttachmentDraft()
        try draft.setPhoto(AttachmentSamples.jpeg(width: 400, height: 300), name: nil)
        draft.addFile(name: "Trail notes.txt", data: Data("notes".utf8))
        draft.setVoice(VoiceNoteDraft(data: Data([1]), duration: 1))
        let sent = draft

        // Nothing changed: the draft is empty.
        var unchanged = draft
        unchanged.removeSent(sent)
        #expect(unchanged.isEmpty)

        // The quality encoding ended and a file with the same name was added during the send.
        try draft.setPhotoQuality(.medium)
        draft.addFile(name: "Trail notes.txt", data: Data("notes".utf8))
        let added = draft.files[1].id
        draft.removeSent(sent)
        #expect(draft.photo == nil)
        #expect(draft.voice == nil)
        #expect(draft.files.map(\.id) == [added])

        // Another photo and voice note chosen during the send stay.
        var replaced = sent
        try replaced.setPhoto(AttachmentSamples.jpeg(width: 300, height: 200), name: nil)
        replaced.setVoice(VoiceNoteDraft(data: Data([2]), duration: 1))
        replaced.removeSent(sent)
        #expect(replaced.photo != nil)
        #expect(replaced.voice?.data == Data([2]))
        #expect(replaced.files.isEmpty)
    }

    @Test("A photo encoded at another quality keeps what changed in the draft meanwhile")
    func takeEncodedQuality() async throws {
        var draft = AttachmentDraft()
        draft.choosePhoto(AttachmentSamples.jpeg(width: 400, height: 300), name: nil, quality: .medium, removingMetadata: false)
        #expect(!draft.isReady && draft.needsPhotoWork(removed: false))
        let source = draft
        let encoded = try await source.settingPhotoMetadata(removed: false)
        // Small comes with it, which the screens offer beside a larger one.
        #expect(encoded.photo.map { Set($0.encodings.keys) } == [.small, .medium])
        draft.addFile(name: "Trail notes.txt", data: Data("notes".utf8))
        draft.selectPhotoQuality(.original)
        draft.takePhotoMetadata(from: encoded, madeFrom: source)
        #expect(draft.photo?.quality == .original && draft.files.count == 1)
        // The choice made meanwhile is still to be encoded; the earlier one is there.
        #expect(!draft.isReady)
        draft.selectPhotoQuality(.medium)
        #expect(draft.isReady && !draft.needsPhotoWork(removed: false))
        // A photo removed or sent meanwhile does not come back.
        draft.removePhoto()
        draft.takePhotoMetadata(from: encoded, madeFrom: source)
        #expect(draft.photo == nil)
    }
}

@Suite("Ogg Opus voice notes")
struct OggOpusTests {
    @Test("Packets written to Ogg read back with their duration")
    func roundTrip() throws {
        let packets = (0 ..< 320).map { index in (data: Data(repeating: UInt8(index % 200), count: 30 + index % 300), samples: 960) }
        let data = OggOpusStream.write(packets: packets, preSkip: 312)
        let stream = try OggOpusStream.read(data)
        #expect(stream.channels == 1)
        #expect(stream.preSkip == 312)
        #expect(stream.packets == packets.map(\.data))
        #expect(abs(stream.duration - 6.4) < 0.001)
        #expect(ReceivedAttachments.audioUsability(mode: LXMFAudioMode.opusOgg, data: data) == (.ready, stream.duration))
    }

    @Test("Damaged or foreign audio is refused without trapping")
    func damaged() throws {
        let data = AttachmentSamples.voiceNote()
        #expect(throws: OggOpusStream.ReadError.badChecksum) { try OggOpusStream.read(flipping(data, at: 60)) }
        #expect(throws: OggOpusStream.ReadError.malformedPage) { try OggOpusStream.read(Data(data.prefix(data.count - 5))) }
        #expect(throws: OggOpusStream.ReadError.malformedPage) { try OggOpusStream.read(Data("RIFF....WAVE".utf8)) }
        #expect(ReceivedAttachments.audioUsability(mode: LXMFAudioMode.codec2_1200, data: data).usability == .unsupportedAudio)
        #expect(ReceivedAttachments.audioUsability(mode: LXMFAudioMode.opusOgg, data: Data([1, 2, 3])).usability == .unsupportedAudio)
        var generator = SeededGenerator(seed: 3)
        for _ in 0 ..< 300 {
            var bytes = [UInt8](data)
            for _ in 0 ..< 3 {
                bytes[Int.random(in: 0 ..< bytes.count, using: &generator)] = UInt8.random(in: 0 ... 255, using: &generator)
            }
            _ = try? OggOpusStream.read(Data(bytes))
            _ = try? OggOpusStream.read(Data(bytes.prefix(Int.random(in: 0 ..< bytes.count, using: &generator))))
        }
    }

    /// The data with one byte changed.
    private func flipping(_ data: Data, at offset: Int) -> Data {
        var bytes = [UInt8](data)
        bytes[offset] ^= 0x40
        return Data(bytes)
    }
}

@Suite("Received attachments")
struct ReceivedAttachmentTests {
    @Test("Images are decoded before preview; damaged images and unsupported audio can only be saved")
    func validation() {
        let fields = LXMFAttachmentFields(
            image: .init(format: "jpg", data: Data(AttachmentSamples.jpeg(width: 300, height: 200).prefix(400))),
            files: [.init(name: "Trail notes.txt", data: Data("hi".utf8))],
            audio: .init(mode: LXMFAudioMode.codec2_1200, data: Data(repeating: 1, count: 96))
        )
        let records = ReceivedAttachments.records(for: fields)
        #expect(records.map(\.record.kind) == [.image, .file, .audio])
        #expect(records[0].record.usability == .unreadableImage)
        #expect(records[0].record.name == "Photo.jpg")
        #expect(records[1].record.usability == .ready)
        #expect(records[2].record.usability == .unsupportedAudio)
        #expect(records[2].record.name == "Voice note.c2")
        let good = ReceivedAttachments.records(for: LXMFAttachmentFields(
            image: .init(format: "jpg", data: AttachmentSamples.jpeg(width: 300, height: 200)),
            audio: .init(mode: LXMFAudioMode.opusOgg, data: AttachmentSamples.voiceNote())
        ))
        #expect(good.map(\.record.usability) == [.ready, .ready])
        #expect(abs((good[1].record.duration ?? 0) - 6) < 0.01)
    }
}

@MainActor
@Suite("Attachments in the app model", .serialized)
struct AttachmentModelTests {
    static let peer = Fixture.destination(0x21)
    static let own = Fixture.destination(0x11)

    /// A model with a recording engine on a fresh store.
    private func makeModel(_ directory: TemporaryDirectory) throws -> (MessengerModel, MockMessengerEngine, MessengerStore) {
        let store = try MessengerStore(directory: directory.url)
        var settings = store.settings
        settings.displayName = "Tester"
        settings.endpoint = NodeEndpoint(host: "192.0.2.10", port: 4242)
        store.updateSettings(settings)
        let engine = MockMessengerEngine(ownDestination: Self.own, maximumContentLength: 16_000)
        let model = MessengerModel(engine: engine, store: store)
        return (model, engine, store)
    }

    /// The attachment sends the engine was asked for.
    private func attachmentSends(_ engine: MockMessengerEngine) -> [(id: UUID, content: String, fields: LXMFAttachmentFields, directOnly: Bool)] {
        engine.calls.compactMap {
            if case .sendAttachments(let id, _, let content, let fields, let directOnly) = $0 { return (id, content, fields, directOnly) }
            return nil
        }
    }

    @Test("Above 1 MB, a message the relay takes is sent at once and may go to the relay")
    func largeMessageKeepsRelay() async throws {
        let directory = try TemporaryDirectory()
        let (model, engine, store) = try makeModel(directory)
        await model.launch()
        model.handle(.relay(RelaySelection(destination: Data(repeating: 9, count: 16), name: nil, hops: 1, transferLimit: 25_000, syncLimit: 26_000)))
        var draft = AttachmentDraft()
        draft.addFile(name: "Map tiles.bin", data: Data(repeating: 7, count: 1_100_000))
        #expect(await model.send("The map", attachments: draft, sendDirectly: false, to: Self.peer) == .sent)
        let sent = try #require(attachmentSends(engine).first)
        #expect(!sent.directOnly)
        #expect(store.outboundMessage(id: sent.id)?.sendsDirectly == nil)
    }

    @Test("Above the direct limit, sending waits for Send directly; the choice and the bytes are kept on retry")
    func sendDirectlyKeptOnRetry() async throws {
        let directory = try TemporaryDirectory()
        let (model, engine, store) = try makeModel(directory)
        await model.launch()
        var draft = AttachmentDraft()
        draft.addFile(name: "Map tiles.bin", data: Data(repeating: 7, count: 1_100_000))
        model.setAttachmentDraft(draft, for: Self.peer)
        let first = await model.send("The map", attachments: draft, sendDirectly: false, to: Self.peer)
        guard case .needsDirectConfirmation(let decision) = first else {
            Issue.record("expected a confirmation, got \(first)")
            return
        }
        #expect(decision.exceedsTypicalDirectLimit)
        #expect(attachmentSends(engine).isEmpty)
        #expect(model.attachmentDraft(for: Self.peer) == draft)

        #expect(await model.send("The map", attachments: draft, sendDirectly: true, to: Self.peer) == .sent)
        #expect(model.attachmentDraft(for: Self.peer).isEmpty)
        let sent = try #require(attachmentSends(engine).first)
        #expect(sent.directOnly)
        #expect(sent.content == "The map")
        #expect(sent.fields == draft.fields())
        let stored = try #require(store.outboundMessage(id: sent.id))
        #expect(stored.sendsDirectly == true)
        #expect(stored.encodedSize == decision.total)
        #expect(stored.attachments?.map(\.name) == ["Map tiles.bin"])
        #expect(stored.attachments?.first?.size == 1_100_000)

        // The window ends; Try again sends the same bytes, still directly only.
        model.handle(.outbound(id: sent.id, status: .failed(reason: "Transfer timed out after 24 hours")))
        #expect(await model.retry(messageID: sent.id))
        let retried = try #require(attachmentSends(engine).last)
        #expect(attachmentSends(engine).count == 2)
        #expect(retried.id == sent.id && retried.directOnly && retried.fields == sent.fields)

        // A message refused for its size is not sent again unchanged; Edit message restores it.
        model.handle(.outbound(id: sent.id, status: .failed(reason: OutboundStatus.tooLargeReason)))
        let refused = try #require(store.outboundMessage(id: sent.id))
        #expect(!model.canResendAttachments(of: refused))
        #expect(await model.retry(messageID: sent.id) == false)
        #expect(model.editMessage(messageID: sent.id))
        #expect(model.attachmentDraft(for: Self.peer).files.map(\.data) == [Data(repeating: 7, count: 1_100_000)])
        #expect(model.draft(for: Self.peer) == "The map")
    }

    @Test("Received attachments are checked and kept privately; removing them keeps the caption")
    func receiveAndRemove() throws {
        let directory = try TemporaryDirectory()
        let (model, _, store) = try makeModel(directory)
        let image = AttachmentSamples.jpeg(width: 640, height: 480)
        let inbound = InboundMessage(
            messageHash: Fixture.hash(0x31), source: Self.peer, sentAt: Date(), receivedAt: Date(), title: "",
            content: "Here’s everything for tomorrow.", signature: .valid, route: .direct,
            attachments: LXMFAttachmentFields(
                image: .init(format: "jpg", data: image), files: [.init(name: "Trail notes.txt", data: Data("notes".utf8))]
            )
        )
        model.handle(.received(inbound))
        model.handle(.received(inbound))
        let messages = model.messages(with: Self.peer)
        #expect(messages.count == 1)
        let message = try #require(messages.first)
        let records = try #require(message.attachments)
        #expect(records.map(\.kind) == [.image, .file])
        #expect(records.allSatisfy { $0.usability == .ready && !$0.isRemoved })
        #expect(model.attachmentData(records[0], of: message) == image)
        #expect(message.encodedSize == MessageSizing.packedLength(content: inbound.content, attachments: inbound.attachments))
        #expect(model.localAttachmentBytes(of: message) == image.count + 5)

        let freed = model.removeAttachments(messageID: message.id, peer: Self.peer)
        #expect(freed == image.count + 5)
        let after = try #require(model.messages(with: Self.peer).first)
        #expect(after.text == "Here’s everything for tomorrow.")
        #expect(after.attachments?.allSatisfy(\.isRemoved) == true)
        #expect(model.attachmentData(records[0], of: after) == nil)
        #expect(model.removeAttachments(messageID: message.id, peer: Self.peer) == nil)
        // The record survives a reload.
        try store.flush()
        let reopened = try MessengerStore(directory: directory.url)
        #expect(reopened.messages(with: Self.peer).first?.attachments?.allSatisfy(\.isRemoved) == true)
    }

    @Test("A message with only attachments is accepted; transfers of identified senders show and can be asked again")
    func transfers() throws {
        let directory = try TemporaryDirectory()
        let (model, _, _) = try makeModel(directory)
        let id = Data(repeating: 0xAB, count: 32)
        model.handle(.inboundTransfer(InboundTransfer(id: id, sender: nil, state: .refused(size: 1_200_000, limit: 1_000_000))))
        #expect(model.inboundTransfers.isEmpty)
        model.handle(.inboundTransfer(InboundTransfer(id: id, sender: Self.peer, state: .receiving(.init(completed: 0, total: 418_300)))))
        model.handle(.inboundTransfer(InboundTransfer(id: id, sender: Self.peer, state: .receiving(.init(completed: 138_000, total: 418_300)))))
        #expect(model.inboundTransfers[Self.peer]?.count == 1)
        model.handle(.inboundTransfer(InboundTransfer(id: id, sender: Self.peer, state: .interrupted)))
        #expect(model.inboundTransfers[Self.peer]?.first?.state == .interrupted)
        // One the sender stopped leaves the conversation at once.
        let stopped = Data(repeating: 0xAC, count: 32)
        model.handle(.inboundTransfer(InboundTransfer(id: stopped, sender: Self.peer, state: .receiving(.init(completed: 0, total: 418_300)))))
        #expect(model.inboundTransfers[Self.peer]?.count == 2)
        model.handle(.inboundTransfer(InboundTransfer(id: stopped, sender: Self.peer, state: .cancelled)))
        #expect(model.inboundTransfers[Self.peer]?.map(\.id) == [id])
        model.askToResend(id, from: Self.peer)
        #expect(model.inboundTransfers[Self.peer] == nil)
        #expect(model.draft(for: Self.peer) == MessengerModel.resendRequest(limit: "25 MB"))

        let outbound = UUID()
        model.handle(.outboundTransfer(id: outbound, .progress(.init(completed: 340_000, total: 1_200_000))))
        #expect(model.outboundTransfers[outbound] == .progress(.init(completed: 340_000, total: 1_200_000)))
        model.handle(.outboundTransfer(id: outbound, .interrupted))
        #expect(model.outboundTransfers[outbound] == .interrupted)
    }

    @Test("The transfer bar never contradicts the receipt: Sending while parts go out, no bar once sent")
    func transferAgreesWithReceipt() async throws {
        let directory = try TemporaryDirectory()
        let (model, engine, store) = try makeModel(directory)
        await model.launch()
        var draft = AttachmentDraft()
        draft.addFile(name: "Cabin.bin", data: Data(repeating: 7, count: 40_000))
        #expect(await model.send("The cabin", attachments: draft, sendDirectly: false, to: Self.peer) == .sent)
        let id = try #require(attachmentSends(engine).first?.id)
        let half = TransferProgress(completed: 20_000, total: 40_000)
        model.handle(.outboundTransfer(id: id, .progress(half)))
        var message = try #require(store.outboundMessage(id: id))
        #expect(model.visibleOutboundTransfer(for: message) == .progress(half))
        let sending = DeliveryReceipt(message: message, now: Date(), transfer: model.visibleOutboundTransfer(for: message))
        #expect(sending.kind == .sending)
        #expect(sending.text == "Sending")

        // Sent clears the bar, and a bar left over (for example a progress report the store
        // did not need) is never shown under Sent, Stored for delivery or Delivered.
        model.handle(.outbound(id: id, status: .sent(at: Date())))
        message = try #require(store.outboundMessage(id: id))
        #expect(model.outboundTransfers[id] == nil)
        #expect(model.visibleOutboundTransfer(for: message) == nil)
        model.handle(.outboundTransfer(id: id, .progress(half)))
        #expect(model.visibleOutboundTransfer(for: message) == nil)
        let sent = DeliveryReceipt(message: message, now: Date(), transfer: model.visibleOutboundTransfer(for: message))
        #expect(sent.kind == .sent)
        for state: DeliveryState in [.sent(at: Date()), .delivered(at: Date()), .storedForDelivery(at: Date()), .stopped] {
            #expect(OutboundTransferState.visible(.progress(half), delivery: state) == nil)
        }
        #expect(OutboundTransferState.visible(.progress(half), delivery: .queued) == .progress(half))
        #expect(OutboundTransferState.visible(.interrupted, delivery: .retrying(.unreachable)) == .interrupted)
    }
}

