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
        /// far above it. `takesReport` can lose reports of what is on screen; `jumpChanged` is told when
        /// Jump to latest message comes or goes.
        init(
            at number: Int? = nil, takesReport: (@MainActor (ConversationViewport) -> Bool)? = nil,
            jumpChanged: (@MainActor (Bool) -> Void)? = nil
        ) throws {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent("maghop-chat-end-\(UUID().uuidString)")
            let engine = MockMessengerEngine(ownDestination: Data(repeating: 99, count: 16))
            model = MessengerModel(engine: engine, store: try MessengerStore(directory: directory))
            window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 700), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            for number in 0..<30 { receive(number) }
            model.openConversation(with: peer)
            let focus = number.map { model.messages(with: peer)[$0].id }
            window.contentView = NSHostingView(
                rootView: ChatView(model: model, destination: peer, focusMessageID: focus)
                    .environment(\.takesViewportReport, takesReport).environment(\.jumpToLatestChanged, jumpChanged)
            )
        }

        /// A message arrives, with this many lines.
        func receive(_ number: Int, lines: Int = 1) {
            model.handle(.received(InboundMessage(
                messageHash: Data(repeating: UInt8(number + 1), count: 32), source: peer, sentAt: Date(), receivedAt: Date(),
                title: "", content: "Message \(number)" + String(repeating: "\nand one more line", count: lines - 1), signature: .valid, route: .direct,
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

        /// Moves the chat up by `points`, as the scroller does, and waits until it stands still.
        /// Not with the wheel, which does nothing while the display sleeps. The first move after a
        /// jump may only end the jump, so it is repeated until the chat has moved.
        func scrollUp(_ points: CGFloat) async throws {
            let view = try messages()
            let start = view.contentView.bounds.minY
            for _ in 0..<5 where view.contentView.bounds.minY > start - points / 2 {
                view.contentView.scroll(to: CGPoint(x: 0, y: view.contentView.bounds.minY - points))
                view.reflectScrolledClipView(view.contentView)
                try await standStill()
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

        /// The button that VoiceOver finds under `label`; nil while it does not show.
        func button(_ label: String, tries: Int = 40) async throws -> AnyObject? {
            let enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
            defer { NSApplication.shared.accessibilitySetValue(false, forAttribute: enhanced) }
            // The elements of SwiftUI answer the accessibility methods without declaring the protocol.
            func find(in element: AnyObject) -> AnyObject? {
                if element.accessibilityLabel?() == label { return element }
                for child in element.accessibilityChildren?() ?? [] {
                    if let found = find(in: child as AnyObject) { return found }
                }
                return nil
            }
            let content = try #require(window.contentView)
            for _ in 0..<tries {
                // Another suite may have turned it off.
                NSApplication.shared.accessibilitySetValue(true, forAttribute: enhanced)
                content.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(100))
                if let found = find(in: content) { return found }
            }
            return nil
        }

        /// Presses the letter A.
        func pressKey() throws {
            NSApplication.shared.sendEvent(try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0
            )))
        }

        /// Turns the wheel, for whoever listens to the app's events. It does not scroll the chat:
        /// after wheel events made in code a chat goes back to its end, not after real ones.
        func turnWheel() throws {
            let event = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 1, wheel2: 0, wheel3: 0))
            NSApplication.shared.sendEvent(try #require(NSEvent(cgEvent: event)))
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

    @Test("A chat at its end that falls short of it while the composer grows goes there again")
    func fallsShort() async throws {
        let chat = try Chat()
        defer { chat.close() }
        try await chat.standStill()
        let view = try chat.messages()
        let composer = view.contentInsets.bottom
        chat.attach(photo: true)
        for _ in 0..<400 where view.contentInsets.bottom <= composer {
            chat.window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(5))
        }
        // As when the rows get their heights at the same time: seen on iPhone at a slow start.
        try await Task.sleep(for: .milliseconds(20))
        view.contentView.scroll(to: CGPoint(x: 0, y: view.contentView.bounds.minY - 350))
        view.reflectScrolledClipView(view.contentView)
        #expect(try chat.distanceToEnd() > 300)
        try await chat.standStill()
        #expect(try chat.distanceToEnd() <= 14)
    }

    @Test("A chat scrolled up by hand does not move while the draft grows or a message arrives")
    func scrolledUp() async throws {
        // A search result that nobody scrolled away from is kept in the middle instead (see
        // `MacChatJumpTests`).
        let chat = try Chat(at: 12)
        defer { chat.close() }
        try await chat.standStill()
        let view = try chat.messages()
        let opened = view.contentView.bounds.minY
        try await chat.scrollUp(200)
        let offset = view.contentView.bounds.minY
        #expect(offset < opened - 100, "opened at \(opened), scrolled to \(offset)")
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

    @Test("A chat follows messages that arrive in quick succession while it opens")
    func burstWhileOpening() async throws {
        let chat = try Chat()
        defer { chat.close() }
        for number in 30..<42 {
            chat.receive(number)
            chat.window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(80))
        }
        try await chat.standStill()
        #expect(try chat.distanceToEnd() <= 14)
    }

    @Test("Jump to latest message appears above the end, goes there and leaves", arguments: [false, true])
    func jumpToLatest(withDraft: Bool) async throws {
        let chat = try Chat(at: 3)
        defer { chat.close() }
        if withDraft {
            chat.model.setDraft("I can see the dock.", for: chat.peer)
            chat.attach(photo: false)
        }
        try await chat.standStill()
        #expect(try chat.distanceToEnd() >= JumpToLatest.showDistance)
        let button = try #require(try await chat.button("Jump to latest message"))
        _ = button.accessibilityPerformPress?()
        try await chat.standStill()
        #expect(try chat.distanceToEnd() <= 14)
        #expect(try await chat.button("Jump to latest message", tries: 1) == nil)
        #expect(chat.model.draft(for: chat.peer) == (withDraft ? "I can see the dock." : ""))
        // The next message is followed again.
        chat.receive(30)
        try await chat.standStill()
        #expect(try chat.distanceToEnd() <= 14)
    }

    @Test("A reader at the end never sees Jump to latest message when messages come or the composer grows")
    func noFlashAtTheEnd() async throws {
        var changes: [Bool] = [], farthest: CGFloat = 0
        let chat = try Chat { farthest = max(farthest, $0.distanceToEnd); return true } jumpChanged: { changes.append($0) }
        defer { chat.close() }
        try await chat.standStill()
        let lines = String(repeating: "one more line\n", count: 8)
        for number in 30..<33 {
            for sent in [false, true] {
                farthest = 0
                if sent { _ = await chat.model.send(lines + "\(number)", to: chat.peer) } else { chat.receive(number, lines: 8) }
                try await chat.standStill()
                // Far enough for the button, before the chat follows.
                #expect(farthest >= JumpToLatest.showDistance)
                #expect(try chat.distanceToEnd() <= 14)
                #expect(changes.isEmpty, "\(sent ? "sent" : "received") \(number)")
            }
        }
        chat.attach(photo: true)
        try await chat.standStill()
        #expect(try chat.distanceToEnd() <= 14)
        #expect(changes.isEmpty)
    }

    @Test("Jump to latest message comes with the first report far enough from the end", arguments: [false, true])
    func comesAtOnce(afterMessage: Bool) async throws {
        var changes: [Bool] = [], beyond = 0
        let chat = try Chat { viewport in
            beyond = viewport.distanceToEnd >= JumpToLatest.showDistance ? beyond + 1 : 0
            return true
        } jumpChanged: { isShown in
            changes.append(isShown)
            if isShown { #expect(beyond == 1) }
        }
        defer { chat.close() }
        try await chat.standStill()
        #expect(changes.isEmpty)
        if afterMessage {
            // The reader turns the wheel while the chat still looks whether it reached its end.
            chat.receive(30, lines: 8)
            for _ in 0..<400 where try beyond == 0 && chat.distanceToEnd() <= 14 { try await Task.sleep(for: .milliseconds(5)) }
            for _ in 0..<400 where try chat.distanceToEnd() > 14 { try await Task.sleep(for: .milliseconds(5)) }
            #expect(changes.isEmpty)
            try chat.turnWheel()
        }
        beyond = 0
        // The chat can take the first move back, and the button with it.
        try await chat.scrollUp(300)
        #expect(changes.first == true && changes.last == true)
        #expect(try chat.distanceToEnd() > 200)
        let view = try chat.messages()
        view.contentView.scroll(to: CGPoint(x: 0, y: view.contentView.bounds.minY + (try chat.distanceToEnd()) - 12))
        view.reflectScrolledClipView(view.contentView)
        try await chat.standStill()
        #expect(changes.last == false)
    }

    @Test("A message that arrives below a reader further up brings Jump to latest message and the count")
    func comesWithMessage() async throws {
        var changes: [Bool] = []
        let chat = try Chat(jumpChanged: { changes.append($0) })
        defer { chat.close() }
        try await chat.standStill()
        try await chat.scrollUp(56)
        let distance = try chat.distanceToEnd()
        #expect(distance > ConversationViewport.followDistance && distance < JumpToLatest.showDistance)
        #expect(changes.isEmpty)
        chat.receive(30, lines: 8)
        try await chat.standStill()
        #expect(try chat.distanceToEnd() > distance + 50)
        #expect(changes == [true])
        // The Mac counts a message only once it is so far below that its row is not built.
        try await chat.scrollUp(900)
        chat.receive(31, lines: 8)
        #expect(try await chat.button(ConversationUnread.newMessagesTitle(1)) != nil)
        #expect(changes == [true])
    }

    @Test("Jump to latest message leaves also when the report of the end is lost")
    func jumpWithLostReport() async throws {
        // The reports near the end are lost, up to and including the first one at the end: the
        // chat stands there and is told an older place, as seen on a busy Mac.
        var isLosing = false, lost = 0
        let chat = try Chat(at: 3) { viewport in
            guard isLosing, viewport.distanceToEnd <= JumpToLatest.showDistance else { return true }
            lost += 1
            isLosing = viewport.distanceToEnd > 12.5
            return false
        }
        defer { chat.close() }
        try await chat.standStill()
        let button = try #require(try await chat.button("Jump to latest message"))
        isLosing = true
        _ = button.accessibilityPerformPress?()
        try await chat.standStill()
        #expect(lost > 0 && !isLosing)
        #expect(try chat.distanceToEnd() <= 12.5)
        #expect(try await chat.button("Jump to latest message", tries: 1) == nil)
        chat.receive(30)
        try await chat.standStill()
        #expect(try chat.distanceToEnd() <= 14)
    }

    @Test("A key and the wheel stop the way to the latest message where it is", arguments: [false, true])
    func readerStopsTheJump(withWheel: Bool) async throws {
        var start: CGFloat = 0
        var event: CGFloat?
        var send: (() -> Void)?
        var pressed = ContinuousClock.now
        var isLate = false
        // The event comes with a report from the way there, in the first half of its 280 ms: a busy
        // Mac can take the chat to its end in one step, and then nothing is left to stop. Rows that
        // get their height bring the end about 60 pt nearer before the chat goes anywhere, so the
        // way counts from 300 pt on.
        let chat = try Chat(at: 3) { viewport in
            let distance = viewport.distanceToEnd
            if let sends = send, distance < start - 300 {
                send = nil
                if pressed.duration(to: .now) < .milliseconds(140) {
                    event = distance
                    sends()
                } else {
                    isLate = true
                }
            }
            return true
        }
        defer { chat.close() }
        try await chat.standStill()
        for attempt in 0..<4 where event == nil {
            if attempt > 0 { try await chat.scrollUp(start) }
            let button = try #require(try await chat.button("Jump to latest message"))
            // Looking for the button gives rows their height too.
            start = try chat.distanceToEnd()
            send = {
                #expect(throws: Never.self) {
                    if withWheel { try chat.turnWheel() } else { try chat.pressKey() }
                }
            }
            pressed = .now
            _ = button.accessibilityPerformPress?()
            try await chat.standStill()
            send = nil
        }
        if event == nil, isLate {
            withKnownIssue("This Mac is too busy to tell") {
                Issue.record("the chat was at its end before an event could come")
            }
            return
        }
        let distance = try #require(event, "the chat never reported a place on the way")
        let stopped = try chat.distanceToEnd()
        // In the first half of the time the chat goes about two thirds of the way.
        #expect(stopped > start / 4, "started at \(start), event at \(distance), stopped at \(stopped)")
    }

    @Test("A chat follows messages that arrive while the reader types")
    func typingWhileMessagesArrive() async throws {
        let chat = try Chat()
        defer { chat.close() }
        try await chat.standStill()
        for number in 30..<36 {
            chat.receive(number)
            for _ in 0..<4 {
                try await Task.sleep(for: .milliseconds(30))
                try chat.pressKey()
            }
        }
        try await chat.standStill()
        #expect(try chat.distanceToEnd() <= 14)
    }
}
#endif
