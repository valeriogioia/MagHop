// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit
import Testing
@testable import MessengerCore

@Suite("Limits of messages with a video")
struct VideoLimitTests {
    @Test("A file counted without its bytes adds exactly what the packed message adds", arguments: [
        0, 1, 254, 255, 256, 257, 65_534, 65_535, 65_536, 65_537, 300_000,
    ])
    func unloadedFiles(size: Int) throws {
        let small = LXMFAttachmentFields(files: [.init(name: "Trail notes.txt", data: Data(count: 2_400))])
        let sender = Identity()
        for (name, before) in [("Lake trail.mov", small), (String(repeating: "é", count: 40) + ".mp4", LXMFAttachmentFields())] {
            var loaded = before
            loaded.files.append(.init(name: name, data: Data(repeating: 0xA5, count: size)))
            let message = LXMFMessage(
                destinationHash: Identity().destinationHash(for: .lxmfDelivery), sourceHash: sender.destinationHash(for: .lxmfDelivery),
                timestamp: 1_796_900_000.123, content: "The bridge is open again.", attachments: loaded
            )
            let counted = MessageSizing.packedLength(
                content: "The bridge is open again.", attachments: before, unloadedFiles: [.init(name: name, size: size)]
            )
            #expect(counted == (try message.pack(signer: sender).bytes.count))
        }
    }

    @Test("The size of a photo, files and a voice note is that of the packed message", arguments: [0, 1, 255, 256, 65_535, 65_536, 3_000_000])
    func everyAttachment(size: Int) throws {
        let data = Data(repeating: 0xA5, count: size)
        let sender = Identity()
        for fields in [
            LXMFAttachmentFields(image: .init(format: "jpg", data: data)),
            LXMFAttachmentFields(files: [.init(name: "Trail notes.txt", data: data), .init(name: "b", data: Data(count: 300))]),
            LXMFAttachmentFields(audio: .init(mode: LXMFAudioMode.opusOgg, data: data)),
            LXMFAttachmentFields(image: .init(format: "webp", data: data), files: [.init(name: "é.txt", data: data)], audio: .init(mode: 16, data: data)),
        ] {
            let message = LXMFMessage(
                destinationHash: Identity().destinationHash(for: .lxmfDelivery), sourceHash: sender.destinationHash(for: .lxmfDelivery),
                timestamp: 1_796_900_000.123, content: "The bridge is open again.", attachments: fields
            )
            #expect(MessageSizing.packedLength(content: "The bridge is open again.", attachments: fields) == (try message.pack(signer: sender).bytes.count))
        }
    }

    @Test("Sixteen files and more need a longer list header, which is counted")
    func manyFiles() {
        for count in [14, 15, 16, 17] {
            let files = (0 ..< count).map { LXMFAttachmentFields.File(name: "\($0).txt", data: Data(count: 10)) }
            let loaded = LXMFAttachmentFields(files: files + [.init(name: "a.mov", data: Data(count: 70_000))])
            #expect(MessageSizing.packedLength(content: "", attachments: .init(files: files), unloadedFiles: [.init(name: "a.mov", size: 70_000)])
                == MessageSizing.packedLength(content: "", attachments: loaded))
        }
        #expect(MessageSizing.packedLength(content: "", attachments: .init(), unloadedFiles: [.init(name: "a.mov", size: .max)]) == .max)
    }

    @Test("At 25,000,000 bytes a message goes; one byte more does not, and the text names what helps")
    func sendLimit() {
        let fits = AttachmentLimitDecision(total: 25_000_000, smallTotal: nil, relay: nil, videoQuality: .medium)
        #expect(!fits.exceedsSendLimit)
        let medium = AttachmentLimitDecision(total: 25_000_001, smallTotal: nil, relay: nil, videoQuality: .medium)
        #expect(medium.exceedsSendLimit && !medium.needsDirectConfirmation)
        #expect(medium.noticeTitle == "Message too large")
        #expect(medium.noticeDetail == "Choose Small, shorten the video or remove a file to stay within 25 MB.")
        let small = AttachmentLimitDecision(total: 26_600_000, smallTotal: nil, relay: nil, videoQuality: .small)
        #expect(small.noticeDetail == "Shorten the video or remove a file to stay within 25 MB.")
    }

    @Test("The notice and the question are one decision; a relay that takes the video needs neither")
    func relayLimit() {
        let relay = RelaySelection(destination: Data(count: 16), name: nil, hops: 1, transferLimit: 256, syncLimit: 10_240)
        let both = AttachmentLimitDecision(total: 3_800_000, smallTotal: nil, relay: relay, videoQuality: .small)
        #expect(both.needsDirectConfirmation)
        #expect(both.noticeTitle == "Over the 256 KB relay limit")
        #expect(both.noticeDetail == "Send directly when a link is available.")
        #expect(both.confirmationText() == "3.8 MB is over the 256 KB relay limit. This message will wait for a direct link.")
        let short = AttachmentLimitDecision(total: 800_000, smallTotal: nil, relay: relay, videoQuality: .small)
        #expect(short.noticeDetail == "Send directly when a link is available.")
        // A relay that takes it: nothing to decide, so no notice and no question.
        let large = RelaySelection(destination: Data(count: 16), name: nil, hops: 1, transferLimit: 5_000, syncLimit: 10_240)
        let stored = AttachmentLimitDecision(total: 3_800_000, smallTotal: nil, relay: large, videoQuality: .small)
        #expect(!stored.needsDirectConfirmation && stored.fitsRelay && !stored.showsNotice)
        // Without a relay there is no limit to name.
        let none = AttachmentLimitDecision(total: 3_800_000, smallTotal: nil, relay: nil, videoQuality: .original)
        #expect(none.showsNotice && none.noticeTitle == "Large message")
        #expect(none.confirmationText() == "3.8 MB total. This message will wait for a direct link.")
    }
}
