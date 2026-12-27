// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore

/// Keeps the screen of an iPhone or iPad from locking by itself while `BackgroundActivityPolicy`
/// asks for it and at least one window of the app is active.
///
/// The app delegate reports the windows and passes what sets the system's idle timer. It is
/// called only on a change, so an app that runs in the background never touches the timer.
@MainActor
final class ScreenAwakeHolder: BackgroundActivityHolding {
    /// Sets whether the screen stays on.
    private let setStaysOn: @MainActor (Bool) -> Void
    /// Whether the policy asks to keep the screen on.
    private var isRequested = false
    /// The active windows (iPad may show several).
    private var activeWindows: Set<ObjectIdentifier> = []
    /// Whether the screen is kept on now.
    private(set) var isKeepingOn = false

    /// Creates a holder that calls `setStaysOn` on every change.
    init(setStaysOn: @escaping @MainActor (Bool) -> Void) {
        self.setStaysOn = setStaysOn
    }

    /// Keeps the screen on from now, or from when a window becomes active.
    func begin(reason: String) {
        isRequested = true
        update()
    }

    /// Lets the screen lock again.
    func end() {
        isRequested = false
        update()
    }

    /// Records that a window became active.
    func windowDidActivate(_ window: ObjectIdentifier) {
        activeWindows.insert(window)
        update()
    }

    /// Records that a window is no longer active, or gone.
    func windowDidLeave(_ window: ObjectIdentifier) {
        activeWindows.remove(window)
        update()
    }

    /// Passes a change on.
    private func update() {
        let staysOn = isRequested && !activeWindows.isEmpty
        guard staysOn != isKeepingOn else { return }
        isKeepingOn = staysOn
        setStaysOn(staysOn)
    }
}
