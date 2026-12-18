// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// The two appearance preferences of Settings → Appearance (`mvp-appearance` board): the visual
/// theme and the color scheme. Both are local to the device, independent of the identity, and
/// shared with iOS Settings → Apps → MagHop through `Settings.bundle`.
///
/// Each key falls back to its default on its own when it is missing or holds an unknown value,
/// so a broken theme never resets the color scheme and vice versa.
public struct AppearancePreferences: Equatable, Sendable {
    /// The visual theme: Pop (the default) or Glass (the original look).
    public enum Theme: String, CaseIterable, Sendable {
        case pop
        case glass

        /// The user defaults key, written by the app and by iOS Settings.
        public static let key = "maghop.theme"
        /// The theme of a fresh install, and of a missing or unknown value.
        public static let fallback = Theme.pop

        /// The theme stored under `key`, or `fallback` when the value is missing or unknown.
        ///
        /// - Parameter storedValue: The raw value read from the user defaults.
        public init(storedValue: Any?) {
            self = (storedValue as? String).flatMap(Theme.init(rawValue:)) ?? Self.fallback
        }

        /// The option's name, as in Settings and in the summary.
        public var title: String {
            switch self {
            case .pop: "Pop"
            case .glass: "Glass"
            }
        }
    }

    /// The color scheme: follow the device (the default), or force Light or Dark.
    public enum ColorSchemeChoice: String, CaseIterable, Sendable {
        case system
        case light
        case dark

        /// The user defaults key. It predates the themes and is kept so that a choice made
        /// before the upgrade survives it.
        public static let key = "reticulum.appearance"
        /// The color scheme of a fresh install, and of a missing or unknown value.
        public static let fallback = ColorSchemeChoice.system

        /// The choice stored under `key`, or `fallback` when the value is missing or unknown.
        ///
        /// - Parameter storedValue: The raw value read from the user defaults.
        public init(storedValue: Any?) {
            self = (storedValue as? String).flatMap(ColorSchemeChoice.init(rawValue:)) ?? Self.fallback
        }

        /// The option's name. System stays "System" even while the device is in Dark.
        public var title: String {
            switch self {
            case .system: "System"
            case .light: "Light"
            case .dark: "Dark"
            }
        }
    }

    /// The visual theme.
    public var theme: Theme
    /// The color scheme.
    public var colorScheme: ColorSchemeChoice

    /// Creates preferences from explicit values; the defaults are Pop and System.
    public init(theme: Theme = .fallback, colorScheme: ColorSchemeChoice = .fallback) {
        self.theme = theme
        self.colorScheme = colorScheme
    }

    /// Parses the raw stored values, each falling back independently.
    ///
    /// - Parameters:
    ///   - themeValue: The value stored under `Theme.key`, if any.
    ///   - colorSchemeValue: The value stored under `ColorSchemeChoice.key`, if any.
    public init(themeValue: Any?, colorSchemeValue: Any?) {
        theme = Theme(storedValue: themeValue)
        colorScheme = ColorSchemeChoice(storedValue: colorSchemeValue)
    }

    /// Reads both preferences from the user defaults.
    ///
    /// - Parameter defaults: The defaults to read, normally `.standard`.
    public init(defaults: UserDefaults) {
        self.init(
            themeValue: defaults.object(forKey: Theme.key),
            colorSchemeValue: defaults.object(forKey: ColorSchemeChoice.key)
        )
    }

    /// The value of the Appearance row in Settings, for example "Pop · System".
    public var summary: String {
        "\(theme.title) · \(colorScheme.title)"
    }
}
