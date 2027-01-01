// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import MessengerCore
import SwiftUI

/// The fields of Add server, Edit server and the server of Connection in a Mac Settings pane
/// (`hostFields` in design/macos/network.js): the address with the 91 pt port beside it, the
/// optional name below, and the hint of a local server.
struct MacServerFields: View {
    @Binding var host: String
    @Binding var port: String
    @Binding var name: String
    let hostError: String?
    let portError: String?
    let nameError: String?
    /// Whether the address is on the local network.
    let isLocal: Bool

    /// The fields; the reasons of the first line go below it, across its whole width.
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                LabeledInputField(label: "Server address", text: $host, prompt: "node.example", kind: .host, error: hostError, showsPaneError: false)
                LabeledInputField(label: "Port", text: $port, prompt: String(AppSettings.defaultPort), kind: .port, error: portError, showsPaneError: false)
                    .frame(width: 91)
            }
            if let hostError {
                SettingsPaneError(text: hostError)
                    .accessibilityLabel("Server address: \(hostError)")
            }
            if let portError {
                SettingsPaneError(text: portError)
                    .accessibilityLabel("Port: \(portError)")
            }
            LabeledInputField(label: "Name (optional)", text: $name, prompt: "For example, Home", error: nameError)
            if isLocal {
                Text("For this local server, join the same network.")
                    .magHopSettingsNote()
            }
        }
    }
}

/// Remove server?, Remove last server? and Remove radio? on the Mac (`remove` panel of the `connection`
/// board in design/macos/network.js): what stays, then Cancel and the destructive action. Esc cancels
/// and Return never confirms.
struct MacRemoveSheet: View {
    let title: String
    let message: String
    /// The words on the destructive button.
    let action: LocalizedStringKey
    /// Removes the server or the radio.
    let remove: () -> Void
    /// Closes the sheet.
    let close: () -> Void

    /// The title, the message and the actions.
    var body: some View {
        MacSettingsPanel(title: title) {
            MacSettingsPanelNote(text: message)
        } actions: {
            Button("Cancel", action: close)
                .buttonStyle(.macPanel(.plain))
                .keyboardShortcut(.cancelAction)
            Button(action, role: .destructive) {
                close()
                remove()
            }
            .buttonStyle(.macPanel(.danger))
        }
    }
}
#endif
