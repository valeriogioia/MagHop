// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import SwiftUI

/// The form that collects the node address and starts the connection.
struct ConnectionView: View {
    /// The fields that can hold the keyboard focus.
    private enum Field: Hashable {
        case name
        case host
        case port
    }

    @Bindable var monitor: NodeMonitor
    @FocusState private var focusedField: Field?

    /// The status, the address fields, the connect button, and the last error.
    var body: some View {
        Form {
            Section {
                StatusPill(
                    text: isConnecting ? "Connecting…" : "Not connected",
                    tone: isConnecting ? .progress : .neutral
                )
                .plainListRow()
            }

            Section {
                nameRow
                hostRow
                portRow
            }
            .disabled(isConnecting)

            Section {
                actionButton
                    .plainListRow()
            }

            if let failure = monitor.lastFailure {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(failure.message)
                            .font(.body)
                        if let reason = failure.reason {
                            Text(reason)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 2)
                } header: {
                    SectionHeader(title: "Last error")
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Reticulum node")
        .onSubmit {
            connect()
        }
    }

    /// Whether a connection attempt is in progress.
    private var isConnecting: Bool {
        monitor.phase == .connecting
    }

    /// The row that edits the node name.
    private var nameRow: some View {
        LabeledContent("Name") {
            TextField("Name", text: $monitor.settings.name, prompt: Text("Optional"))
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .focused($focusedField, equals: .name)
                .submitLabel(.go)
        }
    }

    /// The row that edits the host, with its validation message.
    private var hostRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            LabeledContent("Host") {
                TextField("Host", text: $monitor.settings.host, prompt: Text("Host name or IP address"))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .focused($focusedField, equals: .host)
                    .submitLabel(.go)
                    .autocorrectionDisabled()
                    .hostInput()
            }
            if let message = monitor.settings.hostError {
                ValidationMessage(text: message)
            }
        }
    }

    /// The row that edits the port, with its validation message.
    private var portRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            LabeledContent("Port") {
                TextField("Port", text: $monitor.settings.port, prompt: Text(String(NodeSettings.defaultPort)))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .focused($focusedField, equals: .port)
                    .monospacedDigit()
                    .portInput()
            }
            if let message = monitor.settings.portError {
                ValidationMessage(text: message)
            }
        }
    }

    /// The primary button: "Connect", or "Cancel" while an attempt is in progress.
    @ViewBuilder
    private var actionButton: some View {
        if isConnecting {
            Button {
                monitor.disconnect()
            } label: {
                Text("Cancel")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
        } else {
            Button {
                connect()
            } label: {
                Text("Connect")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!monitor.settings.isValid)
        }
    }

    /// Dismisses the keyboard and starts the connection when the fields are valid.
    private func connect() {
        guard monitor.settings.isValid else { return }
        focusedField = nil
        monitor.connect()
    }
}

/// An inline message that explains why a field is not valid.
private struct ValidationMessage: View {
    /// The explanation to show.
    let text: String

    /// The explanation in the danger color.
    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.red)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private extension View {
    /// Configures a text field for a host name: no capitalization, URL keyboard on iOS.
    func hostInput() -> some View {
        #if os(iOS)
        self
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
        #else
        self
        #endif
    }

    /// Configures a text field for a port number: numeric keyboard on iOS.
    func portInput() -> some View {
        #if os(iOS)
        self
            .keyboardType(.numberPad)
        #else
        self
        #endif
    }
}
