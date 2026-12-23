// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import SwiftUI

/// The color roles of the Mac layout (design/macos/MagHopMacKit.swift), filled in by the app's
/// cross-platform palette, so Pop and Glass in Light and Dark need no colors of their own.
protocol MagHopMacRoles {
    var canvas: Color { get }
    var ink: Color { get }
    var muted: Color { get }
    var header: Color { get }
    var headerText: Color { get }
    var chatsTitle: Color { get }
    var softAccent: Color { get }
    var accent: Color { get }
    var incoming: Color { get }
    var edge: Color { get }
    var outgoing: Color { get }
    var outgoingText: Color { get }
}

/// The palette adapter of the handoff: the app palette provides every Mac role.
extension MagHopPalette: MagHopMacRoles {}

/// The Mac layout's sizes in points (design/macos/README.md, Native layout).
enum MacLayout {
    /// The window's initial size where it fits.
    static let initialWindow = CGSize(width: 1_240, height: 756)
    /// The window's minimum size.
    static let minimumWindow = CGSize(width: 540, height: 500)
    /// The chats sidebar: minimum, ideal and maximum width.
    static let sidebarMinimum: CGFloat = 260
    static let sidebarIdeal: CGFloat = 310
    static let sidebarMaximum: CGFloat = 400
    /// Below this sidebar width the plus menu sits on the row of the Chats title, so the status
    /// below has the full width.
    static let compactStatusBelow: CGFloat = 309.5
    /// The conversation's minimum width in split view.
    static let conversationMinimum: CGFloat = 482
    /// The widest centered reading column.
    static let readingColumn: CGFloat = 820
    /// Up to this conversation width, what stands above the message field starts at the
    /// column's edge instead of the field's.
    static let narrowConversation: CGFloat = 490
    /// The widest message bubble.
    static let messageMaximum: CGFloat = 540
    /// The widest photo in a message.
    static let photoMaximum: CGFloat = 310
    /// The gap between a bubble and its Reply and More, shown under the pointer.
    static let hoverActionsGap: CGFloat = 5
    /// How far below the bubble's top Reply and More start.
    static let hoverActionsTop: CGFloat = 4
    /// The diameter of Reply and of More, which touch each other.
    static let hoverActionSize: CGFloat = 28
    /// The room beside the widest message for Reply and More (56 pt) and their gap.
    static let hoverActionsRoom: CGFloat = 64
    /// The inspector's width.
    static let inspector: CGFloat = 282
    /// Below this window width the chats list collapses, with a temporary reveal.
    static let collapseSidebarBelow: CGFloat = 745
    /// Below this window width, with the list visible, details show as a temporary overlay.
    static let overlayInspectorBelow: CGFloat = 1_025
    /// The Settings window's initial size.
    static let settingsWindow = CGSize(width: 756, height: 542)
    /// The Settings navigation column, with the 7 pt inset around the sidebar surface.
    static let settingsSidebar: CGFloat = 202
    /// A chat row's minimum height.
    static let chatRowMinimum: CGFloat = 63

    /// The top leading corner of Reply and More: beside the painted bubble, whatever stands below
    /// it, with the nearest one `hoverActionsGap` outside its edge.
    ///
    /// - Parameters:
    ///   - bubble: The frame of the bubble.
    ///   - count: How many of the two are offered.
    ///   - leading: Whether they stand on the leading side: our messages.
    static func hoverActionsOrigin(bubble: CGRect, count: Int, leading: Bool) -> CGPoint {
        CGPoint(
            x: leading ? bubble.minX - hoverActionsGap - CGFloat(count) * hoverActionSize : bubble.maxX + hoverActionsGap,
            y: bubble.minY + hoverActionsTop
        )
    }

    /// The avatar diameter of a chat row: 40 pt in Pop, 36 pt in Glass.
    static func rowAvatar(pop: Bool) -> CGFloat {
        pop ? 40 : 36
    }
}
#endif

#if os(macOS)
import AppKit

/// Where the chats list is scrolled, kept without drawing the list again at every step.
@MainActor
final class MacListScroll {
    /// The offset and the content height of the list, in points.
    struct Geometry: Equatable, Sendable {
        var offset: CGFloat = 0
        var height: CGFloat = 0
        /// The room below the last chat.
        static let bottomInset: CGFloat = 8

        /// The offset that keeps the chats at the top edge in place after `old` became `new`, or
        /// nil when nothing has to move: at the top of the list the newest chat shows.
        ///
        /// Every chat row is as tall as the others. The three rows from the top edge are asked,
        /// because one of them may be the chat that moved up.
        func offset<ID: Equatable>(keepingPlaceFrom old: [ID], to new: [ID]) -> CGFloat? {
            guard offset > 1, !old.isEmpty else { return nil }
            let row = (height - Self.bottomInset) / CGFloat(old.count)
            guard row > 0 else { return nil }
            let first = Int(offset / row)
            let shifts = (first..<first + 3).compactMap { index in
                old.indices.contains(index) ? new.firstIndex(of: old[index]).map { $0 - index } : nil
            }
            guard let shift = shifts.min(by: { abs($0) < abs($1) }), shift != 0 else { return nil }
            return max(0, offset + CGFloat(shift) * row)
        }
    }

    /// The latest geometry.
    var geometry = Geometry()
}

/// Gives the chats list its ideal 310 pt width the first time the window opens. The split view
/// starts a new window at the list's minimum and then remembers the width the user chooses
/// (separately from the collapsed state); this only sets the first width, never a remembered one.
struct MacInitialSidebarWidth: NSViewRepresentable {
    /// The defaults key under which the split view remembers its column frames.
    static let autosaveKey = "NSSplitView Subview Frames main, SidebarNavigationSplitView"

    /// A placeholder view that finds the window's split view once it is in a window.
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        guard UserDefaults.standard.object(forKey: Self.autosaveKey) == nil else { return view }
        DispatchQueue.main.async { [weak view] in
            guard let root = view?.window?.contentView, let split = Self.splitView(in: root) else { return }
            split.setPosition(MacLayout.sidebarIdeal, ofDividerAt: 0)
        }
        return view
    }

    /// Nothing changes later.
    func updateNSView(_ nsView: NSView, context: Context) {}

    /// The first split view under `view`, depth first.
    private static func splitView(in view: NSView) -> NSSplitView? {
        if let split = view as? NSSplitView {
            return split
        }
        for subview in view.subviews {
            if let split = splitView(in: subview) {
                return split
            }
        }
        return nil
    }
}
/// The paired fills of the Mac's selection and primary actions (design/macos/README.md,
/// Surface and selection; UI-review-2026-12-21.md, 16-17), with white text on each.
enum MacFill {
    /// The selected chat, filter and Settings section: cobalt in Pop, `#145BBC` / `#22559C`
    /// in Glass Light / Dark.
    static func selection(_ theme: MagHopTheme, _ scheme: ColorScheme) -> Color {
        MagHopPalette.color(theme == .pop ? 0x0A32E5 : (scheme == .dark ? 0x22559C : 0x145BBC))
    }

    /// The secondary text on `selection`.
    static let selectionSecondary = MagHopPalette.color(0xE3EAFF)

    /// The fill of Glass's primary actions (+, Send): `#164FB2` in both schemes. Pop keeps its
    /// lime + and its palette action.
    static let glassAction = MagHopPalette.color(0x164FB2)

    /// The selected category of Shared in chat: cobalt in Pop, `#155AC1` in Glass.
    static func sharedSelection(_ theme: MagHopTheme) -> Color {
        MagHopPalette.color(theme == .pop ? 0x0A32E5 : 0x155AC1)
    }

    /// The count on a selected Shared in chat category, its fill and its ink: Pop's lime with
    /// `#141519`; Glass `#1455BD` on `#E6EFFC` (Light) or `#AFCEFF` on `#263E63` (Dark).
    static func sharedCount(_ theme: MagHopTheme, _ scheme: ColorScheme) -> (fill: Color, ink: Color) {
        let color = MagHopPalette.color
        if theme == .pop { return (color(0xDDFF29), color(0x141519)) }
        return scheme == .dark ? (color(0x263E63), color(0xAFCEFF)) : (color(0xE6EFFC), color(0x1455BD))
    }
}
#endif
