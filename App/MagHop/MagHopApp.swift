// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerUI
import SwiftUI

/// The iOS app: a shell around the messenger screens of the Swift package.
///
/// Launch arguments for development and automated runs (for example `--mock-engine`) are
/// described in `MessengerLaunchOptions`. The delegate keeps working while no window is
/// shown, for example when the system launches the app for Background App Refresh.
@main
struct MagHopApp: App {
    /// Background App Refresh, send on close, and local notifications (see
    /// `MessengerAppDelegate`).
    @UIApplicationDelegateAdaptor(MessengerAppDelegate.self) private var appDelegate

    /// A single window that hosts the messenger's root view.
    var body: some Scene {
        WindowGroup {
            MessengerRootView()
        }
    }
}
