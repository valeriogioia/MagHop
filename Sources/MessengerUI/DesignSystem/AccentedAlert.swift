// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(iOS)
import SwiftUI

/// A system alert whose default button is filled with the app's accent on iPhone and iPad.
///
/// The system fills it with the UIKit tint, which is the accent of the asset catalog, and would draw
/// its label in the SwiftUI tint on top. So the alert gets the accent as its UIKit tint and no SwiftUI
/// tint, and the screen under it keeps its own. The label is always white: in the dark appearance of
/// Pop, where the accent is too light for that, the blue of the switches takes its place.
struct AccentedAlert<Alert: ViewModifier>: ViewModifier {
    /// What presents the alert.
    let alert: Alert
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    /// The app's accent.
    private var accent: Color {
        theme == .pop ? theme.palette(for: scheme).accent : MagHopStyle.accent
    }

    /// The fill of the default button.
    private var fill: Color {
        theme == .pop ? theme.palette(for: scheme).switchOn : MagHopStyle.accent
    }

    /// The screen with its alert.
    func body(content: Content) -> some View {
        content
            .tint(accent)
            .modifier(alert)
            .tint(nil)
            .onChange(of: fill, initial: true) {
                UIView.appearance(whenContainedInInstancesOf: [UIAlertController.self]).tintColor = UIColor(fill)
            }
    }
}
#endif
