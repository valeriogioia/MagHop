// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerUI
import SwiftUI
import Testing

/// The colors of the conversation as its views read them from the environment, on the devices
/// that have always had them: iPhone, iPad and the Mac.
@MainActor
@Suite("Conversation colors")
struct ConversationColorsTests {
    /// A theme in a color scheme.
    struct Look: Sendable, CustomTestStringConvertible {
        let theme: MagHopTheme
        let scheme: ColorScheme

        /// The name in the results.
        var testDescription: String { "\(theme.rawValue) \(scheme == .dark ? "dark" : "light")" }

        static let all = MagHopTheme.allCases.flatMap { theme in
            [ColorScheme.light, .dark].map { Look(theme: theme, scheme: $0) }
        }
    }

    /// The colors by role, resolved with their opacity as they are drawn.
    private func resolved(_ colors: ConversationColors, in environment: EnvironmentValues) -> [String: Color.Resolved] {
        [
            "outgoingFill": colors.outgoingFill, "outgoingText": colors.outgoingText,
            "outgoingSecondary": colors.outgoingSecondary, "incomingFill": colors.incomingFill,
            "incomingEdge": colors.incomingEdge, "incomingText": colors.incomingText, "accent": colors.accent,
            "accentTile": colors.accentTile, "action": colors.action, "actionText": colors.actionText,
            "disabledFill": colors.disabledFill, "disabledText": colors.disabledText,
            "controlGlyph": colors.controlGlyph, "hairline": colors.hairline, "header": colors.header,
            "headerText": colors.headerText, "chipFill": colors.chipFill,
            "outgoingTile": colors.outgoingTile(glassOpacity: 0.2),
        ].mapValues { $0.resolve(in: environment) }
    }

    /// The colors these devices have in `look`, written out so that no change of the roles passes
    /// unseen. Glass takes the system colors that the app always had.
    private func expected(_ look: Look) -> [String: Color] {
        let dark = look.scheme == .dark
        let rgb = MagHopPalette.color
        guard look.theme == .pop else {
            #if os(macOS)
            let (outgoing, action) = (rgb(dark ? 0x204D8E : 0x145BBC), rgb(0x164FB2))
            #else
            let (outgoing, action) = (MagHopStyle.accent, MagHopStyle.accent)
            #endif
            return [
                "outgoingFill": outgoing, "outgoingText": .white, "outgoingSecondary": .white.opacity(0.9),
                "incomingFill": MagHopSurface.systemGroup, "incomingEdge": .secondary.opacity(0.2), "incomingText": .primary,
                "accent": MagHopStyle.accent, "accentTile": MagHopTone.infoFill, "action": action, "actionText": .white,
                "disabledFill": .secondary.opacity(0.15), "disabledText": .secondary, "controlGlyph": MagHopStyle.accent,
                "hairline": .secondary.opacity(0.2), "header": .clear, "headerText": .primary, "chipFill": .clear,
                "outgoingTile": .white.opacity(0.2),
            ]
        }
        let outgoingText = rgb(dark ? 0xFFFFFF : 0x101114)
        let line = rgb(dark ? 0x41434C : 0xD9D9DF)
        let ink = rgb(dark ? 0xFAFAFA : 0x101114)
        return [
            "outgoingFill": rgb(dark ? 0x0A32E5 : 0xDDFF29), "outgoingText": outgoingText,
            "outgoingSecondary": outgoingText.opacity(dark ? 0.85 : 0.75), "incomingFill": rgb(dark ? 0x2B2C33 : 0xFFFFFF),
            "incomingEdge": rgb(dark ? 0x33343B : 0x17171B), "incomingText": ink, "accent": rgb(dark ? 0xA8BAFF : 0x0A32E5),
            "accentTile": rgb(dark ? 0x252F55 : 0xE9EDFF), "action": rgb(dark ? 0xDDFF29 : 0x0A32E5),
            "actionText": rgb(dark ? 0x101114 : 0xFFFFFF), "disabledFill": line, "disabledText": rgb(dark ? 0xBEC1CE : 0x525562),
            "controlGlyph": ink, "hairline": line, "header": rgb(dark ? 0x101114 : 0x0A32E5), "headerText": rgb(0xFFFFFF),
            "chipFill": rgb(dark ? 0x1D1E23 : 0xFFFFFF), "outgoingTile": outgoingText.opacity(dark ? 0.2 : 0.1),
        ]
    }

    @Test("The environment has the colors of the theme and scheme around a view", arguments: Look.all)
    func environment(look: Look) {
        var environment = EnvironmentValues()
        environment.magHopTheme = look.theme
        environment.colorScheme = look.scheme
        let expected = expected(look).mapValues { $0.resolve(in: environment) }
        #expect(resolved(environment.conversationColors, in: environment) == expected)
        #expect(environment.conversationColors.incomingEdgeWidth == 1)
        #expect(environment.conversationColors.isPop == (look.theme == .pop))
        #expect(environment.conversationColors.isDark == (look.scheme == .dark))
    }

    @Test("Without a theme around it, a view has the colors of Pop Light")
    func defaults() {
        let environment = EnvironmentValues()
        let expected = expected(Look(theme: .pop, scheme: environment.colorScheme))
        #expect(resolved(environment.conversationColors, in: environment) == expected.mapValues { $0.resolve(in: environment) })
    }
}
