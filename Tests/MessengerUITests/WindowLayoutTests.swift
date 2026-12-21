// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerUI
import Testing

@Suite("iPad window layout")
struct WindowLayoutTests {
    private let maya = Data(repeating: 0xEE, count: 16)
    private let luca = Data(repeating: 0x75, count: 16)

    /// The breakpoints of design/ipad/README.md, checked on both sides.
    @Test func widthBreakpoints() {
        #expect(WindowLayout.resolve(width: 320, isAccessibilitySize: false) == .stack)
        #expect(WindowLayout.resolve(width: 779, isAccessibilitySize: false) == .stack)
        #expect(WindowLayout.resolve(width: 780, isAccessibilitySize: false) == .columns)
        #expect(WindowLayout.resolve(width: 1_099, isAccessibilitySize: false) == .columns)
        #expect(WindowLayout.resolve(width: 1_100, isAccessibilitySize: false) == .inspector)
        #expect(WindowLayout.resolve(width: 1_376, isAccessibilitySize: false) == .inspector)
    }

    /// Accessibility text sizes always use the single stack.
    @Test func accessibilitySizesUseTheStack() {
        #expect(WindowLayout.resolve(width: 1_376, isAccessibilitySize: true) == .stack)
        #expect(WindowLayout.resolve(width: 900, isAccessibilitySize: true) == .stack)
    }

    /// Chats keeps 322 pt while the conversation keeps at least 460 pt.
    @Test func sidebarLeavesTheConversationItsMinimum() {
        #expect(WindowLayout.sidebarWidth(in: 1_194) == 322)
        #expect(WindowLayout.sidebarWidth(in: 780) == 319)
        #expect(WindowLayout.sidebarWidth(in: 780) + WindowLayout.minimumConversationWidth < 780)
    }

    /// Bubbles keep 320 pt on iPhone and in the stack, 490 pt beside Chats.
    @Test func bubbleWidths() {
        #expect(ConversationLayout.bubbleWidth(for: nil) == 320)
        #expect(ConversationLayout.bubbleWidth(for: .stack) == 320)
        #expect(ConversationLayout.bubbleWidth(for: .columns) == 490)
        #expect(ConversationLayout.bubbleWidth(for: .inspector) == 490)
    }

    /// No chat selected: nothing beside Chats, and a screen opened from Chats is a sheet.
    @Test func routesWithoutAChat() {
        let empty = SplitRoutes(path: [])
        #expect(empty.conversation == nil)
        #expect(empty.sheet == nil)
        let settings = SplitRoutes(path: [.settings, .appearance])
        #expect(settings.conversation == nil)
        #expect(settings.sheet == 0..<2)
    }

    /// The contact details right after their chat go to the inspector or the sheet, with what
    /// they pushed; any other screen is pushed over the conversation.
    @Test func contactDetailsBesideTheirChat() {
        let routes = SplitRoutes(path: [.chat(maya), .contact(maya), .deliveryPath(maya)])
        #expect(routes.selectedDestination == maya)
        #expect(routes.detail.isEmpty)
        #expect(routes.contact == 1..<3)
        #expect(routes.sheet == nil)

        let info = SplitRoutes(path: [.chat(maya), .messageInfo(maya, nil)])
        #expect(info.detail == 1..<2)
        #expect(info.contact == nil)

        let other = SplitRoutes(path: [.chat(maya), .contact(luca)])
        #expect(other.contact == nil)
        #expect(other.detail == 1..<2)
    }

    /// A sheet opened over the selected chat keeps the chat selected.
    @Test func sheetOverTheSelectedChat() {
        let routes = SplitRoutes(path: [.chat(maya), .settings, .privacy])
        #expect(routes.selectedDestination == maya)
        #expect(routes.detail == 1..<1)
        #expect(routes.sheet == 1..<3)
    }

    /// A search result opens the conversation at its message, selected like the chat.
    @Test func searchResultIsTheConversation() {
        let id = UUID()
        let routes = SplitRoutes(path: [.chatMessage(maya, id, query: "trail")])
        #expect(routes.selectedDestination == maya)
        #expect(routes.sheet == nil)
    }

    /// Profile from the Chats footer opens in a sheet over the selected chat, like Settings.
    @Test @MainActor func profileOpensInASheet() {
        let routes = SplitRoutes(path: [.chat(maya), .myProfile])
        #expect(routes.selectedDestination == maya)
        #expect(routes.sheet == 1..<2)
        #expect(PadSettingsView.isPane(.myProfile))
        #expect(PadSettingsView.isPane(.identitySettings))
        #expect(!PadSettingsView.isPane(.settings))
    }

    /// Margins: 20 pt beside Chats, 16 pt in a single column and on iPhone.
    @Test func sideMargins() {
        #expect(ConversationLayout.sideMargin(for: nil) == 16)
        #expect(ConversationLayout.sideMargin(for: .stack) == 16)
        #expect(ConversationLayout.sideMargin(for: .columns) == 20)
        #expect(ConversationLayout.sideMargin(for: .inspector) == 20)
    }

    #if DEBUG
    /// The debug window size for screenshots: WIDTHxHEIGHT within bounds, else ignored.
    @Test func windowSizeArgument() {
        let wide = MessengerLaunchOptions(arguments: ["--window-size", "1194x834"]).windowSize
        #expect(wide?.width == 1_194)
        #expect(wide?.height == 834)
        #expect(MessengerLaunchOptions(arguments: ["--window-size", "1194"]).windowSize == nil)
        #expect(MessengerLaunchOptions(arguments: ["--window-size", "10x10"]).windowSize == nil)
        #expect(MessengerLaunchOptions(arguments: []).windowSize == nil)
    }
    #endif

    /// A reading position is restored once, and only after a layout change armed it.
    @MainActor
    @Test func anchorsRestoreOnceWhenArmed() {
        let anchors = ConversationAnchors()
        #expect(anchors.takeRestore(for: maya) == nil)
        anchors.armRestore(for: maya)
        #expect(anchors.takeRestore(for: maya) == nil)
        let anchor = ConversationAnchors.Anchor(id: AnyHashable(UUID()), isNearBottom: false)
        anchors.record(anchor, for: maya)
        #expect(anchors.takeRestore(for: maya) == nil)
        anchors.armRestore(for: maya)
        #expect(anchors.takeRestore(for: luca) == nil)
        #expect(anchors.takeRestore(for: maya) == anchor)
        #expect(anchors.takeRestore(for: maya) == nil)
    }
}
