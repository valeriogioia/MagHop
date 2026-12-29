// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import AppKit

/// Tells when the reader takes over from a scroll that the app started: with the wheel, the
/// trackpad or, if asked, the keyboard. The event goes on to its view.
@MainActor
final class MacScrollStop {
    private var monitor: Any?

    /// Calls `stop` at the first of these events, until `end`.
    init(atKeys: Bool, stop: @escaping @MainActor () -> Void) {
        monitor = NSEvent.addLocalMonitorForEvents(matching: atKeys ? [.scrollWheel, .keyDown] : .scrollWheel) { event in
            MainActor.assumeIsolated {
                // Once: the wheel scrolls on from here.
                guard self.monitor != nil else { return }
                self.end()
                stop()
            }
            return event
        }
    }

    /// Stops listening.
    func end() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
#endif
