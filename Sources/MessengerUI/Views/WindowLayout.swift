// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import SwiftUI

/// How the main screens share an iPad window (design/ipad/README.md, Window behavior). The
/// layout follows the available width in points after the system insets, never the device or
/// the orientation, so Split View, Stage Manager and an external display get the same rules.
///
/// - `stack`: below 780 pt or at accessibility text sizes. Chats pushes one conversation, as
///   on iPhone, and contact details are pushed over it.
/// - `columns`: 780 to 1,099 pt. Chats beside the conversation; contact details in a sheet.
/// - `inspector`: 1,100 pt and above. Chats, the conversation, and contact details in a 300 pt
///   trailing inspector when asked for.
///
/// iPhone always uses the navigation stack: the layout environment is nil there.
enum WindowLayout: Equatable, Sendable {
    case stack
    case columns
    case inspector

    /// The narrowest window with Chats and the conversation side by side.
    static let columnsWidth: CGFloat = 780
    /// The narrowest window with room for the trailing contact inspector.
    static let inspectorWidth: CGFloat = 1_100
    /// The width of Chats beside the conversation.
    static let sidebarWidth: CGFloat = 322
    /// The narrowest conversation beside Chats.
    static let minimumConversationWidth: CGFloat = 460
    /// The width of the contact inspector.
    static let inspectorColumnWidth: CGFloat = 300

    /// The layout for an available window width and the current text size.
    static func resolve(width: CGFloat, isAccessibilitySize: Bool) -> WindowLayout {
        guard !isAccessibilitySize, width >= columnsWidth else { return .stack }
        return width >= inspectorWidth ? .inspector : .columns
    }

    /// Whether Chats stays beside the conversation.
    var isSplit: Bool {
        self != .stack
    }

    /// The width of Chats in a window of `width` points, leaving the conversation its minimum.
    static func sidebarWidth(in width: CGFloat) -> CGFloat {
        max(0, min(sidebarWidth, width - minimumConversationWidth - 1))
    }
}

/// The reading area of a conversation (design/ipad/README.md): a centered 720 pt column, with
/// bubbles capped at 490 pt beside Chats. On iPhone the column is wider than the screen, and the
/// bubbles keep their 320 pt cap.
enum ConversationLayout {
    /// The widest reading area, centered in a wider conversation.
    static let readingWidth: CGFloat = 720
    /// The widest bubble on iPhone and in the iPad stack.
    static let compactBubbleWidth: CGFloat = 320
    /// The widest bubble beside Chats.
    static let splitBubbleWidth: CGFloat = 490

    /// The side margin of the conversation and the composer: 20 pt beside Chats, 16 pt in a
    /// single column as on iPhone.
    static func sideMargin(for layout: WindowLayout?) -> CGFloat {
        layout?.isSplit == true ? 20 : 16
    }

    /// The widest bubble for a window layout; nil is iPhone.
    static func bubbleWidth(for layout: WindowLayout?) -> CGFloat {
        layout?.isSplit == true ? splitBubbleWidth : compactBubbleWidth
    }

    /// Whether a bubble with a photo takes the tighter 12/5 pt corners: on iPhone (RM-084) and
    /// the Mac (desktop.css .bubble.picture), where `layout` is nil. The iPad keeps its 20 pt
    /// corners and rounds the photo instead (tablet.css .picture .mh-image).
    static func framesPhotos(in layout: WindowLayout?) -> Bool {
        layout == nil
    }

    /// The corner radius of a photo inside its bubble: 15 pt on iPad, 3 pt on the Mac, and none
    /// on iPhone, where the whole rectangular photo fits inside the bubble's corners.
    static func photoRadius(for layout: WindowLayout?) -> CGFloat {
        #if os(macOS)
        return 3
        #else
        return layout == nil ? 0 : 15
        #endif
    }
}

/// The main path cut into what each part of a split window shows. One path stays the single
/// source of truth in every layout, so a change of width moves the conversation, its pushed
/// screens, the contact details and an open sheet to their new places once, never as two copies.
///
/// - The conversation: the first route when it is a chat, with the screens pushed over it.
/// - The contact details of that chat, when they come right after it: the inspector or a sheet.
/// - A sheet: the first route opened from Chats that is not a chat (Settings, New chat, Contacts,
///   Add contact, Connection, Show my code, Profile), with the screens pushed inside it.
///
/// Connection opened from another screen, such as Delivery path of a contact, is pushed there:
/// a second sheet would open behind the first one.
struct SplitRoutes: Equatable {
    /// The conversation's route (`chat` or `chatMessage`), if a chat is selected.
    let conversation: MainRoute?
    /// The range of the path pushed over the conversation in its own column.
    let detail: Range<Int>
    /// The range of the contact details and what they pushed, if they are open beside the chat.
    let contact: Range<Int>?
    /// The range of the sheet's routes, if a sheet is open.
    let sheet: Range<Int>?

    /// The routes of the stack that holds the conversation beside Chats on iPhone Duo: the
    /// conversation first, with the screens pushed over it. Without a chat it is empty.
    var stacked: Range<Int> {
        conversation == nil ? 0..<0 : 0..<detail.upperBound
    }

    /// Whether the opened iPhone Duo shows Connection, Contacts or the review of a card on the whole
    /// display instead of a sheet (design/duo/README.md, Active peers and Saved contacts): they have
    /// two panes of their own.
    static func fillsDuo(_ path: [MainRoute]) -> Bool {
        guard let root = SplitRoutes(path: path).sheet.map({ path[$0.lowerBound] }) else { return false }
        return root == .connection || root == .contacts || root.hasOwnClose
    }

    /// Cuts `path` into the parts of a split window.
    init(path: [MainRoute]) {
        guard let first = path.first else {
            conversation = nil
            detail = 0..<0
            contact = nil
            sheet = nil
            return
        }
        guard let destination = first.conversationDestination else {
            // Opened from Chats with no chat selected, or a launch path: all of it in a sheet.
            conversation = nil
            detail = 0..<0
            contact = nil
            sheet = 0..<path.count
            return
        }
        conversation = first
        let sheetStart = path.indices.dropFirst().first { index in
            path[index].opensSheetBesideChats && (path[index] != .connection || index == 1)
        } ?? path.count
        sheet = sheetStart < path.count ? sheetStart..<path.count : nil
        if sheetStart > 1, path[1] == .contact(destination) {
            detail = 1..<1
            contact = 1..<sheetStart
        } else {
            detail = 1..<sheetStart
            contact = nil
        }
    }

    /// The destination of the selected chat, if any.
    var selectedDestination: Data? {
        conversation?.conversationDestination
    }
}

/// Where iPhone Duo shows Settings, New chat, the contact details and the other screens over a
/// conversation. Beside Chats they open in a sheet, in the single column they are pushed; and
/// they stay what they were when the device opens, closes or folds, until they are closed. So no
/// screen is built again, and what was typed in it, its step and its selection survive.
///
/// A pushed screen takes the whole opened display, as Connection always does, which has two
/// panes of its own (design/duo/README.md, Active peers).
struct DuoOverlayPlace: Equatable {
    /// Whether the open screens are in a sheet; nil while none is open.
    private var isInSheet: Bool?

    /// Whether `path` has a screen that a sheet can show.
    private static func hasOverlay(_ path: [MainRoute]) -> Bool {
        let routes = SplitRoutes(path: path)
        return routes.sheet != nil || routes.contact != nil
    }

    /// Follows the path in the present layout: called for every change of either.
    mutating func follow(_ path: [MainRoute], isSplit: Bool) {
        if !Self.hasOverlay(path) {
            isInSheet = nil
        } else if SplitRoutes.fillsDuo(path) {
            isInSheet = false
        } else if isInSheet == nil {
            isInSheet = isSplit
        }
    }

    /// Whether the screens over the conversation are in a sheet, in either layout.
    func usesSheet(_ path: [MainRoute], isSplit: Bool) -> Bool {
        Self.hasOverlay(path) && !SplitRoutes.fillsDuo(path) && (isInSheet ?? isSplit)
    }

    /// Whether the pushed screens take the opened display, in place of Chats and the
    /// conversation beside them.
    func fillsDisplay(_ path: [MainRoute], isSplit: Bool) -> Bool {
        isSplit && Self.hasOverlay(path) && !usesSheet(path, isSplit: isSplit)
    }
}

extension EnvironmentValues {
    /// Whether a sheet covers the conversation on iPhone Duo: its messages can't be seen, so they
    /// are not read.
    @Entry var isConversationCovered = false
}

extension MainRoute {
    /// The peer of a conversation route; nil for every other screen.
    var conversationDestination: Data? {
        switch self {
        case .chat(let destination), .chatMessage(let destination, _, _): destination
        default: nil
        }
    }

    /// Whether the route opens from Chats as a sheet over a split window.
    var opensSheetBesideChats: Bool {
        switch self {
        case .settings, .newChat, .addContact, .contacts, .connection, .myCard, .myProfile, .reviewSharedContact,
             .shareContact(_, inOwnSheet: true): true
        default: false
        }
    }

    /// Whether the screen has Close in its own bar, so its sheet adds no Done: Share contact and
    /// Review contact for a card.
    var hasOwnClose: Bool {
        switch self {
        case .shareContact, .reviewSharedContact: true
        default: false
        }
    }
}

/// Where each open conversation was being read, so that a change of window layout, which
/// rebuilds the conversation in its new place, reopens it at the same message and offset instead
/// of the first unread or the end. Only an armed restore is used: opening a chat from Chats keeps
/// today's first unread or latest message. iPhone Duo keeps the conversation itself instead, with
/// everything in it (see `HomeView.keptConversation`).
@MainActor
final class ConversationAnchors {
    /// The first message in view with its place, and whether the reader was at the end.
    typealias Anchor = ReadingPosition

    /// The latest anchor of each conversation on screen.
    private var anchors: [Data: Anchor] = [:]
    /// The conversations to reopen at their anchor once, with when the layout changed.
    private var armed: [Data: Date] = [:]
    /// The view that opened each conversation last and is still on screen, with whether it stood
    /// beside Chats.
    private var openings: [Data: (view: ObjectIdentifier, isSplit: Bool)] = [:]
    /// How long an armed restore waits for the rebuilt conversation; a later opening, such
    /// as a tap in Chats, opens as usual.
    private static let restoreWindow: TimeInterval = 2

    /// Records where a conversation is being read.
    func record(_ anchor: Anchor, for destination: Data) {
        anchors[destination] = anchor
    }

    /// Asks the next opening of the conversation with `destination` to restore its anchor.
    func armRestore(for destination: Data) {
        guard anchors[destination] != nil else { return }
        armed[destination] = Date()
    }

    /// Opens a conversation in a view, beside Chats or not.
    ///
    /// The new layout can build its conversation before it arms the restore. So a conversation that is
    /// still on screen in the other layout reopens where it is read, too.
    ///
    /// - Returns: The anchor to restore; nil opens as usual.
    func open(_ destination: Data, in view: AnyObject, isSplit: Bool) -> Anchor? {
        let isRebuilt = openings[destination].map { $0.isSplit != isSplit } ?? false
        openings[destination] = (ObjectIdentifier(view), isSplit)
        return takeRestore(for: destination) ?? (isRebuilt ? anchors[destination] : nil)
    }

    /// Forgets that a view has its conversation on screen, unless another one opened it since.
    func close(_ destination: Data, in view: AnyObject) {
        if openings[destination]?.view == ObjectIdentifier(view) {
            openings[destination] = nil
        }
    }

    /// The anchor to restore when the conversation opens, consumed once; nil opens as usual.
    func takeRestore(for destination: Data) -> Anchor? {
        guard let armedAt = armed.removeValue(forKey: destination),
              Date().timeIntervalSince(armedAt) < Self.restoreWindow else { return nil }
        return anchors[destination]
    }
}

/// The opaque selection of the iPad (design/ipad/README.md, Selected conversation) and of iPhone
/// Duo (design/duo/README.md, Selection and identity), for the selected chat and the selected
/// Settings pane: Pop's cobalt in both schemes, Glass's blue (#145BBC in Light, #22559C in Dark),
/// with white text. Translucent fills stay for controls.
enum PadSelection {
    /// The fill for a theme and color scheme.
    static func fill(theme: MagHopTheme, scheme: ColorScheme) -> Color {
        let palette = theme.palette(for: scheme)
        if theme == .pop {
            return scheme == .light ? palette.action : palette.outgoing
        }
        return scheme == .light ? palette.outgoing : MagHopPalette.color(0x22559C)
    }
}

/// Where VoiceOver focus goes back when a sheet or the contact details beside the conversation
/// close on iPad (design/ipad/README.md: dismissal restores focus to the opener). Each closing
/// is a new request, so closing the same sheet twice moves the focus twice.
struct PadFocusReturn: Equatable {
    /// The control that opened what closed.
    enum Target: Equatable {
        /// The plus in Chats (New chat, Add contact, Show my code).
        case plus
        /// The Settings gear in Chats.
        case settings
        /// Contacts beside the filters of Chats.
        case contacts
        /// The header of the conversation with this destination (contact details).
        case header(Data)
    }

    let target: Target
    /// Tells two closings of the same sheet apart.
    let id = UUID()

    /// The opener of a sheet with `root` as its first screen, if focus goes back to one.
    static func opener(ofSheet root: MainRoute) -> Target? {
        switch root {
        case .settings: .settings
        case .contacts: .contacts
        case .newChat, .addContact, .myCard: .plus
        default: nil
        }
    }
}

/// The window layout of the iPad; nil on iPhone and on the Mac.
private struct WindowLayoutKey: EnvironmentKey {
    static let defaultValue: WindowLayout? = nil
}

/// Shows or hides Chats beside the conversation; nil in the stack, on iPhone and on the Mac.
private struct ToggleSidebarKey: EnvironmentKey {
    static let defaultValue: (@MainActor () -> Void)? = nil
}

/// Whether contact details are in the iPad's inspector or contact sheet.
private struct ContactPaneKey: EnvironmentKey {
    static let defaultValue = false
}

/// Whether the selected conversation's contact details are open beside it on iPad.
private struct ContactPaneOpenKey: EnvironmentKey {
    static let defaultValue = false
}

/// The reading positions kept across layout changes; nil on iPhone and on the Mac.
private struct ConversationAnchorsKey: EnvironmentKey {
    static let defaultValue: ConversationAnchors? = nil
}

/// The latest focus return of the iPad split window; nil on iPhone and on the Mac.
private struct PadFocusReturnKey: EnvironmentKey {
    static let defaultValue: PadFocusReturn? = nil
}

extension EnvironmentValues {
    /// Where VoiceOver focus goes back after a sheet or the contact details closed beside the
    /// conversation on iPad; nil on iPhone, in the stack and on the Mac.
    var padFocusReturn: PadFocusReturn? {
        get { self[PadFocusReturnKey.self] }
        set { self[PadFocusReturnKey.self] = newValue }
    }

    /// The window layout of the iPad, set by the root; nil on iPhone and on the Mac.
    var windowLayout: WindowLayout? {
        get { self[WindowLayoutKey.self] }
        set { self[WindowLayoutKey.self] = newValue }
    }

    /// Shows or hides Chats beside the conversation on iPad; nil in the stack and on iPhone.
    var toggleSidebar: (@MainActor () -> Void)? {
        get { self[ToggleSidebarKey.self] }
        set { self[ToggleSidebarKey.self] = newValue }
    }

    /// Whether contact details are shown beside the conversation on iPad, in the 300 pt
    /// inspector or the contact sheet (`.mh-inspect` on the iPad boards), which use compact rows;
    /// false on iPhone, in the iPad stack and everywhere else.
    var isContactPane: Bool {
        get { self[ContactPaneKey.self] }
        set { self[ContactPaneKey.self] = newValue }
    }

    /// Whether the conversation's contact details are open beside it on iPad, in the
    /// inspector or the contact sheet, so the header's Info shows its selected state
    /// (`.chat-top .mh-icon.on` on the iPad boards); false on iPhone and everywhere else.
    var isContactPaneOpen: Bool {
        get { self[ContactPaneOpenKey.self] }
        set { self[ContactPaneOpenKey.self] = newValue }
    }

    /// The reading positions kept across iPad layout changes; nil on iPhone and on the Mac.
    var conversationAnchors: ConversationAnchors? {
        get { self[ConversationAnchorsKey.self] }
        set { self[ConversationAnchorsKey.self] = newValue }
    }
}

extension View {
    /// Adds a hardware keyboard shortcut on iPad only, leaving iPhone exactly as it was.
    func padKeyboardShortcut(_ key: KeyEquivalent, modifiers: EventModifiers = .command) -> some View {
        modifier(PadKeyboardShortcut(key: key, modifiers: modifiers))
    }
}

/// A keyboard shortcut applied only while the iPad window layout is set.
private struct PadKeyboardShortcut: ViewModifier {
    let key: KeyEquivalent
    let modifiers: EventModifiers
    @Environment(\.windowLayout) private var layout

    /// The content, with the shortcut on iPad.
    @ViewBuilder
    func body(content: Content) -> some View {
        if layout != nil {
            content.keyboardShortcut(key, modifiers: modifiers)
        } else {
            content
        }
    }
}

extension View {
    /// The side margins of what stands in a conversation across its full width: the reading
    /// column on the Mac (`MacConversationColumn`), 16 pt on iPhone and iPad.
    ///
    /// - Parameter besideAttach: Whether the content starts at the message field, past the
    ///   paperclip, on the Mac (desktop.css `.mac-compose .quoted` and `.tray`).
    func conversationMargins(besideAttach: Bool = false) -> some View {
        #if os(macOS)
        MacConversationColumn(leadingInset: besideAttach ? ComposerGeometry.attach + ComposerGeometry.gap : 0) { self }
        #else
        padding(.horizontal, 16)
        #endif
    }
}
