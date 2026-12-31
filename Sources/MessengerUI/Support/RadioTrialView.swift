// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if DEBUG
import RNSKit
import SwiftUI

/// The radio trial: the first contact with a board, for the developers. It is not a designed screen,
/// and release builds do not contain it. See `RadioTrial`.
struct RadioTrialView: View {
    @ViewState private var trial = RadioTrial()
    @ViewState private var host = ""
    @Environment(\.dismiss) private var dismiss

    /// The settings to type, the radios, and what the connected one says.
    var body: some View {
        NavigationStack {
            Form {
                settings
                if trial.isConnected { connected } else { choice }
                result
            }
            .formStyle(.grouped)
            .navigationTitle("Radio trial")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .onDisappear {
            trial.stopSearch()
            trial.disconnect()
        }
    }

    /// The five values both radios must share, and the power.
    private var settings: some View {
        Section {
            field("Frequency (MHz)", $trial.form.frequency)
            field("Bandwidth (kHz)", $trial.form.bandwidth)
            field("Spreading factor (5 to 12)", $trial.form.spreadingFactor)
            field("Coding rate 4/ (5 to 8)", $trial.form.codingRate)
            field("Transmit power (dBm)", $trial.form.txPower)
        } header: {
            Text("Settings of the other radio")
        } footer: {
            Text(trial.form.settings == nil ? "Fill in every value to connect." : "This trial only listens. It sends no packets.")
        }
        .disabled(trial.isConnected)
    }

    /// The search over Bluetooth and the address for Wi-Fi.
    @ViewBuilder private var choice: some View {
        Section("Bluetooth") {
            Button(trial.isSearching ? "Stop searching" : "Find radios") {
                if trial.isSearching { trial.stopSearch() } else { trial.startSearch() }
            }
            if trial.isSearching { LabeledContent("Bluetooth", value: "\(trial.bluetooth)") }
            ForEach(trial.radios) { radio in
                Button {
                    trial.connect(to: radio)
                } label: {
                    LabeledContent(radio.name, value: radio.rssi.map { "\($0) dBm" } ?? "Connected to this device")
                }
                .disabled(trial.form.settings == nil)
            }
        }
        Section("Wi-Fi") {
            field("Address of the radio", $host)
            Button("Connect") { trial.connect(host: host) }
                .disabled(trial.form.settings == nil || host.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    /// Ends the connection.
    private var connected: some View {
        Section {
            Button("Disconnect") { trial.disconnect() }
        } footer: {
            Text("Keep MagHop open: the trial stops in the background.")
        }
    }

    /// What the radio said and what it heard.
    @ViewBuilder private var result: some View {
        Section("Radio") {
            LabeledContent("Status", value: trial.report.status)
            if let device = trial.report.device {
                LabeledContent("Firmware", value: device.firmware.description)
            }
            if let confirmed = trial.report.confirmed {
                LabeledContent("Confirmed", value: RadioTrialReport.text(confirmed))
            }
            LabeledContent("Packets heard", value: "\(trial.report.packets)")
            LabeledContent("With access code", value: "\(trial.report.packetsWithAccessCode)")
            if let last = trial.report.lastPacket { LabeledContent("Last packet", value: last) }
        }
        if !trial.report.lines.isEmpty {
            Section("Log") {
                Button("Copy log") { Clipboard.copy(trial.report.lines.joined(separator: "\n")) }
                Text(trial.report.lines.suffix(40).reversed().joined(separator: "\n"))
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
            }
        }
    }

    /// A text field without corrections.
    private func field(_ title: String, _ text: Binding<String>) -> some View {
        TextField(title, text: text)
            .autocorrectionDisabled()
        #if os(iOS)
            .textInputAutocapitalization(.never)
            .keyboardType(.numbersAndPunctuation)
        #endif
    }
}

/// The row at the end of Settings that opens the radio trial.
struct RadioTrialRow: View {
    @ViewState private var isShown = false

    /// The button and its sheet.
    var body: some View {
        RowGroup {
            Button { isShown = true } label: {
                CardRow(systemImage: "antenna.radiowaves.left.and.right", title: "Radio trial", subtitle: "Debug build only", showsChevron: true)
            }
            .buttonStyle(.plain)
        }
        .sheet(isPresented: $isShown) { RadioTrialView() }
    }
}
#endif
