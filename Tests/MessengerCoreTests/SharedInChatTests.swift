// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

/// Shared in chat: categories, order, months, search, exclusions, availability and the file
/// preview rule.
@MainActor
@Suite("Shared in chat")
struct SharedInChatTests {
    nonisolated static let now = Date(timeIntervalSince1970: 1_800_000_000)
    nonisolated static let maya = Fixture.destination(0x3A)

    /// A message `minutesAgo` before now, ordered by that time.
    static func message(
        _ text: String = "", minutesAgo: Double = 0, direction: StoredMessage.Direction = .inbound,
        signature: SignatureState? = .valid, attachments: [StoredAttachment]? = nil, reply: StoredReply? = nil
    ) -> StoredMessage {
        let date = now.addingTimeInterval(-minutesAgo * 60)
        var message = StoredMessage(
            peer: maya, direction: direction, text: text, date: date, signature: direction == .inbound ? signature : nil
        )
        message.attachments = attachments
        message.orderedAt = date
        message.reply = reply
        return message
    }

    static func photo(_ name: String = "Photo.jpg") -> StoredAttachment {
        StoredAttachment(kind: .image, name: name, size: 1000, format: "jpg")
    }

    static func file(_ name: String, size: Int = 10) -> StoredAttachment {
        StoredAttachment(kind: .file, name: name, size: size)
    }

    static func voice() -> StoredAttachment {
        StoredAttachment(kind: .audio, name: "Voice note.ogg", size: 900, audioMode: LXMFAudioMode.opusOgg, duration: 4)
    }

    /// The collection of `messages` with every local copy present.
    static func build(_ messages: [StoredMessage], missing: Set<UUID> = []) -> SharedCollection {
        SharedCollection.build(messages) { _, attachment in !missing.contains(attachment.id) }
    }

    @Test("Each attachment and web link counts once, in its category; audio documents stay under Files")
    func categories() {
        let mixed = Self.message(
            "Route at https://trails.example/lake and http://maps.example/view?x=1", minutesAgo: 10,
            attachments: [Self.photo(), Self.file("Trail map.pdf"), Self.file("Field recording.m4a"), Self.voice()]
        )
        let collection = Self.build([mixed])
        #expect(collection.count(of: .photos) == 1)
        #expect(collection.count(of: .files) == 2)
        #expect(collection.count(of: .voiceNotes) == 1)
        #expect(collection.count(of: .links) == 2)
        #expect(collection.totalCount == 6)
        #expect(collection.items(in: .files).map(\.title) == ["Trail map.pdf", "Field recording.m4a"])
        #expect(collection.items(in: .links).map(\.title) == ["trails.example", "maps.example"])
        // Indexes: attachments in field order, then links in text order.
        #expect(collection.items.map(\.id.index) == [0, 1, 2, 3, 4, 5])
        #expect(collection.items.allSatisfy { $0.id.messageID == mixed.id })
        #expect(collection.items(in: .links).first?.caption == "Route at and")
    }

    @Test("Only web links are listed: email, phone and other schemes stay out")
    func webLinksOnly() {
        let message = Self.message("Mail me at maya@example.com or call +39 333 123 4567, see https://huts.example/visit")
        let links = Self.build([message]).items(in: .links)
        #expect(links.map(\.url?.absoluteString) == ["https://huts.example/visit"])
    }

    @Test("Newest first by arrival order, sent and received together, grouped by local month")
    func orderAndMonths() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Rome")!
        let old = Self.message(minutesAgo: 60 * 24 * 40, attachments: [Self.photo()])
        let mine = Self.message(minutesAgo: 20, direction: .outbound, attachments: [Self.photo()])
        let theirs = Self.message(minutesAgo: 10, attachments: [Self.photo()])
        let collection = Self.build([old, mine, theirs])
        let photos = collection.items(in: .photos)
        #expect(photos.map(\.id.messageID) == [theirs.id, mine.id, old.id])
        #expect(photos.map(\.isOutgoing) == [false, true, false])
        let months = SharedCollection.months(photos, calendar: calendar)
        #expect(months.count == 2)
        #expect(months.map(\.items.count) == [2, 1])
    }

    @Test("The chat's order decides ties inside a batch")
    func batchTieBreak() {
        // Same arrival time; the conversation keeps the sender order.
        var first = Self.message(minutesAgo: 5, attachments: [Self.file("a.txt")])
        var second = Self.message(minutesAgo: 6, attachments: [Self.file("b.txt")])
        first.orderedAt = Self.now
        second.orderedAt = Self.now
        let files = Self.build([first, second]).items(in: .files)
        #expect(files.map(\.title) == ["b.txt", "a.txt"])
    }

    @Test("Invalid signatures and reply quotes are left out; pending signatures stay")
    func exclusions() {
        let invalid = Self.message("https://bad.example", signature: .invalid, attachments: [Self.photo()])
        let pending = Self.message(minutesAgo: 1, signature: .unknownSender, attachments: [Self.photo()])
        let reply = Self.message(
            "Thanks", minutesAgo: 2, reply: StoredReply(messageHash: Fixture.hash(9), quote: "See https://quoted.example")
        )
        let collection = Self.build([reply, pending, invalid])
        #expect(collection.totalCount == 1)
        #expect(collection.items.first?.id.messageID == pending.id)
    }

    @Test("Automatic photo labels never become captions or search text")
    func automaticLabels() {
        let labelled = Self.message("[IMG_2048.JPG]\nThe view", attachments: [Self.photo()])
        let item = Self.build([labelled]).items(in: .photos).first
        #expect(item?.caption == "The view")
        #expect(item?.title == "Photo")
        let hits = Self.build([labelled]).search(.photos, query: "IMG_2048", sender: { _ in "Maya Chen" }, dateText: { _ in "" })
        #expect(hits.isEmpty)
    }

    @Test("Missing and removed copies are unavailable; the stack shows only local, ready photos")
    func availability() {
        var removed = Self.photo()
        removed.isRemoved = true
        let gone = Self.photo()
        let unreadable = StoredAttachment(kind: .image, name: "Photo.jpg", size: 10, format: "jpg", usability: .unreadableImage)
        let ready = (0 ..< 4).map { _ in Self.photo() }
        let messages = [
            Self.message(minutesAgo: 9, attachments: [removed]),
            Self.message(minutesAgo: 8, attachments: [gone]),
            Self.message(minutesAgo: 7, attachments: [unreadable]),
        ] + ready.enumerated().map { Self.message(minutesAgo: 6 - Double($0.offset), attachments: [$0.element]) }
        let collection = Self.build(messages, missing: [gone.id])
        #expect(collection.count(of: .photos) == 7)
        #expect(collection.items(in: .photos).filter { !$0.isAvailable }.count == 2)
        let stack = collection.previewPhotos()
        #expect(stack.count == 3)
        #expect(stack.compactMap(\.attachment?.id) == Array(ready.reversed().prefix(3).map(\.id)))
    }

    @Test("Search covers names, destinations, captions, sender and date in the selected category only")
    func search() {
        let messages = [
            Self.message("Packing for Sunday", minutesAgo: 3, attachments: [Self.file("Trail Map.pdf")]),
            Self.message("Café hours: https://huts.example/visit/hours", minutesAgo: 2),
            Self.message(minutesAgo: 1, direction: .outbound, attachments: [Self.file("notes.txt")]),
        ]
        let collection = Self.build(messages)
        func search(_ category: SharedCategory, _ query: String) -> [String] {
            collection.search(category, query: query, sender: { $0.isOutgoing ? "You" : "Maya Chen" }, dateText: { _ in "Dec 18" })
                .map(\.title)
        }
        #expect(search(.files, "trail map") == ["Trail Map.pdf"])
        #expect(search(.files, "sunday") == ["Trail Map.pdf"])
        #expect(search(.files, "you") == ["notes.txt"])
        #expect(search(.files, "dec 18") == ["notes.txt", "Trail Map.pdf"])
        #expect(search(.links, "/visit/hours") == ["huts.example"])
        #expect(search(.links, "cafe") == ["huts.example"])
        #expect(search(.photos, "trail").isEmpty)
        #expect(search(.files, "   ") == ["notes.txt", "Trail Map.pdf"])
    }

    @Test("Category texts match the boards")
    func texts() {
        #expect(SharedCategory.allCases.map(\.title) == ["Photos", "Files", "Voice notes", "Links"])
        #expect(SharedCategory.voiceNotes.searchPrompt == "Search voice notes")
        #expect(SharedCategory.photos.emptyTitle == "No photos yet")
        #expect(SharedCategory.photos.emptyMessage(name: "Maya Chen") == "Photos you and Maya Chen share in this chat will appear here.")
        #expect(SharedCategory.links.noMatchesMessage == "Try another search in links.")
    }

    // MARK: - File previews

    @Test("TXT renders only as strict text with a matching extension and size")
    func textPreview() {
        let body = Data("Saturday, 08:15\n\nMeet at the trailhead.\tBring water.\r\n".utf8)
        #expect(SharedFilePreview.decide(Self.file("Hiking notes.txt", size: body.count), data: body) == .text(String(decoding: body, as: UTF8.self)))
        let bom = Data([0xEF, 0xBB, 0xBF]) + Data("Hi".utf8)
        #expect(SharedFilePreview.decide(Self.file("a.TXT", size: bom.count), data: bom) == .text("Hi"))
        let binary = Data([0x48, 0x00, 0x49])
        #expect(SharedFilePreview.decide(Self.file("a.txt", size: 3), data: binary) == .details)
        let invalid = Data([0xC3, 0x28])
        #expect(SharedFilePreview.decide(Self.file("a.txt", size: 2), data: invalid) == .details)
        // Text under another name is metadata only.
        #expect(SharedFilePreview.decide(Self.file("North ridge.gpx", size: body.count), data: body) == .details)
        // A copy whose size differs from the record is not the complete file.
        #expect(SharedFilePreview.decide(Self.file("a.txt", size: body.count + 1), data: body) == .details)
    }

    @Test("PDF needs its header and trailer; a renamed file is metadata only")
    func pdfPreview() {
        let pdf = Data("%PDF-1.7\n1 0 obj << >> endobj\ntrailer << >>\n%%EOF\n".utf8)
        #expect(SharedFilePreview.decide(Self.file("Trail map.pdf", size: pdf.count), data: pdf) == .pdf(pdf))
        let truncated = Data("%PDF-1.7\n1 0 obj << >>".utf8)
        #expect(SharedFilePreview.decide(Self.file("Trail map.pdf", size: truncated.count), data: truncated) == .details)
        let fake = Data("Not a PDF %%EOF".utf8)
        #expect(SharedFilePreview.decide(Self.file("Trail map.pdf", size: fake.count), data: fake) == .details)
    }

    @Test("Audio needs an allowlisted extension and a matching container")
    func audioPreview() {
        let wav = DemoAttachments.meetingPoint()
        #expect(SharedFilePreview.decide(Self.file("Meeting point.wav", size: wav.count), data: wav) == .audio)
        #expect(SharedFilePreview.decide(Self.file("Meeting point.mp3", size: wav.count), data: wav) == .details)
        #expect(SharedFilePreview.decide(Self.file("Meeting point.zip", size: wav.count), data: wav) == .details)
    }

    @Test("File unavailable only when the local copy is missing")
    func unavailable() {
        var removed = Self.file("Trip documents.zip", size: 3)
        #expect(SharedFilePreview.decide(removed, data: nil) == .unavailable)
        removed.isRemoved = true
        #expect(SharedFilePreview.decide(removed, data: Data([1, 2, 3])) == .unavailable)
        #expect(SharedFilePreview.decide(Self.file("Trip documents.zip", size: 3), data: Data([1, 2, 3])) == .details)
    }

    // MARK: - Files rows

    @Test("A Files row plays verified audio inline; failed checks, other files and missing copies keep the details row")
    func fileRowStyle() async {
        let wav = DemoAttachments.meetingPoint()
        let audio = Self.file("Field recording.wav", size: wav.count)
        let fake = Self.file("Not audio.mp3", size: 4)
        let gpx = Self.file("North ridge.gpx", size: 10)
        let missing = Self.file("Gone.wav", size: wav.count)
        let collection = Self.build([Self.message(attachments: [audio, fake, gpx, missing])], missing: [missing.id])
        let items = collection.items(in: .files)
        #expect(items.count == 4)

        let playable = await AudioFileValidator.validate(name: audio.name, data: wav)
        #expect(playable.facts != nil)
        #expect(SharedFileRowStyle.decide(items[0], verdict: nil) == .checking)
        #expect(SharedFileRowStyle.decide(items[0], verdict: playable) == .player(playable.facts!))

        let rejected = await AudioFileValidator.validate(name: fake.name, data: Data([1, 2, 3, 4]))
        #expect(rejected.facts == nil)
        #expect(SharedFileRowStyle.decide(items[1], verdict: rejected) == .details)
        // Not an audio name: never checked, always the details row.
        #expect(SharedFileRowStyle.decide(items[2], verdict: nil) == .details)
        // A missing copy is never offered for playback.
        #expect(SharedFileRowStyle.decide(items[3], verdict: playable) == .details)
        // Photos, voice notes and links are not Files rows.
        let other = Self.build([Self.message("https://huts.example", attachments: [Self.photo(), Self.voice()])])
        #expect(other.items.allSatisfy { SharedFileRowStyle.decide($0, verdict: playable) == .details })
    }

    // MARK: - Model

    @Test("The model builds from local files, never shows a blocked contact's items, and its fingerprint follows changes")
    func model() async throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        var settings = store.settings
        settings.displayName = "Tester"
        settings.endpoint = NodeEndpoint(host: "192.0.2.10", port: 4242)
        store.updateSettings(settings)
        var fields = LXMFAttachmentFields()
        fields.files = [.init(name: "Hiking notes.txt", data: Data("Bring water.".utf8)), .init(name: "Gone.zip", data: Data([1, 2]))]
        let pairs = ReceivedAttachments.records(for: fields)
        let id = UUID()
        for pair in pairs {
            try store.attachmentFiles.write(pair.data, messageID: id, attachmentID: pair.record.id)
        }
        // The second file's bytes went missing.
        try FileManager.default.removeItem(at: store.attachmentFiles.url(messageID: id, attachmentID: pairs[1].record.id))
        store.addInbound(InboundMessage(
            messageHash: Fixture.hash(4), source: Self.maya, sentAt: Self.now.addingTimeInterval(-60), receivedAt: Self.now,
            title: "", content: "Notes https://trails.example/lake", signature: .valid, route: .direct
        ), read: true, id: id, attachments: pairs.map(\.record))
        let engine = MockMessengerEngine(ownDestination: Data(repeating: 0x99, count: 16))
        let model = MessengerModel(engine: engine, store: store, now: { Self.now })
        await model.launch()

        let collection = await model.sharedCollection(with: Self.maya)
        #expect(collection.count(of: .files) == 2)
        #expect(collection.count(of: .links) == 1)
        #expect(collection.items(in: .files).map(\.isAvailable) == [true, false])

        let before = model.sharedFingerprint(with: Self.maya)
        _ = await model.block(Self.maya)
        #expect(model.sharedFingerprint(with: Self.maya) != before)
        #expect(await model.sharedCollection(with: Self.maya) == .empty)
    }
}
