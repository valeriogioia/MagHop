// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import AppKit
@testable import MessengerCore
@testable import MessengerUI
import RNSKit
import SwiftUI
import Testing

/// Connection on the Mac: the line under the status, and a search field that never moves.
@MainActor
@Suite(.serialized)
struct MacConnectionTests {
    private static let retryAt = Date(timeIntervalSince1970: 1_800_000_000)

    /// Every state of the connection, with a short and a long status.
    private static let phases: [ConnectionPhase] = [
        .off, .connecting, .delayed(until: retryAt, reason: ConnectionStatus.publicHubDelayReason), .connected,
        .lost(retryAt: retryAt, reason: ConnectionStatus.pausedReason), .lost(retryAt: nil, reason: "refused"),
        .unreachable(retryAt: retryAt, reason: ConnectionStatus.hubBlockedReason), .localNetworkDenied,
    ]

    /// The line has the count, Connect, or Retry now with the time of the next attempt.
    @Test func lines() {
        let next = ConnectionPhase.nextAttemptText(at: Self.retryAt)
        #expect(MacConnectionLine(phase: .connected, connected: 1, total: 2) == .count("1 of 2 servers connected"))
        #expect(MacConnectionLine(phase: .connected, connected: 1, total: 1) == .count("1 server connected"))
        #expect(MacConnectionLine(besideRadioConnected: 1, total: 1) == .count("1 of 1 TCP server connected"))
        #expect(MacConnectionLine(besideRadioConnected: 1, total: 2) == .count("1 of 2 TCP servers connected"))
        #expect(MacConnectionLine(besideRadioConnected: 0, total: 1) == .count("Radio only · 0 of 1 TCP server connected"))
        #expect(MacConnectionLine.tcpCount(connected: 0, total: 1) == .count("0 of 1 TCP server connected"))
        #expect(MacConnectionLine(phase: .off, connected: 0, total: 2) == .connect)
        #expect(MacConnectionLine(phase: .localNetworkDenied, connected: 0, total: 1) == .systemSettings)
        for phase in [ConnectionPhase.lost(retryAt: Self.retryAt, reason: ""), .unreachable(retryAt: Self.retryAt, reason: "")] {
            #expect(MacConnectionLine(phase: phase, connected: 0, total: 2) == .retry(next: next, isTrying: false))
            #expect(MacConnectionLine.title(of: phase, now: Self.retryAt) == "Waiting to retry")
        }
        #expect(
            MacConnectionLine(phase: .lost(retryAt: nil, reason: ""), connected: 0, total: 1)
                == .retry(next: "Retrying now…", isTrying: true)
        )
        #expect(MacConnectionLine.title(of: .off, now: Self.retryAt) == "Disconnected")
    }

    /// "Next attempt at 09:49.", in the time of the device.
    @Test func nextAttempt() throws {
        let rome = try #require(TimeZone(identifier: "Europe/Rome"))
        #expect(ConnectionPhase.nextAttemptText(at: Self.retryAt, timeZone: rome) == "Next attempt at 09:00.")
        #expect(ConnectionPhase.nextAttemptText(at: nil) == "Retrying now…")
    }

    /// The state is as tall in every phase, also where a narrow Settings window wraps the line.
    @Test(arguments: [330, 384, 546, 700] as [CGFloat])
    func stateKeepsItsHeight(width: CGFloat) {
        var heights: Set<CGFloat> = []
        for phase in Self.phases {
            for isAnnounced in [false, true] {
                let hero = MacConnectionHero(
                    title: MacConnectionLine.title(of: phase, now: Self.retryAt.addingTimeInterval(-25)),
                    line: MacConnectionLine(phase: phase, connected: 1, total: 3), tone: MagHopTone(phase), serverCount: 3,
                    isAnnounced: isAnnounced, canAnnounce: true, connect: {}, retry: {}, openSystemSettings: {}, announce: {}
                )
                let host = NSHostingController(rootView: hero)
                heights.insert(host.sizeThatFits(in: CGSize(width: width, height: 1_000)).height)
            }
        }
        #expect(heights.count == 1, "\(heights)")
        #expect(heights.first ?? 0 >= MacConnectionHero.lineHeight + 22)
    }

    /// Connection in a window that is never shown, with the people of the search boards.
    @MainActor
    private final class Pane {
        let model: MessengerModel
        let stack = MacConnectionStackState()
        private let window: NSWindow
        private let directory: URL

        /// Opens Connection connected to two servers, `size` large.
        init(size: CGSize) throws {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent("maghop-connection-\(UUID().uuidString)")
            let engine = MockMessengerEngine(ownDestination: Data(repeating: 99, count: 16))
            model = MessengerModel(engine: engine, store: try MessengerStore(directory: directory))
            window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            connect()
            let now = Date()
            for peer in DemoNetwork.searchPeers {
                model.handle(.peer(peer.announcement(now: now)))
                let heardAt = now.addingTimeInterval(-TimeInterval(peer.heardSecondsAgo))
                model.handle(.heard(destination: peer.destination, server: model.engineServers[0].id, at: heardAt))
            }
            window.contentView = NSHostingView(rootView: MacConnectionStack(model: model, stack: stack))
        }

        /// Every server is connected.
        func connect() {
            for server in model.engineServers { model.handle(.serverStatus(id: server.id, .connected)) }
            model.handle(.connection(.connected))
        }

        /// Lets SwiftUI follow the last change.
        func settle() async throws {
            for _ in 0..<4 {
                window.contentView?.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(60))
            }
        }

        /// Waits until `condition` holds, for up to 30 seconds on a busy Mac.
        func settle(until condition: () -> Bool) async throws {
            let start = ContinuousClock.now
            while !condition(), ContinuousClock.now - start < .seconds(30) {
                window.contentView?.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(50))
            }
        }

        /// The search field; nil while there is none.
        var field: NSTextField? { Self.views(NSTextField.self, in: window.contentView).first { $0.isEditable } }

        /// The top of the field in the window.
        var fieldTop: CGFloat? { field.map { $0.convert($0.bounds, to: nil).maxY } }

        /// Types words in the field, as the keyboard does.
        func type(_ words: String) throws {
            let field = try #require(field)
            window.makeFirstResponder(field)
            try #require(field.currentEditor() as? NSTextView).insertText(words, replacementRange: NSRange(location: 0, length: 0))
        }

        /// Scrolls the pane to its end, and tells how far that is.
        func scrollToEnd() -> CGFloat {
            guard let scroll = Self.views(NSScrollView.self, in: window.contentView).max(by: { $0.frame.height < $1.frame.height }),
                  let document = scroll.documentView else { return 0 }
            let end = max(0, document.frame.height - scroll.contentView.bounds.height)
            scroll.contentView.scroll(to: CGPoint(x: 0, y: end))
            scroll.reflectScrolledClipView(scroll.contentView)
            return end
        }

        /// The views of a kind inside `view`.
        private static func views<Kind: NSView>(_ kind: Kind.Type, in view: NSView?) -> [Kind] {
            guard let view else { return [] }
            return (view as? Kind).map { [$0] } ?? view.subviews.flatMap { views(kind, in: $0) }
        }

        /// Takes the window down and deletes its data.
        func close() {
            window.contentView = nil
            try? FileManager.default.removeItem(at: directory)
        }
    }

    /// Back from New chat finds the same words, selection and place in the list, whatever was typed
    /// in New chat; a conversation opened there ends the search.
    @Test(arguments: [false, true])
    func returnFromNewChat(opensConversation: Bool) async throws {
        let pane = try Pane(size: CGSize(width: 594, height: 420))
        defer { pane.close() }
        PeerSearchBoard.requested = .newFromPeers
        defer { PeerSearchBoard.requested = nil }
        try await pane.settle(until: { pane.field != nil && pane.scrollToEnd() > 60 })
        #expect(pane.scrollToEnd() > 60)
        var top: CGFloat?
        try await pane.settle(until: {
            if pane.stack.path.isEmpty { top = pane.fieldTop }
            return pane.stack.newChat.isOpen
        })
        #expect(pane.stack.path == [.newChatSearch(NewChatSearch("Robin"))])
        #expect(pane.stack.path.newChatBackTitle == "Back to Connection")
        // New chat starts with the same words in a field of its own.
        try await pane.settle(until: { pane.field?.stringValue == "Robin" && pane.fieldTop != top })
        #expect(pane.fieldTop != top)
        try pane.type("X")
        try await pane.settle()
        if opensConversation { pane.stack.newChat.openedConversation() }
        pane.stack.path.removeNewChatSearch()
        let words = opensConversation ? "" : "Robin"
        try await pane.settle(until: {
            pane.fieldTop == top && pane.field?.stringValue == words
                && (opensConversation || pane.field?.currentEditor() != nil)
        })
        #expect(!pane.stack.newChat.isOpen)
        #expect(pane.field?.stringValue == words)
        #expect(pane.fieldTop == top)
        if !opensConversation { #expect(pane.field?.currentEditor() != nil) }
    }

    /// The Back of New chat names the screen below it, and leaves New chat with what is over it.
    @Test func newChatStep() {
        let words = MainRoute.newChatSearch(NewChatSearch("Robin"))
        let server = MainRoute.serverDetail(UUID())
        var path: [MainRoute] = [server, words, .newChat]
        #expect(path.newChatBackTitle == "Back to Server details")
        path.removeNewChatSearch()
        #expect(path == [server])
        path.removeNewChatSearch()
        #expect(path == [server])
        #expect([words].newChatBackTitle == "Back to Connection")
    }

    /// The selection of the field comes back as it was, cut to the words that are there.
    @Test func selectionReturns() throws {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 200, height: 60), styleMask: .titled, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let field = NSTextField(string: "Robin")
        window.contentView?.addSubview(field)
        let selection = MacSearchSelection()
        window.makeFirstResponder(field)
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.setSelectedRange(NSRange(location: 1, length: 3))
        selection.note(editor, in: window)
        // Another editor, and one that lost the keyboard, change nothing.
        selection.note(NSTextView(), in: window)
        window.makeFirstResponder(nil)
        selection.note(editor, in: window)
        #expect(!selection.restore(in: window))
        window.makeFirstResponder(field)
        #expect(selection.restore(in: window))
        #expect((window.firstResponder as? NSTextView)?.selectedRange() == NSRange(location: 1, length: 3))
        field.stringValue = "Ro"
        #expect(selection.restore(in: window))
        #expect((window.firstResponder as? NSTextView)?.selectedRange() == NSRange(location: 1, length: 1))
    }

    /// New chat opened from Chats is a sheet of its own, which a click outside still closes.
    @Test func newChatFromChatsKeepsItsDismissal() {
        #expect(MacSheet.newChat.closesOnOutsideClick)
        #expect(MacSheet.newChat.width == 440)
    }

    /// The field and its words stay in place while the connection pauses, ends and comes back.
    @Test func fieldStaysWhileTheConnectionChanges() async throws {
        let pane = try Pane(size: CGSize(width: 594, height: 760))
        defer { pane.close() }
        try await pane.settle(until: { pane.field != nil })
        let top = try #require(pane.fieldTop)
        try pane.type("0101")
        try await pane.settle()
        #expect(pane.fieldTop == top)
        PeerSearchBoard.pauseServers(of: pane.model)
        try await pane.settle()
        #expect(pane.fieldTop == top)
        pane.model.handle(.connection(.disconnected))
        try await pane.settle()
        #expect(pane.fieldTop == top)
        #expect(pane.field?.stringValue == "0101")
        pane.connect()
        try await pane.settle()
        #expect(pane.fieldTop == top)
    }

    /// A small window scrolled to its end shows the same while the people leave the list.
    @Test func fieldStaysInAScrolledWindow() async throws {
        let pane = try Pane(size: CGSize(width: 594, height: 420))
        defer { pane.close() }
        try await pane.settle(until: { pane.field != nil })
        try pane.type("0")
        try await pane.settle(until: { pane.scrollToEnd() > 0 })
        #expect(pane.scrollToEnd() > 0)
        try await pane.settle()
        let top = try #require(pane.fieldTop)
        pane.model.handle(.connection(.disconnected))
        try await pane.settle()
        #expect(pane.fieldTop == top)
    }
}

/// The navigation stack of Connection in a test.
@MainActor
@Observable
private final class MacConnectionStackState {
    var path: [MainRoute] = []
    let newChat = MacNewChatReturn()
}

/// Connection in its stack, as a Settings pane shows it.
private struct MacConnectionStack: View {
    let model: MessengerModel
    @Bindable var stack: MacConnectionStackState

    /// The stack.
    var body: some View {
        NavigationStack(path: $stack.path) {
            ConnectionOverviewView(model: model, openChats: {}, editServer: {}, chooseServer: {})
                .macRouteDestinations(model: model, path: $stack.path)
        }
        .environment(\.magHopSettingsPane, true)
        .environment(\.macNewChatReturn, stack.newChat)
        .onChange(of: stack.path) { _, path in stack.newChat.follow(path) }
    }
}
#endif
