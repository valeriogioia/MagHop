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
    /// The conversation's minimum width in split view.
    static let conversationMinimum: CGFloat = 482
    /// The widest centered reading column.
    static let readingColumn: CGFloat = 820
    /// The widest message bubble.
    static let messageMaximum: CGFloat = 540
    /// The inspector's width.
    static let inspector: CGFloat = 282
    /// Below this window width the chats list collapses, with a temporary reveal.
    static let collapseSidebarBelow: CGFloat = 745
    /// Below this window width, with the list visible, details show as a temporary overlay.
    static let overlayInspectorBelow: CGFloat = 1_025
    /// The Settings window's initial size.
    static let settingsWindow = CGSize(width: 756, height: 542)
    /// A chat row's minimum height.
    static let chatRowMinimum: CGFloat = 63

    /// The avatar diameter of a chat row: 40 pt in Pop, 36 pt in Glass.
    static func rowAvatar(pop: Bool) -> CGFloat {
        pop ? 40 : 36
    }
}
#endif

#if os(macOS)
import AppKit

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
#endif
