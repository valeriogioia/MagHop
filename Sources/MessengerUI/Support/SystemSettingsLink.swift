// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Where a denied permission is turned back on: the app's page in the Settings app on iOS, the
/// matching Privacy & Security pane of System Settings on the Mac (audit 15).
enum SystemSettingsLink {
    /// Local Network, for a server on this network.
    case localNetwork
    /// Speech Recognition, for transcripts.
    case speechRecognition
    /// Touch ID or Face ID.
    case biometrics
    /// Microphone, for voice notes.
    case microphone
    /// Bluetooth, for a radio.
    case bluetooth

    /// The button title: "Open Settings" on iOS, "Open System Settings…" on the Mac.
    static var buttonTitle: LocalizedStringKey {
        #if os(macOS)
        "Open System Settings…"
        #else
        "Open Settings"
        #endif
    }

    /// The name of the place to send people to, for instructions in sentences.
    static var settingsName: String {
        #if os(macOS)
        "System Settings"
        #else
        "Settings"
        #endif
    }

    #if os(macOS)
    /// The System Settings pane of the destination.
    var url: URL? {
        switch self {
        case .localNetwork:
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork")
        case .speechRecognition:
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition")
        case .biometrics:
            URL(string: "x-apple.systempreferences:com.apple.Touch-ID-Settings.extension")
        case .microphone:
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
        case .bluetooth:
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth")
        }
    }
    #endif

    /// Opens the destination. On iOS every destination is the app's own Settings page.
    @MainActor
    func open() {
        #if canImport(UIKit)
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
        #elseif os(macOS)
        if let url {
            NSWorkspace.shared.open(url)
        }
        #endif
    }
}
