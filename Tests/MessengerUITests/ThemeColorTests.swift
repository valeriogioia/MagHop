// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerUI
import SwiftUI
import Testing

/// The switch and selection colors of design/Implementation-review-2026-12-22.md, the filter
/// and the supporting text of design/Implementation-review-2026-12-23.md. On the main
/// actor: AppKit resolves its dynamic colors there.
@MainActor
@Suite("Theme colors")
struct ThemeColorTests {
    /// One row of the designer's table.
    struct Row: Sendable, CustomStringConvertible {
        let theme: MagHopTheme
        let scheme: ColorScheme
        let switchOn: UInt32
        let accent: UInt32

        /// The theme and the scheme.
        var description: String { "\(theme.rawValue) \(scheme == .dark ? "dark" : "light")" }
    }

    /// The table.
    nonisolated static let rows = [
        Row(theme: .pop, scheme: .light, switchOn: 0x0A32E5, accent: 0x0A32E5),
        Row(theme: .glass, scheme: .light, switchOn: 0x075AE9, accent: 0x075AE9),
        Row(theme: .pop, scheme: .dark, switchOn: 0x2777E9, accent: 0xA8BAFF),
        Row(theme: .glass, scheme: .dark, switchOn: 0x2777E9, accent: 0x80AEFF),
    ]

    /// The environment of a window in this theme and scheme.
    private func environment(_ row: Row) -> EnvironmentValues {
        var values = EnvironmentValues()
        values.magHopTheme = row.theme
        values.colorScheme = row.scheme
        return values
    }

    /// The 24-bit sRGB value of a color.
    private func rgb(_ color: Color, in environment: EnvironmentValues) -> UInt32 {
        let resolved = color.resolve(in: environment)
        return [resolved.red, resolved.green, resolved.blue].reduce(0) { $0 << 8 | UInt32(($1 * 255).rounded()) }
    }

    /// The WCAG contrast ratio of two 24-bit colors.
    private func contrast(_ first: UInt32, _ second: UInt32) -> Double {
        /// The relative luminance of a color.
        func luminance(_ rgb: UInt32) -> Double {
            zip([16, 8, 0], [0.2126, 0.7152, 0.0722]).reduce(0) { sum, part in
                let value = Double((rgb >> UInt32(part.0)) & 255) / 255
                return sum + part.1 * (value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4))
            }
        }
        let (a, b) = (luminance(first), luminance(second))
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    @Test("The switch track and the accent of each theme", arguments: rows)
    func table(row: Row) {
        let environment = environment(row)
        let palette = row.theme.palette(for: row.scheme)
        #expect(rgb(palette.switchOn, in: environment) == row.switchOn)
        #expect(rgb(palette.accent, in: environment) == row.accent)
        // Checkmarks, links and notes take the accent through the themed style.
        #expect(rgb(MagHopThemedStyle.accent.resolve(in: environment), in: environment) == row.accent)
    }

    @Test("The white thumb and the accent stand out", arguments: rows)
    func contrasts(row: Row) {
        let environment = environment(row)
        let surface = rgb(row.theme.palette(for: row.scheme).surface, in: environment)
        // 3:1 for the parts of a control, 4.5:1 for text.
        #expect(contrast(0xFFFFFF, row.switchOn) >= 3)
        #expect(contrast(row.accent, surface) >= 4.5)
        // Why the dark themes do not use the accent under the thumb.
        if row.scheme == .dark { #expect(contrast(0xFFFFFF, row.accent) < 3) }
    }

    @Test("Glass keeps the system hue behind white symbols and for the connection in progress")
    func glassFill() {
        let environment = environment(Self.rows[3])
        #expect(rgb(MagHopThemedStyle.accentFill.resolve(in: environment), in: environment) == rgb(MagHopStyle.accent, in: environment))
    }

    @Test("The selected filter in Dark: white on a deep fill, one for iPhone and one for iPad and Mac")
    func darkFilter() throws {
        let environment = environment(Self.rows[3])
        let text = rgb(MagHopTheme.glass.palette(for: .dark).filterSelectedText, in: environment)
        #expect(text == 0xFFFFFF)
        for (isPhone, fill) in [(true, UInt32(0x264D86)), (false, 0x22559C)] {
            let color = try #require(MagHopFilterChip.selectedFill(theme: .glass, scheme: .dark, isPhone: isPhone))
            #expect(rgb(color, in: environment) == fill)
            #expect(contrast(text, fill) >= 4.5)
        }
        // Pop keeps its cobalt, and Glass Light its outlined chip.
        for scheme in [ColorScheme.light, .dark] {
            let color = try #require(MagHopFilterChip.selectedFill(theme: .pop, scheme: scheme, isPhone: true))
            #expect(rgb(color, in: environment) == 0x0A32E5)
        }
        #expect(MagHopFilterChip.selectedFill(theme: .glass, scheme: .light, isPhone: true) == nil)
        // On iPhone Duo Glass fills it like the selected chat (design/duo, `--chosen`).
        for (scheme, fill) in [(ColorScheme.light, UInt32(0x145BBC)), (.dark, 0x22559C)] {
            let color = try #require(MagHopFilterChip.selectedFill(theme: .glass, scheme: scheme, isPhone: true, isDuo: true))
            #expect(rgb(color, in: environment) == fill)
        }
    }

    @Test("Supporting text on iPhone in Light is opaque and readable", arguments: [(MagHopTheme.pop, UInt32(0x525562)), (.glass, 0x475970)])
    func supportingText(theme: MagHopTheme, value: UInt32) throws {
        let color = try #require(theme.supportingText(scheme: .light, contrast: .standard, isPhone: true))
        let environment = environment(Row(theme: theme, scheme: .light, switchOn: 0, accent: 0))
        #expect(rgb(color, in: environment) == value)
        #expect(color.resolve(in: environment).opacity == 1)
        // The canvas, cards and incoming bubbles, the search field, and the card of a message
        // whose signature is invalid.
        let palette = theme.palette(for: .light)
        for background in [palette.canvas, palette.surface, palette.incoming, palette.fill, MagHopTone.badFill] {
            #expect(contrast(value, rgb(background, in: environment)) >= 4.5)
        }
        // Glass draws its screens on the system's grouped background.
        #expect(contrast(value, 0xF2F2F7) >= 4.5)
    }

    @Test("Supporting text stays the system's elsewhere", arguments: [MagHopTheme.pop, .glass])
    func systemSupportingText(theme: MagHopTheme) {
        #expect(theme.supportingText(scheme: .dark, contrast: .standard, isPhone: true) == nil)
        #expect(theme.supportingText(scheme: .light, contrast: .increased, isPhone: true) == nil)
        #expect(theme.supportingText(scheme: .light, contrast: .standard, isPhone: false) == nil)
        #expect(!MagHopDevice.isPhone)
    }
}
