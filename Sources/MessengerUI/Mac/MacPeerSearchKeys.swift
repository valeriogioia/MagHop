// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import AppKit
import MessengerCore
import SwiftUI

extension ActivePeerKey {
    /// The key of an event that the search answers before the window does: ⌘F, or ↓ or Escape
    /// without a modifier; nil for every other key. The arrow keys carry the function and keypad
    /// flags on their own.
    init?(keyCode: UInt16, characters: String? = nil, modifiers: NSEvent.ModifierFlags) {
        let held = modifiers.intersection([.command, .option, .control, .shift])
        if held == .command, characters?.lowercased() == "f" {
            self = .find
            return
        }
        guard held.isEmpty else { return nil }
        switch keyCode {
        case 125: self = .down
        case 53: self = .escape
        default: return nil
        }
    }
}

/// Reads ⌘F, ↓ and Escape before the window. The field editor would move the caret with ↓,
/// Escape is the shortcut of a sheet's Done, which runs before the focused view hears the key,
/// and the Edit menu may still show the command of the window that was in front before.
private struct MacPeerSearchKeyReader: NSViewRepresentable {
    let isEnabled: Bool
    let handle: (ActivePeerKey) -> Bool

    /// The invisible view in the window of the search.
    func makeNSView(context: Context) -> MacPeerSearchKeyView {
        let view = MacPeerSearchKeyView()
        view.isEnabled = isEnabled
        view.handle = handle
        return view
    }

    /// Keeps the action current.
    func updateNSView(_ view: MacPeerSearchKeyView, context: Context) {
        view.isEnabled = isEnabled
        view.handle = handle
    }

    /// Stops reading when the screen goes away.
    static func dismantleNSView(_ view: MacPeerSearchKeyView, coordinator: ()) {
        view.stop()
    }
}

/// An invisible view that owns the event monitor of its window.
final class MacPeerSearchKeyView: NSView {
    /// Whether the search is on the screen in front; otherwise every key is left alone.
    var isEnabled = true
    /// Answers a key; false leaves it to the window.
    var handle: (ActivePeerKey) -> Bool = { _ in false }
    private var monitor: Any?

    /// Reads while the view is in a window.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stop()
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.answers(event) else { return event }
            return nil
        }
    }

    /// Whether the search used the key. A key typed in another window (the popover of the
    /// choice, a sheet above this one) is not for it, nor one that an input method needs to
    /// finish a composition.
    private func answers(_ event: NSEvent) -> Bool {
        guard isEnabled, let window, event.window === window, window.attachedSheet == nil,
              (window.firstResponder as? NSTextView)?.hasMarkedText() != true,
              let key = ActivePeerKey(
                  keyCode: event.keyCode, characters: event.charactersIgnoringModifiers, modifiers: event.modifierFlags
              ) else { return false }
        return handle(key)
    }

    /// Stops reading.
    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

extension View {
    /// Lets the search of the active peers answer ⌘F, ↓ and Escape in this window while `isEnabled`;
    /// `handle` returns false for a key that keeps its usual meaning.
    func macPeerSearchKeys(isEnabled: Bool, handle: @escaping (ActivePeerKey) -> Bool) -> some View {
        background(MacPeerSearchKeyReader(isEnabled: isEnabled, handle: handle))
    }
}
#endif
