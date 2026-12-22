// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import SwiftUI

/// The app's switch: the system one with the theme's `switchOn` track when it is on. The white
/// thumb needs a deeper fill than the accent of text on a dark panel (design/README.md →
/// Implementation review). The thumb, the value VoiceOver reads and the accessibility variants
/// stay the system's.
struct MagHopSwitchStyle: ToggleStyle {
    /// The system switch with the theme's track.
    func makeBody(configuration: Configuration) -> some View {
        MagHopSwitch(configuration: configuration)
    }
}

/// The switch of `MagHopSwitchStyle`, a view so that it follows the theme and the color scheme.
private struct MagHopSwitch: View {
    let configuration: ToggleStyleConfiguration

    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    /// The switch with its label.
    var body: some View {
        Toggle(configuration)
            .toggleStyle(.switch)
            .tint(theme.palette(for: scheme).switchOn)
    }
}

extension View {
    /// Gives a `Toggle` the app's switch. Set it on every `Toggle` itself: a style set at the
    /// root of a window does not reach its sheets, such as Settings on iPad. On the Mac the
    /// full-row style of Settings and of the sheets (`MacSettingsSwitches`) draws the switch,
    /// and a toggle elsewhere keeps the platform's form.
    @ViewBuilder
    func magHopSwitch() -> some View {
        #if os(macOS)
        self
        #else
        toggleStyle(MagHopSwitchStyle())
        #endif
    }
}
