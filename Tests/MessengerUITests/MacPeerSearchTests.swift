// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import AppKit
import Foundation
import MessengerCore
@testable import MessengerUI
import Testing

/// The keyboard of the active peer search on the Mac, and what it carries to New chat.
@MainActor
struct MacPeerSearchTests {
    /// Only ⌘F, a plain ↓ and a plain Escape are read before the window; the arrow keys carry
    /// flags of their own.
    @Test func keys() {
        #expect(ActivePeerKey(keyCode: 125, modifiers: [.function, .numericPad]) == .down)
        #expect(ActivePeerKey(keyCode: 53, modifiers: []) == .escape)
        #expect(ActivePeerKey(keyCode: 53, modifiers: .capsLock) == .escape)
        #expect(ActivePeerKey(keyCode: 126, modifiers: [.function, .numericPad]) == nil)
        #expect(ActivePeerKey(keyCode: 36, modifiers: []) == nil)
        #expect(ActivePeerKey(keyCode: 3, characters: "f", modifiers: .command) == .find)
        #expect(ActivePeerKey(keyCode: 3, characters: "f", modifiers: []) == nil)
        // Search Chats (⇧⌘F) and Enter Full Screen (⌃⌘F).
        #expect(ActivePeerKey(keyCode: 3, characters: "F", modifiers: [.command, .shift]) == nil)
        #expect(ActivePeerKey(keyCode: 3, characters: "f", modifiers: [.command, .control]) == nil)
    }

    /// The editing shortcuts of a text field (⌥↓, ⇧↓, ⌘↓) and ⌘Esc keep their meaning.
    @Test(arguments: [NSEvent.ModifierFlags.command, .option, .shift, .control])
    func shortcutsAreLeftAlone(modifier: NSEvent.ModifierFlags) {
        #expect(ActivePeerKey(keyCode: 125, modifiers: [modifier, .function, .numericPad]) == nil)
        #expect(ActivePeerKey(keyCode: 53, modifiers: modifier) == nil)
    }

    /// ⌘F belongs to the search offered last. A screen that goes away takes back only its own.
    @Test func findBelongsToTheScreenInFront() {
        let state = MacAppState()
        var focused: [String] = []
        let connection = MacPeerSearchTarget(id: UUID()) { focused.append("connection") }
        #expect(connection.title == "Search Active Peers")
        let server = MacPeerSearchTarget(id: UUID()) { focused.append("server") }
        #expect(state.peerSearch == nil)
        state.offerPeerSearch(connection)
        state.offerPeerSearch(server)
        state.withdrawPeerSearch(connection.id)
        state.peerSearch?.focus()
        #expect(focused == ["server"])
        state.withdrawPeerSearch(server.id)
        #expect(state.peerSearch == nil)
    }

    /// The same words asked for twice open New chat twice.
    @Test func newChatRequests() {
        let state = MacAppState()
        state.showNewChat(NewChatSearch("Robin"))
        #expect(state.newChatRequest?.search.fieldText == "Robin")
        #expect(state.newChatRequest?.sequence == 1)
        state.showNewChat(NewChatSearch("Robin"))
        #expect(state.newChatRequest?.sequence == 2)
    }

    /// A window that opens with the search leaves the focus to itself instead of its text field.
    /// A view that it chose on its own stays.
    @Test func opensWithoutFocus() {
        func window(chosen: ((NSView) -> NSView)? = nil) -> NSWindow {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: .titled, backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            let content = NSView(frame: window.contentLayoutRect)
            let field = NSTextField(frame: NSRect(x: 10, y: 10, width: 100, height: 22))
            content.addSubview(field)
            window.contentView = content
            if let chosen { window.initialFirstResponder = chosen(field) }
            content.addSubview(MacUnfocusedOpeningView())
            return window
        }
        let plain = window()
        #expect(plain.initialFirstResponder === plain.contentView)
        let chosen = window { $0 }
        #expect(chosen.initialFirstResponder is NSTextField)
    }

    /// Results that become fewer never shrink the sheet while the search goes on.
    @Test func searchKeepsTheSheet() {
        #expect(MacSheetHeight.fitting(content: 520, current: 700, tallest: 1_000, keepsHeight: true) == 700)
        #expect(MacSheetHeight.fitting(content: 700, current: 700, tallest: 1_000) == 700)
    }
}
#endif
