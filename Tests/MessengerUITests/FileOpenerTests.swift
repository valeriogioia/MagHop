// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
@testable import MessengerUI
import RNSKit
import Testing

/// The copies that leave the app and the way to the first open. Every test opens with
/// `.quickLook`, which without a window only sets the file of the viewer: nothing is launched.
@Suite("Opening files")
@MainActor
struct FileOpenerTests {
    /// A store with one message holding one file.
    @MainActor
    private final class Harness {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("maghop-open-\(UUID().uuidString)")
        let store: MessengerStore
        let model: MessengerModel
        let message: StoredMessage

        /// Stores `data` as `name` from Maya, saved as a contact when `isContact`.
        init(name: String, data: Data, isContact: Bool, signature: MessageSignature = .valid) throws {
            store = try MessengerStore(directory: directory)
            model = MessengerModel(engine: MockMessengerEngine(ownDestination: Data(repeating: 99, count: 16)), store: store)
            var fields = LXMFAttachmentFields()
            fields.files = [.init(name: name, data: data)]
            let id = UUID()
            let records = ReceivedAttachments.records(for: fields)
            for pair in records {
                try store.attachmentFiles.write(pair.data, messageID: id, attachmentID: pair.record.id)
            }
            _ = store.addInbound(InboundMessage(
                messageHash: Data(repeating: 7, count: 32), source: DemoReferences.maya, sentAt: .now, receivedAt: .now,
                title: "", content: "", signature: signature, route: .direct
            ), read: true, id: id, attachments: records.map(\.record))
            message = try #require(store.messages(with: DemoReferences.maya).first)
            if isContact { ContactsModel.shared(for: model).save(DemoReferences.maya) }
        }

        deinit { try? FileManager.default.removeItem(at: directory) }

        /// The private copy.
        var file: URL { store.attachmentFiles.url(messageID: message.id, attachmentID: message.attachments![0].id) }

        /// An opener that read the file.
        func opener() async -> FileOpener {
            let opener = FileOpener(model: model, message: message, attachment: message.attachments![0])
            await opener.load()
            return opener
        }
    }

    /// Waits until `condition` holds, for at most five seconds.
    private func wait(_ condition: () -> Bool) async {
        for _ in 0 ..< 500 where !condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(condition())
    }

    // MARK: - The copies

    @Test("The copy that opens is read-only, not executable, and quarantined on the Mac")
    func openingCopy() throws {
        let script = Data("#!/bin/sh\necho hello\n".utf8)
        let url = try AttachmentExport.openingCopy(script, name: "run.command")
        defer { AttachmentExport.release(url) }
        #expect(url.lastPathComponent == "run.command")
        #expect(try Data(contentsOf: url) == script)
        let mode = try #require(FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)
        #expect(mode.intValue == 0o400)
        #expect(!FileManager.default.isExecutableFile(atPath: url.path))
        #if os(macOS)
        #expect(FileQuarantine.isMarked(url))
        #endif
    }

    @Test("A shared copy is quarantined, and a copy never leaves its folder or hides its name")
    func names() throws {
        for (name, expected) in [
            ("../../etc/hosts", "_.._etc_hosts"), ("photo\u{202E}gpj.app", "photo_gpj.app"),
            ("invoice.pdf\u{2003}\u{2003}\u{2003}.app", "invoice.pdf .app"),
        ] {
            let url = try #require(AttachmentExport.temporaryCopy(Data([1]), name: name))
            defer { AttachmentExport.release(url) }
            #expect(url.deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL == AttachmentExport.folder.standardizedFileURL)
            #expect(url.lastPathComponent == expected)
            #if os(macOS)
            #expect(FileQuarantine.isMarked(url))
            #expect(!FileManager.default.isExecutableFile(atPath: url.path))
            #endif
        }
    }

    @Test("The copy for Share stays until the next Share, and leaves other copies alone")
    func sharingCopy() throws {
        let opened = try AttachmentExport.openingCopy(Data([1]), name: "open.txt")
        defer { AttachmentExport.release(opened) }
        let first = try #require(AttachmentExport.sharingCopy(Data([2]), name: "first.txt"))
        #expect(try Data(contentsOf: first) == Data([2]))
        let second = try #require(AttachmentExport.sharingCopy(Data([3]), name: "second.txt"))
        defer { AttachmentExport.release(second) }
        #expect(!FileManager.default.fileExists(atPath: first.path))
        #expect(try Data(contentsOf: second) == Data([3]))
        #expect(FileManager.default.fileExists(atPath: opened.path))
    }

    @Test("One shared copy stays at a time, whether a file, a photo or a voice note")
    func sharedVoiceNoteCopy() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent("maghop-voice-\(UUID().uuidString)")
        defer { try? files.removeItem(at: folder) }
        let photo = try #require(AttachmentExport.sharingCopy(Data([1]), name: "photo.jpg"))
        let staging = VoiceNoteExportStaging(folder: folder)
        let note = try staging.stage(Data([2]), fileName: "note.ogg")
        AttachmentExport.keepShared(staging.handOver())
        #expect(!files.fileExists(atPath: photo.path))

        // The screen of the voice note closes.
        staging.release()
        #expect(try Data(contentsOf: note) == Data([2]))

        let next = try #require(AttachmentExport.sharingCopy(Data([3]), name: "photo.jpg"))
        defer { AttachmentExport.keepShared(nil) }
        #expect(!files.fileExists(atPath: note.path))
        #expect(try Data(contentsOf: next) == Data([3]))
    }

    @Test("The start of the app removes every copy left behind, read-only ones too")
    func releaseAll() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent("maghop-exports-\(UUID().uuidString)")
        defer { try? files.removeItem(at: folder) }
        for permissions in [0o600, 0o400] {
            let directory = folder.appendingPathComponent(UUID().uuidString)
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
            let copy = directory.appendingPathComponent("notes.txt")
            try Data([1]).write(to: copy)
            try files.setAttributes([.posixPermissions: permissions], ofItemAtPath: copy.path)
        }
        AttachmentExport.releaseAll(in: folder)
        #expect(!files.fileExists(atPath: folder.path))
    }

    // MARK: - The first open

    @Test("A document from a contact opens at once, and the copy goes when the viewer closes")
    func contact() async throws {
        let harness = try Harness(name: "notes.txt", data: Data("Bring water.".utf8), isContact: true)
        let opener = await harness.opener()
        #expect(opener.state == .ready)
        #expect(opener.preview == .text("Bring water."))
        opener.open(.quickLook)
        // A second request while one runs changes nothing.
        opener.open(.quickLook)
        await wait { opener.quickLookFile != nil }
        #expect(opener.question == nil)
        #expect(opener.state == .ready)
        let copy = try #require(opener.quickLookFile)
        #expect(FileManager.default.fileExists(atPath: copy.path))
        opener.quickLookFile = nil
        #expect(!FileManager.default.fileExists(atPath: copy.path))
    }

    @Test("A contact who is blocked: no preview, and the question first")
    func blockedContact() async throws {
        let harness = try Harness(name: "notes.txt", data: Data("Bring water.".utf8), isContact: true)
        await harness.model.block(DemoReferences.maya)
        let opener = await harness.opener()
        #expect(opener.preview == .details)
        opener.open(.quickLook)
        await wait { opener.question != nil }
        #expect(opener.question?.explanation.hasPrefix(FileOpenQuestion.blockedSender) == true)
        #expect(opener.quickLookFile == nil)
    }

    @Test("An unknown sender: no preview and one question; Cancel asks again, Open remembers these bytes")
    func unknownSender() async throws {
        let harness = try Harness(name: "notes.txt", data: Data("Bring water.".utf8), isContact: false)
        let opener = await harness.opener()
        #expect(opener.preview == .details)
        opener.open(.quickLook)
        await wait { opener.question != nil }
        #expect(opener.quickLookFile == nil)
        opener.declineQuestion()
        #expect(opener.state == .ready && opener.quickLookFile == nil)
        opener.open(.quickLook)
        await wait { opener.question != nil }
        opener.confirm()
        await wait { opener.quickLookFile != nil }
        await wait { opener.preview == .text("Bring water.") }
        opener.quickLookFile = nil

        // Seen again later: no question for the same bytes.
        let again = await harness.opener()
        #expect(again.preview == .text("Bring water."))
        again.open(.quickLook)
        await wait { again.quickLookFile != nil }
        again.quickLookFile = nil

        // Other bytes of the same length ask again, and stay hidden.
        try Data("Bring money.".utf8).write(to: harness.file)
        let changed = await harness.opener()
        #expect(changed.preview == .details)
        changed.open(.quickLook)
        await wait { changed.question != nil }
        #expect(changed.quickLookFile == nil)
    }

    @Test("A script from a contact asks, and the bytes that open are the ones the question was about")
    func script() async throws {
        let bytes = Data("#!/bin/sh\necho hello\n".utf8)
        let harness = try Harness(name: "holiday.txt", data: bytes, isContact: true)
        let opener = await harness.opener()
        #expect(opener.inspection == FileInspection(name: "holiday.txt", data: bytes))
        #expect(opener.preview == .details)
        opener.open(.quickLook)
        await wait { opener.question != nil }
        #expect(opener.question?.explanation.hasPrefix("Scripts can run commands on your device.") == true)
        // The stored file changes while the question is open.
        try Data("#!/bin/sh\nrm -r home\n".utf8).write(to: harness.file)
        opener.confirm()
        await wait { opener.quickLookFile != nil }
        #expect(try Data(contentsOf: #require(opener.quickLookFile)) == bytes)
        opener.quickLookFile = nil
    }

    @Test("A missing copy and an unverified message offer nothing")
    func withheld() async throws {
        let harness = try Harness(name: "notes.txt", data: Data("Bring water.".utf8), isContact: true)
        let opener = await harness.opener()
        try FileManager.default.removeItem(at: harness.file)
        opener.open(.quickLook)
        await wait { opener.state == .missing }
        #expect(await harness.opener().state == .missing)

        let pending = try Harness(name: "notes.txt", data: Data("Bring water.".utf8), isContact: true, signature: .unknownSender)
        let hidden = await pending.opener()
        #expect(hidden.state == .unverified(.pending))
        #expect(hidden.inspection == nil && hidden.preview == .details)
        hidden.open(.quickLook)
        try await Task.sleep(for: .milliseconds(100))
        #expect(hidden.quickLookFile == nil && hidden.question == nil)
    }

    @Test("A copy lost or cut short after it was read takes its type, its preview and its actions with it", arguments: [true, false])
    func lostLate(isRemoved: Bool) async throws {
        let harness = try Harness(name: "notes.txt", data: Data("Bring water.".utf8), isContact: true)
        let opener = await harness.opener()
        let list = FilesListModel(model: harness.model, message: harness.message)
        await list.load()
        #expect(opener.inspection?.type == .plainText && opener.preview == .text("Bring water."))
        #expect(list.type(of: opener.attachment) == .plainText)
        if isRemoved {
            try FileManager.default.removeItem(at: harness.file)
        } else {
            try Data("Bring".utf8).write(to: harness.file)
        }
        // Open finds it by itself.
        opener.open(.quickLook)
        await wait { opener.state == .missing }
        #expect(opener.inspection == nil && opener.preview == .details && opener.quickLookFile == nil)
        #expect(!opener.state.offersOpen && !opener.state.offersExport)
        // The row stays, without the type that was read before.
        #expect(list.files.map(\.name) == ["notes.txt"])
        #expect(list.type(of: opener.attachment) == nil)
        #expect(list.spokenRow(opener.attachment).hasSuffix("File no longer on this device"))
        #expect(!list.spokenRow(opener.attachment).contains("Plain text"))
    }

    @Test("Save, Share… and coming back to the screen find a lost copy; a question goes on with the bytes it is about")
    func checkCopy() async throws {
        let harness = try Harness(name: "notes.txt", data: Data("Bring water.".utf8), isContact: true)
        let opener = await harness.opener()
        #expect(opener.checkCopy())
        try FileManager.default.removeItem(at: harness.file)
        #expect(!opener.checkCopy())
        #expect(opener.state == .missing && opener.inspection == nil && opener.preview == .details)
        // Not again, and never back to ready.
        #expect(!opener.checkCopy())
        await opener.load()
        #expect(opener.state == .missing)

        let unknown = try Harness(name: "notes.txt", data: Data("Bring water.".utf8), isContact: false)
        let asking = await unknown.opener()
        asking.open(.quickLook)
        await wait { asking.question != nil }
        try FileManager.default.removeItem(at: unknown.file)
        #expect(asking.checkCopy())
        asking.confirm()
        await wait { asking.quickLookFile != nil }
        asking.quickLookFile = nil
        await wait { asking.state == .ready }
        #expect(!asking.checkCopy() && asking.state == .missing)
    }

    @Test("Other bytes found by Open replace the preview, and hide it while the question is open")
    func replacedLate() async throws {
        let known = try Harness(name: "notes.txt", data: Data("Bring water.".utf8), isContact: true)
        let opener = await known.opener()
        try Data("Bring money.".utf8).write(to: known.file)
        opener.open(.quickLook)
        await wait { opener.quickLookFile != nil }
        await wait { opener.preview == .text("Bring money.") }
        opener.quickLookFile = nil

        // A script with the size of the text that was shown.
        try Data("#!/bin/sh -e".utf8).write(to: known.file)
        opener.open(.quickLook)
        await wait { opener.question != nil }
        #expect(opener.preview == .details && opener.inspection?.type == .shellScript)
        opener.declineQuestion()
        #expect(opener.preview == .details)
    }

    @Test("Back ends a pending presentation and leaves no copy")
    func cancel() async throws {
        let harness = try Harness(name: "notes.txt", data: Data("Bring water.".utf8), isContact: true)
        let opener = await harness.opener()
        opener.open(.quickLook)
        opener.cancel()
        try await Task.sleep(for: .milliseconds(200))
        #expect(opener.quickLookFile == nil)
        #expect(opener.state == .ready)
    }
}
