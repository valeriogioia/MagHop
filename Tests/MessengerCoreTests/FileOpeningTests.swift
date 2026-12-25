// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import Testing

@Suite("Opening a file")
@MainActor
struct FileOpeningTests {
    private let document = FileInspection(type: .wordDocument)

    // MARK: - The question

    @Test("A harmless file from a contact or from us opens without a question")
    func noQuestion() {
        #expect(FileOpenQuestion(name: "a.docx", inspection: document, sender: "Maya Chen", isSenderKnown: true) == nil)
    }

    @Test("One question names the file, its type, the sender and every reason, the sender first")
    func reasons() throws {
        let stranger = try #require(FileOpenQuestion(name: "Lake weekend.docx", inspection: document, sender: "Alex Rivera", isSenderKnown: false))
        #expect(stranger.name == "\u{2068}Lake weekend.docx\u{2069}")
        #expect(stranger.source == "Word document from \u{2068}Alex Rivera\u{2069}")
        #expect(stranger.explanation == "This sender isn’t in your contacts. Only open it if you trust the sender and expected this file.")
        #expect(stranger.message == "\(stranger.name)\n\(stranger.source)\n\n\(stranger.explanation)")

        let script = try #require(FileOpenQuestion(
            name: "Build route.sh", inspection: FileInspection(name: "Build route.sh", data: Data("ls".utf8)), sender: "Maya Chen", isSenderKnown: true
        ))
        #expect(script.explanation == "Scripts can run commands on your device. Only open it if you trust the sender and expected this file.")

        let both = try #require(FileOpenQuestion(
            name: "Lodge.mobileconfig", inspection: FileInspection(type: .profile, risks: [.profile]), sender: "Alex Rivera", isSenderKnown: false
        ))
        #expect(both.explanation == "This sender isn’t in your contacts. Profiles can change your device settings."
            + " Only open it if you trust the sender and expected this file.")
    }

    @Test("Each risk has its explanation")
    func explanations() {
        #expect(FileRisk.allCases.map(\.explanation) == [
            "Scripts can run commands on your device.", "Apps can run code on your device.",
            "Installers can add software to your device.", "Profiles can change your device settings.",
        ])
    }

    @Test("Only a saved contact with a checked signature is a known sender")
    func knownSender() async throws {
        let harness = try await MessageSearchTests.Harness()
        let received = MessageSearchTests.message("")
        #expect(!harness.model.isKnownSender(of: received))
        #expect(harness.model.isKnownSender(of: MessageSearchTests.message("", direction: .outbound)))
        _ = ContactsModel.shared(for: harness.model).save(received.peer)
        #expect(harness.model.isKnownSender(of: received))
        #expect(!harness.model.isKnownSender(of: MessageSearchTests.message("", signature: .unknownSender)))
        await harness.model.block(received.peer)
        #expect(!harness.model.isKnownSender(of: received), "saved, but blocked")
        await harness.model.unblock(received.peer)
        #expect(harness.model.isKnownSender(of: received))
    }

    @Test("The question about a blocked sender names the block, not the contacts")
    func blockedSender() throws {
        let question = try #require(FileOpenQuestion(
            name: "a.docx", inspection: document, sender: "Maya Chen",
            isSenderKnown: false, isSenderBlocked: true
        ))
        #expect(question.explanation == "You blocked this sender. Only open it if you trust the sender and expected this file.")
    }

    // MARK: - The copy and the approval

    @Test("The copy is read whole, and not at all when it is missing, removed or cut short")
    func copy() throws {
        let directory = try TemporaryDirectory()
        let files = AttachmentFileStore(storeDirectory: directory.url)
        let message = UUID()
        let bytes = Data("Bring water.".utf8)
        var record = StoredAttachment(kind: .file, name: "notes.txt", size: bytes.count)
        let url = files.url(messageID: message, attachmentID: record.id)
        #expect(FileCopy(record, at: url) == nil)
        #expect(FileCopy(record, at: nil) == nil)
        try files.write(bytes, messageID: message, attachmentID: record.id)
        let copy = try #require(FileCopy(record, at: url))
        #expect(copy.data == bytes)
        #expect(copy.digest.count == 32)
        #expect(copy.inspection.type == .plainText)
        try files.write(bytes.dropLast(), messageID: message, attachmentID: record.id)
        #expect(FileCopy(record, at: url) == nil)
        try files.write(bytes, messageID: message, attachmentID: record.id)
        record.isRemoved = true
        #expect(FileCopy(record, at: url) == nil)
    }

    @Test("An approval holds for the same bytes of the same attachment only")
    func approval() throws {
        let directory = try TemporaryDirectory()
        let files = AttachmentFileStore(storeDirectory: directory.url)
        let approvals = FileOpenApprovals(attachments: files)
        let message = UUID()
        let first = StoredAttachment(kind: .file, name: "run.sh", size: 2), second = StoredAttachment(kind: .file, name: "run.sh", size: 2)
        try files.write(Data("ls".utf8), messageID: message, attachmentID: first.id)
        try files.write(Data("ls".utf8), messageID: message, attachmentID: second.id)
        let bytesBefore = files.bytes(messageID: message)
        let copy = try #require(FileCopy(first, at: files.url(messageID: message, attachmentID: first.id)))
        #expect(!approvals.isApproved(digest: copy.digest, messageID: message, attachmentID: first.id))
        try approvals.approve(digest: copy.digest, messageID: message, attachmentID: first.id)
        #expect(approvals.isApproved(digest: copy.digest, messageID: message, attachmentID: first.id))
        // Another attachment with the same name and bytes, and another message.
        #expect(!approvals.isApproved(digest: copy.digest, messageID: message, attachmentID: second.id))
        #expect(!approvals.isApproved(digest: copy.digest, messageID: UUID(), attachmentID: first.id))
        // Changed bytes of the same length under the same name.
        try files.write(Data("rm".utf8), messageID: message, attachmentID: first.id)
        let changed = try #require(FileCopy(first, at: files.url(messageID: message, attachmentID: first.id)))
        #expect(!approvals.isApproved(digest: changed.digest, messageID: message, attachmentID: first.id))
        #expect(!approvals.isApproved(digest: Data(), messageID: message, attachmentID: first.id))
        // Not counted as attachment bytes, and gone with the attachment.
        #expect(files.bytes(messageID: message) == bytesBefore)
        files.removeAll(messageID: message)
        #expect(!approvals.isApproved(digest: copy.digest, messageID: message, attachmentID: first.id))
        #expect(throws: (any Error).self) {
            try approvals.approve(digest: copy.digest, messageID: message, attachmentID: first.id)
        }
    }

    // MARK: - The states

    @Test("What each state offers")
    func states() {
        #expect(FileDetailsState.ready.offersOpen && FileDetailsState.ready.offersExport)
        #expect(!FileDetailsState.failed.offersOpen && FileDetailsState.failed.offersExport)
        for state in [FileDetailsState.loading, .opening, .missing, .unverified(.pending)] {
            #expect(!state.offersOpen && !state.offersExport, "\(state)")
        }
        #expect(FileDetailsState.ready.notice == nil && FileDetailsState.opening.notice == nil)
        #expect(FileDetailsState.failed.spokenNotice == "Couldn’t open this file. Share it to try another app.")
        #expect(FileDetailsState.missing.spokenNotice == "File no longer on this device. Ask the sender to share it again.")
        #expect(FileDetailsState.unverified(.pending).spokenNotice == "Not verified yet. Waiting for sender identity.")
    }

    @Test("VoiceOver reads a row of the Files list as name, type, size and availability")
    func rows() {
        #expect(FileDetailsText.spokenRow(name: "Trail map.pdf", type: .pdf, size: 142_000, isAvailable: true)
            == "\u{2068}Trail map.pdf\u{2069}, PDF document, \(AttachmentSizeText.item(142_000))")
        #expect(FileDetailsText.spokenRow(name: "Trail map.pdf", type: nil, size: 142_000, isAvailable: false)
            == "\u{2068}Trail map.pdf\u{2069}, \(AttachmentSizeText.item(142_000)), File no longer on this device")
        #expect(FileDetailsText.spokenOpening("Lake weekend.docx") == "Opening \u{2068}Lake weekend.docx\u{2069}.")
    }
}
