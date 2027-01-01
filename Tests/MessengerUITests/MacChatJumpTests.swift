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
import Vision

/// Search results and reply quotes on the Mac bring their message into view in a long chat with
/// rows of very different heights.
@MainActor
@Suite("Mac chat jumps", .serialized)
struct MacChatJumpTests {
    /// A window that draws like one on a Retina display on every display: the tests read the
    /// messages in a picture of it, and small text drawn for another display is misread.
    private final class SharpWindow: NSWindow {
        override var backingScaleFactor: CGFloat { 2 }
    }

    /// A chat of 60 messages, with photos and long texts, in a window that is never shown.
    @MainActor private final class Chat {
        /// How many messages it has before the reply.
        static let count = 60
        /// The message the last one answers.
        static let original = 4

        let window: NSWindow
        let model: MessengerModel
        let peer = Data(repeating: 0x21, count: 16)
        /// Whether Jump to latest message shows.
        private(set) var isJumpShown = false
        private let directory: URL

        /// Fills the chat, without showing it. The last `unread` messages stay unread. Without
        /// photos most rows are small, so the few long ones upset the estimated heights more.
        init(unread: Int = 0, photos: Bool = true) throws {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent("maghop-chat-jump-\(UUID().uuidString)")
            let engine = MockMessengerEngine(ownDestination: Data(repeating: 99, count: 16))
            model = MessengerModel(engine: engine, store: try MessengerStore(directory: directory))
            window = SharpWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 700), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let photo = try PhotoEncoder.encode(DemoAttachments.photo(width: 1200, height: 900), quality: .small).data
            let start = Date().addingTimeInterval(-3_600)
            for number in 0..<Self.count {
                if number == Self.count - unread { read() }
                var fields = LXMFAttachmentFields()
                if photos, number % 8 == 6 { fields.image = .init(format: "jpg", data: photo) }
                let lines = !photos && number % 5 == 0 ? "\nwith a second line\nand a third" : ""
                let more = number % 7 == 3 ? " " + String(repeating: "and the path goes on along the lake ", count: 20) : ""
                // "Message 0" reads as the letter O.
                receive(number == 0 ? "The start." : "Message \(number).\(more)\(lines)", number: number, at: start.addingTimeInterval(Double(number)), fields: fields)
            }
            if unread == 0 {
                receive(
                    "The answer.", number: Self.count, at: start.addingTimeInterval(Double(Self.count)),
                    reply: .reference(messageHash: Self.hash(Self.original), quote: "Message \(Self.original).")
                )
                read()
            }
        }

        /// Marks every message read.
        private func read() {
            model.openConversation(with: peer)
            model.closeConversation(with: peer)
        }

        /// The LXMF hash of a message.
        private static func hash(_ number: Int) -> Data {
            Data(repeating: UInt8(number + 1), count: 32)
        }

        /// A message arrives.
        func receive(
            _ text: String, number: Int, at date: Date, fields: LXMFAttachmentFields = LXMFAttachmentFields(), reply: InboundReply? = nil
        ) {
            model.handle(.received(InboundMessage(
                messageHash: Self.hash(number), source: peer, sentAt: date, receivedAt: date,
                title: "", content: text, signature: .valid, route: .direct, attachments: fields, reply: reply
            )))
        }

        /// Shows the chat, at a message as a search result does. A higher `sequence` asks the
        /// chat that is already open.
        func show(at number: Int? = nil, sequence: Int = 0) {
            let focus = number.map { model.messages(with: peer)[$0].id }
            let view = AnyView(
                ChatView(model: model, destination: peer, focusMessageID: focus, focusSequence: sequence)
                    .environment(\.jumpToLatestChanged) { [weak self] in self?.isJumpShown = $0 }
            )
            if let hosting = window.contentView as? NSHostingView<AnyView> {
                hosting.rootView = view
            } else {
                window.contentView = NSHostingView(rootView: view)
            }
        }

        /// Lets SwiftUI follow the last change.
        func settle() async throws {
            for _ in 0..<20 {
                window.contentView?.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(60))
            }
        }

        /// Where the window shows `text`, read from a picture of it like a person would; nil while
        /// it is out of sight. In window coordinates.
        func place(of text: String) throws -> CGRect? {
            let content = try #require(window.contentView)
            content.layoutSubtreeIfNeeded()
            let size = content.bounds.size
            let picture = try #require(NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
            ))
            picture.size = size
            content.cacheDisplay(in: content.bounds, to: picture)
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .fast
            request.usesLanguageCorrection = false
            try VNImageRequestHandler(cgImage: try #require(picture.cgImage)).perform([request])
            for line in request.results ?? [] {
                guard let words = line.topCandidates(1).first?.string, words.range(of: "\\b\(text)\\b", options: .regularExpression) != nil else { continue }
                return VNImageRectForNormalizedRect(line.boundingBox, Int(size.width), Int(size.height))
            }
            return nil
        }

        /// The VoiceOver action `name` of the message that has `text`, which does what a click does.
        func action(_ name: String, of text: String) async throws -> NSAccessibilityCustomAction? {
            let enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
            defer { NSApplication.shared.accessibilitySetValue(false, forAttribute: enhanced) }
            // The elements of SwiftUI answer the accessibility methods without declaring the protocol.
            func find(in element: AnyObject) -> NSAccessibilityCustomAction? {
                if element.accessibilityLabel?()?.contains(text) == true,
                   let action = (element.accessibilityCustomActions?() ?? []).first(where: { $0.name == name }) { return action }
                for child in element.accessibilityChildren?() ?? [] {
                    if let found = find(in: child as AnyObject) { return found }
                }
                return nil
            }
            let content = try #require(window.contentView)
            for _ in 0..<100 {
                // Another suite may have turned it off.
                NSApplication.shared.accessibilitySetValue(true, forAttribute: enhanced)
                content.layoutSubtreeIfNeeded()
                if let found = find(in: content) { return found }
                try await Task.sleep(for: .milliseconds(100))
            }
            return nil
        }

        /// The part of the window between the header and the composer; nil before the first layout.
        func visible() throws -> CGRect? {
            func all(in view: NSView) -> [NSScrollView] {
                ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap { all(in: $0) }
            }
            let content = try #require(window.contentView)
            guard let view = all(in: content).max(by: { $0.frame.height < $1.frame.height }) else { return nil }
            var frame = view.convert(view.bounds, to: nil)
            frame.origin.y += view.contentInsets.bottom
            frame.size.height -= view.contentInsets.top + view.contentInsets.bottom
            return frame
        }

        /// Waits until a text shows between the header and the composer, and checks that it stays.
        func expectVisible(_ text: String, sourceLocation: SourceLocation = #_sourceLocation) async throws {
            /// Whether the text is in sight now.
            func isVisible() throws -> Bool {
                guard let visible = try visible(), let place = try place(of: text) else { return false }
                return visible.contains(place)
            }
            let limit = Date().addingTimeInterval(20)
            while try !isVisible(), Date() < limit { try await Task.sleep(for: .milliseconds(100)) }
            try await settle()
            #expect(try isVisible(), "\(text) is not on screen", sourceLocation: sourceLocation)
        }

        /// Closes the window and removes the data.
        func close() {
            window.contentView = nil
            window.close()
            try? FileManager.default.removeItem(at: directory)
        }
    }

    @Test("A search result opens the chat at its message", arguments: [2, 20, 30, 45, 58])
    func opensAtResult(number: Int) async throws {
        let chat = try Chat()
        defer { chat.close() }
        chat.show(at: number)
        try await chat.expectVisible("Message \(number)")
    }

    @Test("A tall message below the unread divider shows whole, not the divider in its place")
    func belowTheDivider() async throws {
        let chat = try Chat(photos: false)
        defer { chat.close() }
        let lines = ["The top line."] + Array(repeating: "and one more line", count: 18) + ["The bottom line."]
        let number = Chat.count + 1
        chat.receive(lines.joined(separator: "\n"), number: number, at: Date())
        chat.receive("After it.", number: number + 1, at: Date())
        chat.show(at: number)
        try await chat.expectVisible("The bottom line")
        try await chat.expectVisible("The top line")
    }

    @Test("Search results in the open chat move it to each message")
    func movesToResults() async throws {
        let chat = try Chat()
        defer { chat.close() }
        chat.show()
        try await chat.expectVisible("The answer")
        for (index, number) in [2, 45, 20, 58, 30].enumerated() {
            chat.show(at: number, sequence: index + 1)
            try await chat.expectVisible("Message \(number)")
            if number < 50 { #expect(chat.isJumpShown) }
        }
    }

    @Test("A jump from the end to a small row stays there", arguments: [0, 1, 2, 5, 8, 12])
    func staysAtSmallRow(number: Int) async throws {
        let chat = try Chat(photos: false)
        defer { chat.close() }
        chat.show()
        try await chat.expectVisible("The answer")
        chat.show(at: number, sequence: 1)
        try await chat.expectVisible(number == 0 ? "The start" : "Message \(number)")
        #expect(chat.isJumpShown)
    }

    @Test("A reply quote moves to its original, which stays while the composer grows")
    func quote() async throws {
        let chat = try Chat()
        defer { chat.close() }
        chat.show()
        try await chat.expectVisible("The answer")
        #expect(!chat.isJumpShown)
        let action = try #require(try await chat.action("Show original message", of: "The answer."))
        _ = action.handler?()
        // The quote names the original too, so the message after it tells whether the chat moved.
        try await chat.expectVisible("Message \(Chat.original + 1)")
        #expect(chat.isJumpShown)
        var draft = AttachmentDraft()
        _ = draft.addFile(name: "Trail notes.txt", data: DemoAttachments.trailNotes())
        chat.model.setAttachmentDraft(draft, for: chat.peer)
        try await chat.expectVisible("Message \(Chat.original + 1)")
    }

    @Test("The message of a search result stays in view while the draft grows and a message arrives")
    func resultStays() async throws {
        let chat = try Chat()
        defer { chat.close() }
        chat.show(at: 20)
        try await chat.expectVisible("Message 20")
        chat.model.setAttachmentDraft(DemoAttachments.draft(), for: chat.peer)
        try await chat.expectVisible("Message 20")
        chat.receive("One more.", number: Chat.count + 1, at: Date())
        try await chat.expectVisible("Message 20")
    }

    @Test("A chat with unread messages opens at the first of them")
    func opensAtUnread() async throws {
        let chat = try Chat(unread: 25)
        defer { chat.close() }
        chat.show()
        try await chat.expectVisible("Message \(Chat.count - 25)")
    }
}
#endif
