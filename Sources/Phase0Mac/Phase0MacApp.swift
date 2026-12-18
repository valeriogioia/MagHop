// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import AppKit
import Phase0UI
import SwiftUI

/// Mac preview of the Phase 0 screens, in a window the size of a phone.
@main
struct Phase0MacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    /// A single fixed-size window that hosts the shared root view.
    var body: some Scene {
        WindowGroup("MagHop") {
            Phase0RootView()
                .frame(width: 390, height: 760)
        }
        .windowResizability(.contentSize)
    }
}

/// Makes the app behave like a regular Mac app even though it runs without a bundle.
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Shows the app in the Dock and gives it a menu bar before its window is created.
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
    }

    /// Brings the window to the front so that it takes keyboard focus.
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    /// Quits the preview when its window is closed.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
#else
/// Placeholder entry point: the preview app exists only on macOS.
@main
enum Phase0MacUnavailable {
    /// Does nothing. The iOS app hosts `Phase0RootView` directly.
    static func main() {}
}
#endif
