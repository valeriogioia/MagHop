// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import Testing

/// Parsing of the theme and color scheme preferences (`maghop.theme`, `reticulum.appearance`)
/// and the summary of the Appearance row.
@Suite struct AppearancePreferencesTests {
    /// The keys are those of the designer's Settings.bundle.
    @Test func keysMatchTheSettingsBundle() {
        #expect(AppearancePreferences.Theme.key == "maghop.theme")
        #expect(AppearancePreferences.ColorSchemeChoice.key == "reticulum.appearance")
    }

    /// A fresh install is Pop and System.
    @Test func missingValuesUseTheDefaults() {
        let preferences = AppearancePreferences(themeValue: nil, colorSchemeValue: nil)
        #expect(preferences.theme == .pop)
        #expect(preferences.colorScheme == .system)
        #expect(preferences == AppearancePreferences())
    }

    /// Every value that iOS Settings and the app write is read back.
    @Test func knownValuesAreRead() {
        #expect(AppearancePreferences.Theme(storedValue: "pop") == .pop)
        #expect(AppearancePreferences.Theme(storedValue: "glass") == .glass)
        #expect(AppearancePreferences.ColorSchemeChoice(storedValue: "system") == .system)
        #expect(AppearancePreferences.ColorSchemeChoice(storedValue: "light") == .light)
        #expect(AppearancePreferences.ColorSchemeChoice(storedValue: "dark") == .dark)
    }

    /// Unknown strings, other types and other cases fall back to the defaults.
    @Test func unknownValuesFallBack() {
        for value: Any in ["", "Pop", "GLASS", "neon", " glass", 1, true, Data([0x70])] {
            #expect(AppearancePreferences.Theme(storedValue: value) == .pop)
        }
        for value: Any in ["", "Dark", "auto", "light ", 2, false, ["dark"]] {
            #expect(AppearancePreferences.ColorSchemeChoice(storedValue: value) == .system)
        }
    }

    /// A broken key never resets the other one.
    @Test func eachKeyFallsBackIndependently() {
        let badTheme = AppearancePreferences(themeValue: "neon", colorSchemeValue: "dark")
        #expect(badTheme.theme == .pop)
        #expect(badTheme.colorScheme == .dark)
        let badScheme = AppearancePreferences(themeValue: "glass", colorSchemeValue: 42)
        #expect(badScheme.theme == .glass)
        #expect(badScheme.colorScheme == .system)
    }

    /// The preferences are read from the user defaults, as iOS Settings writes them.
    @Test func readsFromUserDefaults() throws {
        let suite = "AppearancePreferencesTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(AppearancePreferences(defaults: defaults) == AppearancePreferences(theme: .pop, colorScheme: .system))
        defaults.set("glass", forKey: "maghop.theme")
        defaults.set("light", forKey: "reticulum.appearance")
        #expect(AppearancePreferences(defaults: defaults) == AppearancePreferences(theme: .glass, colorScheme: .light))
        // An override from before the themes survives the upgrade, with the default theme.
        defaults.removeObject(forKey: "maghop.theme")
        defaults.set("dark", forKey: "reticulum.appearance")
        #expect(AppearancePreferences(defaults: defaults) == AppearancePreferences(theme: .pop, colorScheme: .dark))
    }

    /// The Appearance row shows both choices; System stays "System" whatever the device shows.
    @Test func summaryNamesBothChoices() {
        #expect(AppearancePreferences().summary == "Pop · System")
        #expect(AppearancePreferences(theme: .pop, colorScheme: .light).summary == "Pop · Light")
        #expect(AppearancePreferences(theme: .glass, colorScheme: .dark).summary == "Glass · Dark")
        #expect(AppearancePreferences(theme: .glass, colorScheme: .system).summary == "Glass · System")
    }

    /// The options are offered in the designer's order: Pop then Glass; System, Light, Dark.
    @Test func optionsAreInTheDesignOrder() {
        #expect(AppearancePreferences.Theme.allCases.map(\.title) == ["Pop", "Glass"])
        #expect(AppearancePreferences.ColorSchemeChoice.allCases.map(\.title) == ["System", "Light", "Dark"])
    }
}
