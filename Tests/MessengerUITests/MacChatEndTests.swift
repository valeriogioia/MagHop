// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import AppKit
import Foundation
import MessengerCore
@testable import MessengerUI
import RNSKit
import SwiftUI
import Testing

/// The end of an open chat on the Mac while a draft above the composer grows and messages arrive.
@MainActor
@Suite("Mac chat end", .serialized)
struct MacChatEndTests {
    /// A chat of 30 messages in a window that is never shown.
    @MainActor private final class Chat {
        let window: NSWindow
        let model: MessengerModel
        let peer = Data(repeating: 0x21, count: 16)
        private let directory: URL

        /// Opens the chat, with every message read, at its end, or for a search result that is
        /// far above it.
        init(at number: Int? = nil) throws {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent("maghop-chat-end-\(UUID().uuidString)")
            let engine = MockMessengerEngine(ownDestination: Data(repeating: 99, count: 16))
            model = MessengerModel(engine: engine, store: try MessengerStore(directory: directory))
            window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 700), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            for number in 0..<30 { receive(number) }
            model.openConversation(with: peer)
            let focus = number.map { model.messages(with: peer)[$0].id }
            window.contentView = NSHostingView(rootView: ChatView(model: model, destination: peer, focusMessageID: focus))
        }

        /// A message arrives.
        func receive(_ number: Int) {
            model.handle(.received(InboundMessage(
                messageHash: Data(repeating: UInt8(number + 1), count: 32), source: peer, sentAt: Date(), receivedAt: Date(),
                title: "", content: "Message \(number)", signature: .valid, route: .direct,
                attachments: LXMFAttachmentFields(files: [])
            )))
        }

        /// Puts a file, or a photo and two files, in the draft.
        func attach(photo: Bool) {
            var draft = AttachmentDraft()
            if photo {
                draft = DemoAttachments.draft()
            } else {
                _ = draft.addFile(name: "Trail notes.txt", data: DemoAttachments.trailNotes())
            }
            model.setAttachmentDraft(draft, for: peer)
        }

        /// Lets SwiftUI follow the last change.
        func settle() async throws {
            for _ in 0..<12 {
                window.contentView?.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(60))
            }
        }

        /// Waits until the chat has stood still for a second and a half: it opens at a message in
        /// several steps, which take longer while other suites run.
        func standStill() async throws {
            var place = CGFloat.nan
            var steps = 0
            for _ in 0..<400 where steps < 25 {
                window.contentView?.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(60))
                let next = try messages().contentView.bounds.minY
                steps = next == place ? steps + 1 : 0
                place = next
            }
        }

        /// The scroll view of the messages, the tallest one.
        func messages() throws -> NSScrollView {
            func all(in view: NSView) -> [NSScrollView] {
                ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap { all(in: $0) }
            }
            let views = all(in: try #require(window.contentView))
            return try #require(views.max { $0.frame.height < $1.frame.height })
        }

        /// How much of the chat is below the composer's upper edge.
        func distanceToEnd() throws -> CGFloat {
            let view = try messages()
            let height = try #require(view.documentView).frame.height
            return height + view.contentInsets.bottom - view.contentView.bounds.maxY
        }

        /// Closes the window and removes the data.
        func close() {
            window.contentView = nil
            window.close()
            try? FileManager.default.removeItem(at: directory)
        }
    }

    @Test("A chat at its end stays there while the draft above the composer grows")
    func draftGrows() async throws {
        let chat = try Chat()
        defer { chat.close() }
        try await chat.settle()
        #expect(try chat.distanceToEnd() <= ConversationViewport.followDistance)
        let composer = try chat.messages().contentInsets.bottom
        for photo in [false, true] {
            chat.attach(photo: photo)
            try await chat.settle()
            #expect(try chat.messages().contentInsets.bottom > composer + ConversationViewport.followDistance)
            #expect(try chat.distanceToEnd() <= ConversationViewport.followDistance)
        }
    }

    @Test("A chat scrolled up does not move while the draft grows or a message arrives")
    func scrolledUp() async throws {
        let chat = try Chat(at: 12)
        defer { chat.close() }
        try await chat.standStill()
        let view = try chat.messages()
        let offset = view.contentView.bounds.minY
        let distance = try chat.distanceToEnd()
        #expect(distance > 400, "offset \(offset), distance \(distance)")
        chat.attach(photo: true)
        try await chat.settle()
        #expect(abs(view.contentView.bounds.minY - offset) < 1)
        chat.receive(30)
        try await chat.settle()
        #expect(abs(view.contentView.bounds.minY - offset) < 1)
    }

    @Test("A chat at its end follows a message that arrives")
    func arrival() async throws {
        let chat = try Chat()
        defer { chat.close() }
        try await chat.settle()
        for number in 30..<33 {
            chat.receive(number)
            try await chat.settle()
            #expect(try chat.distanceToEnd() <= ConversationViewport.followDistance)
        }
    }
}
#endif
