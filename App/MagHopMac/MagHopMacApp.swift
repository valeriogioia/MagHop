// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerUI
import SwiftUI

/// The Mac app: a shell around the Mac scenes of the Swift package (one main window and the
/// Settings window, see `MagHopMacScenes`).
///
/// The same launch arguments as the iOS app apply in debug builds (for example
/// `--mock-engine`), see `MessengerLaunchOptions`. The delegate keeps the app running, and
/// receiving, after the window closes, and reconnects on wake.
@main
struct MagHopMacApp: App {
    /// Keeps the app alive without a window and reconnects on wake (see `MagHopMacAppDelegate`).
    @NSApplicationDelegateAdaptor(MagHopMacAppDelegate.self) private var appDelegate

    /// The main window, Settings and the menus.
    var body: some Scene {
        MagHopMacScenes()
    }
}
