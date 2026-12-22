// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import AppKit
import SwiftUI

extension View {
    /// Runs `action` on a secondary click (right click or Control-click) on the view, leaving
    /// every other click, selection and drag to the view below: the Mac way into a message's
    /// actions, which open at the target like a context menu.
    func onMacSecondaryClick(_ action: @escaping () -> Void) -> some View {
        overlay(MacSecondaryClickCatcher(action: action))
    }
}

/// A transparent view that takes only secondary clicks.
private struct MacSecondaryClickCatcher: NSViewRepresentable {
    let action: () -> Void

    /// Makes the catcher.
    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.action = action
        return view
    }

    /// Keeps the latest action.
    func updateNSView(_ view: CatcherView, context: Context) {
        view.action = action
    }

    /// Hit-tests only for a secondary click, so primary clicks reach the content.
    final class CatcherView: NSView {
        var action: (() -> Void)?

        /// The view for a right click or Control-click, else nothing.
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent else { return nil }
            let secondary = event.type == .rightMouseDown
                || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
            return secondary ? super.hitTest(point) : nil
        }

        /// Opens the actions on a right click.
        override func rightMouseDown(with event: NSEvent) {
            action?()
        }

        /// Opens the actions on a Control-click.
        override func mouseDown(with event: NSEvent) {
            if event.modifierFlags.contains(.control) {
                action?()
            } else {
                super.mouseDown(with: event)
            }
        }
    }
}
#endif
