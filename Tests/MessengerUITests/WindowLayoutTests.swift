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

    /// The new layout can open the conversation before it arms the restore, while the old view is on screen.
    @MainActor
    @Test func anchorsRestoreInTheOtherLayout() {
        let anchors = ConversationAnchors(), stacked = ConversationReading(), beside = ConversationReading()
        let anchor = ConversationAnchors.Anchor(id: AnyHashable(UUID()), isNearBottom: false)
        #expect(anchors.open(maya, in: stacked, isSplit: false) == nil)
        anchors.record(anchor, for: maya)
        // The same layout builds it again: it opens as usual.
        #expect(anchors.open(maya, in: stacked, isSplit: false) == nil)
        #expect(anchors.open(luca, in: beside, isSplit: true) == nil)
        #expect(anchors.open(maya, in: beside, isSplit: true) == anchor)
        // The old view goes only now; the new one is still on screen.
        anchors.close(maya, in: stacked)
        #expect(anchors.open(maya, in: stacked, isSplit: false) == anchor)
        // Closed, and opened later in the other layout: as usual.
        anchors.close(maya, in: stacked)
        #expect(anchors.open(maya, in: beside, isSplit: true) == nil)
    }

    /// Connection opened from the contact's Delivery path is pushed there: a second sheet would
    /// open behind the contact sheet.
    @Test func connectionFromContactDetailsStaysInTheContact() {
        let server = UUID()
        let routes = SplitRoutes(path: [.chat(maya), .contact(maya), .deliveryPath(maya), .connection, .serverDetail(server)])
        #expect(routes.contact == 1..<5)
        #expect(routes.sheet == nil)
        // From Chats it is still a sheet of its own.
        #expect(SplitRoutes(path: [.chat(maya), .connection, .serverDetail(server)]).sheet == 1..<3)
        #expect(SplitRoutes(path: [.connection]).sheet == 0..<1)
    }
}

/// A screen over the conversation stays pushed or in its sheet while iPhone Duo opens and closes,
/// so it is never built again and what was typed in it survives.
@Suite("iPhone Duo screens over a conversation")
struct DuoOverlayPlaceTests {
    private let maya = Data(repeating: 0xEE, count: 16)

    /// The place after following `path` through a list of layouts (true: Chats beside the chat).
    private func place(_ path: [MainRoute], through layouts: [Bool]) -> DuoOverlayPlace {
        var place = DuoOverlayPlace()
        for isSplit in layouts { place.follow(path, isSplit: isSplit) }
        return place
    }

    /// Pushed on the closed device, a screen fills the opened display and never becomes a sheet.
    @Test(arguments: [
        [MainRoute.addContact], [.settings, .privacy], [.myProfile], [.servers],
    ])
    func pushedScreensStayPushed(path: [MainRoute]) {
        let place = place(path, through: [false, true])
        #expect(!place.usesSheet(path, isSplit: true))
        #expect(place.fillsDisplay(path, isSplit: true))
        #expect(!place.fillsDisplay(path, isSplit: false))
    }

    /// The contact details of a chat follow the same rule, in both directions.
    @Test func contactDetailsStayWhereTheyOpened() {
        let path: [MainRoute] = [.chat(maya), .contact(maya)]
        #expect(place(path, through: [false, true]).fillsDisplay(path, isSplit: true))
        let opened = place(path, through: [true, false])
        #expect(opened.usesSheet(path, isSplit: false))
        #expect(opened.usesSheet(path, isSplit: true))
        #expect(!opened.fillsDisplay(path, isSplit: true))
    }

    /// A chat opened with Show in chat from pushed details stays the only one on screen, with a
    /// voice recording in it.
    @Test func showInChatStaysOneConversation() {
        let path: [MainRoute] = [
            .chat(maya), .contact(maya), .sharedInChat(maya), .chatMessage(maya, UUID(), query: ""),
        ]
        let place = place(path, through: [false, true])
        #expect(!place.usesSheet(path, isSplit: true))
        #expect(place.fillsDisplay(path, isSplit: true))
    }

    /// Back at the conversation the next screen opens in the way of the present layout.
    @Test func closingForgetsThePlace() {
        var place = place([.chat(maya), .contact(maya)], through: [false, true])
        place.follow([.chat(maya)], isSplit: true)
        #expect(!place.fillsDisplay([.chat(maya)], isSplit: true))
        #expect(!place.usesSheet([.chat(maya)], isSplit: true))
        #expect(place.usesSheet([.chat(maya), .settings], isSplit: true))
        #expect(!place.usesSheet([.chat(maya), .settings], isSplit: false))
    }

    /// Connection has the whole opened display wherever it was opened.
    @Test func connectionAlwaysFillsTheDisplay() {
        let path: [MainRoute] = [.chat(maya), .connection]
        for layouts in [[true], [false, true], [true, false, true]] {
            #expect(place(path, through: layouts).fillsDisplay(path, isSplit: true))
            #expect(!place(path, through: layouts).usesSheet(path, isSplit: false))
        }
    }

    /// The search takes the keyboard back once, and not after another field took it.
    @MainActor
    @Test func searchTakesTheKeyboardBackOnce() {
        let list = ChatsListState()
        list.isSearchFocused = true
        #expect(list.takesSearchBack(isShown: true))
        #expect(!list.takesSearchBack(isShown: true))
        // Closed on a conversation, the search is over: opening later leaves the composer alone.
        list.isSearchFocused = true
        #expect(!list.takesSearchBack(isShown: false))
        #expect(!list.takesSearchBack(isShown: true))
    }
}
