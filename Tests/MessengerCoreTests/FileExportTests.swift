// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

@Suite("File export")
@MainActor
struct FileExportTests {
    /// A received message with `attachments`.
    private func message(_ attachments: [StoredAttachment], signature: SignatureState = .valid) -> StoredMessage {
        MessageSearchTests.message("", signature: signature, attachments: attachments)
    }

    @Test("Every file of a verified message is offered once, with or without a preview")
    func everyFile() {
        let files = ["map.pdf", "clip.mp4", "track.gpx", "docs.zip", "take.wav", "clip.mp4"].map {
            StoredAttachment(kind: .file, name: $0, size: 10)
        }
        #expect(FileExport.files(of: message(files)) == files)
    }

    @Test("Photos, voice notes and removed files are not offered as files")
    func otherAttachments() {
        let attachments = [
            StoredAttachment(kind: .image, name: "Photo.jpg", size: 10),
            StoredAttachment(kind: .audio, name: "Voice note.ogg", size: 10),
            StoredAttachment(kind: .file, name: "docs.zip", size: 10, isRemoved: true),
        ]
        #expect(FileExport.files(of: message(attachments)).isEmpty)
    }

    @Test("A message whose signature is not verified offers nothing")
    func unverified() {
        let files = [StoredAttachment(kind: .file, name: "docs.zip", size: 10)]
        #expect(FileExport.files(of: message(files, signature: .unknownSender)).isEmpty)
        #expect(FileExport.files(of: message(files, signature: .invalid)).isEmpty)
    }

    @Test("The menu offers one file by itself, and one entry for two or more")
    func menuChoice() {
        let map = StoredAttachment(kind: .file, name: "map.pdf", size: 10)
        let twin = StoredAttachment(kind: .file, name: "map.pdf", size: 10)
        #expect(FileExport.menuChoice([], hasLocalCopy: { _ in true }) == .nothing)
        #expect(FileExport.menuChoice([map], hasLocalCopy: { _ in true }) == .one(map))
        #expect(FileExport.menuChoice([map], hasLocalCopy: { _ in false }) == .nothing)
        // The list names the missing ones; the menu does not depend on them.
        #expect(FileExport.menuChoice([map, twin], hasLocalCopy: { _ in false }) == .several)
    }

    @Test("The local copy must be on this device")
    func localCopy() async throws {
        let harness = try await MessageSearchTests.Harness()
        let file = StoredAttachment(kind: .file, name: "docs.zip", size: 3)
        let message = message([file])
        #expect(!harness.model.hasLocalCopy(file, of: message))
        try harness.store.attachmentFiles.write(Data([1, 2, 3]), messageID: message.id, attachmentID: file.id)
        #expect(harness.model.hasLocalCopy(file, of: message))
        // A copy cut short is not the file that arrived.
        try harness.store.attachmentFiles.write(Data([1, 2]), messageID: message.id, attachmentID: file.id)
        #expect(!harness.model.hasLocalCopy(file, of: message))
        harness.store.attachmentFiles.removeAll(messageID: message.id)
        #expect(!harness.model.hasLocalCopy(file, of: message))
    }
}
