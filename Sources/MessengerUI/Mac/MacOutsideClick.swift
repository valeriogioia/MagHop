// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import AppKit
import SwiftUI

/// Watches for clicks in the window behind a sheet. A sheet keeps them from its parent, so
/// nothing in the parent reacts to the click that closes the sheet.
private struct MacOutsideClickReader: NSViewRepresentable {
    let isEnabled: Bool
    let action: () -> Void

    /// The view that finds the sheet's window.
    func makeNSView(context: Context) -> MacOutsideClickView {
        let view = MacOutsideClickView()
        view.isEnabled = isEnabled
        view.action = action
        return view
    }

    /// Keeps the action current.
    func updateNSView(_ view: MacOutsideClickView, context: Context) {
        view.isEnabled = isEnabled
        view.action = action
    }

    /// Stops watching when the sheet goes away.
    static func dismantleNSView(_ view: MacOutsideClickView, coordinator: ()) {
        view.stop()
    }
}

/// An invisible view in the sheet that owns the event monitor.
final class MacOutsideClickView: NSView {
    /// Whether a click outside closes the sheet now; otherwise the click is left alone.
    var isEnabled = true
    var action: () -> Void = {}
    private var monitor: Any?

    /// Watches while the view is in a window.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stop()
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self, self.isEnabled, let sheet = self.window, let clicked = event.window,
                  Self.closes(clickIn: clicked, at: event.locationInWindow, sheet: sheet) else { return event }
            self.action()
            return nil
        }
    }

    /// Whether a click closes `sheet`: in the content of its parent window, not in the parent's
    /// title bar (which moves the window) nor while another sheet covers this one.
    static func closes(clickIn clicked: NSWindow, at point: NSPoint, sheet: NSWindow) -> Bool {
        sheet.attachedSheet == nil && clicked === sheet.sheetParent && clicked.contentLayoutRect.contains(point)
    }

    /// Stops watching.
    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

extension View {
    /// Runs `action` when the user clicks the window behind this sheet. For sheets that hold
    /// nothing the user could lose.
    ///
    /// `enabled` may change while the sheet is open: the view stays the same one, so the sheet
    /// keeps its navigation and its state.
    func macClosesOnOutsideClick(_ enabled: Bool = true, action: @escaping () -> Void) -> some View {
        background(MacOutsideClickReader(isEnabled: enabled, action: action))
    }
}
#endif
