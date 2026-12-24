// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import Foundation
import MessengerCore
@testable import MessengerUI
import Testing

@Suite("Mac dropped files")
struct DroppedFilesPlanTests {
    /// A read item with `name`, readable bytes unless `missing`, and the photo flag.
    private func item(_ name: String, image: Bool = false, missing: Bool = false) -> LoadedAttachmentFile {
        LoadedAttachmentFile(name: name, isPicture: image, isReadableImage: image, data: missing ? nil : Data(name.utf8))
    }

    @Test("The first readable image becomes the photo, later images and other files stay files")
    func split() {
        let plan = DroppedFilesPlan([
            item("notes.pdf"), item("cabin.jpg", image: true), item("lake.jpg", image: true), item("Folder", missing: true),
        ])
        #expect(plan.image?.name == "cabin.jpg")
        #expect(plan.files.map(\.name) == ["notes.pdf", "lake.jpg"])
        #expect(plan.failed == ["Folder"])
    }

    @Test("Files beyond the limit are named while the others join the draft")
    func limit() {
        var draft = AttachmentDraft()
        for index in 0 ..< AttachmentDraft.maximumFiles - 1 {
            draft.addFile(name: "kept-\(index).txt", data: Data([1]))
        }
        let failed = DroppedFilesPlan.add([item("a.txt"), item("b.txt"), item("c.txt")], to: &draft)
        #expect(draft.files.count == AttachmentDraft.maximumFiles)
        #expect(draft.files.last?.name == "a.txt")
        #expect(failed == ["b.txt", "c.txt"])
    }

    @Test("Files that finish loading go to the stored draft of the chat they were dropped on")
    @MainActor
    func lateFilesKeepTheirChat() {
        // The stored drafts of two chats, as the model keeps them; the composer of the first
        // chat is gone, so the files are merged into its stored draft only.
        let dropped = Data(repeating: 0xA1, count: 16)
        let opened = Data(repeating: 0xB2, count: 16)
        var drafts: [Data: AttachmentDraft] = [:]
        var openedDraft = AttachmentDraft()
        openedDraft.addFile(name: "other.txt", data: Data([2]))
        drafts[opened] = openedDraft
        var target = drafts[dropped] ?? AttachmentDraft()
        let failed = DroppedFilesPlan.add(DroppedFilesPlan([item("trail.gpx")]).files, to: &target)
        drafts[dropped] = target
        #expect(failed.isEmpty)
        #expect(drafts[dropped]?.files.map(\.name) == ["trail.gpx"])
        #expect(drafts[opened]?.files.map(\.name) == ["other.txt"])
    }
}
#endif
