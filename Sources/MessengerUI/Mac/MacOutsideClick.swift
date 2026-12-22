// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import AppKit
import SwiftUI

/// Watches for clicks in the window behind a sheet. A sheet keeps them from its parent, so
/// nothing in the parent reacts to the click that closes the sheet.
private struct MacOutsideClickReader: NSViewRepresentable {
    let action: () -> Void

    /// The view that finds the sheet's window.
    func makeNSView(context: Context) -> MacOutsideClickView {
        let view = MacOutsideClickView()
        view.action = action
        return view
    }

    /// Keeps the action current.
    func updateNSView(_ view: MacOutsideClickView, context: Context) {
        view.action = action
    }

    /// Stops watching when the sheet goes away.
    static func dismantleNSView(_ view: MacOutsideClickView, coordinator: ()) {
        view.stop()
    }
}

/// An invisible view in the sheet that owns the event monitor.
final class MacOutsideClickView: NSView {
    var action: () -> Void = {}
    private var monitor: Any?

    /// Watches while the view is in a window.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stop()
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self, let sheet = self.window, let clicked = event.window,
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
    @ViewBuilder
    func macClosesOnOutsideClick(_ enabled: Bool = true, action: @escaping () -> Void) -> some View {
        if enabled {
            background(MacOutsideClickReader(action: action))
        } else {
            self
        }
    }
}
#endif
