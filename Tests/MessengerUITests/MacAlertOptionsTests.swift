// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
@testable import MessengerUI
import Testing
import UserNotifications

/// Alerts that arrive while MagHop is the active app on the Mac.
@MainActor
struct MacAlertOptionsTests {
    /// A message already in sight shows no alert.
    @Test func silentWhileTheMainWindowIsInSight() {
        #expect(MacAppState.alertOptions(isConversationVisible: true).isEmpty)
    }

    /// With the main window hidden, minimized or closed, the alert shows as a banner.
    @Test func bannerWhileTheMainWindowIsOutOfSight() {
        let options = MacAppState.alertOptions(isConversationVisible: false)
        #expect(options.contains(.banner))
        #expect(options.contains(.list))
        #expect(options.contains(.sound))
    }
}
#endif
