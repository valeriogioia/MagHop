// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

@testable import MessengerUI
import SwiftUI
import Testing

@Suite("The background behind the actions at the bottom of a page")
struct BottomActionsBackgroundTests {
    /// Opaque with Reduce Transparency and from the first accessibility size on.
    @Test @MainActor func opacity() {
        #expect(BottomActionsBackground.opacity(reducesTransparency: false, typeSize: .large) < 1)
        #expect(BottomActionsBackground.opacity(reducesTransparency: false, typeSize: .xxxLarge) < 1)
        #expect(BottomActionsBackground.opacity(reducesTransparency: true, typeSize: .large) == 1)
        #expect(BottomActionsBackground.opacity(reducesTransparency: false, typeSize: .accessibility1) == 1)
        #expect(BottomActionsBackground.opacity(reducesTransparency: false, typeSize: .accessibility5) == 1)
    }
}
