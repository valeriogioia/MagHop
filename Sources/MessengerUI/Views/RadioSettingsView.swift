// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI

/// Radio settings (design/radio/README.md, Frequency and power): the radio with the settings it
/// confirmed, the fields with the guidance under them, and Apply once something changed.
///
/// The boards have one LoRa profile. No profile is defined in the app yet, so its three values stand in
/// its place.
struct RadioSettingsView: View {
    @ViewState private var form: RadioSettingsModel
    @ViewState private var showsSetup = false
    @FocusState private var isTypingFrequency: Bool
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// Creates the screen for a radio.
    init(radio: RadioModel) {
        let form = RadioSettingsModel(radio: radio)
        #if DEBUG
        // Once: this runs for every new value of the view.
        if let edit = RadioBoard.edit {
            RadioBoard.edit = nil
            edit(form)
        }
        #endif
        _form = ViewState(initialValue: form)
    }

    /// The screen.
    var body: some View {
        SettingsContactScreen(title: "Radio settings") {
            if let presentation = form.radio.presentation {
                VStack(alignment: .leading, spacing: MagHopStyle.groupGap) {
                    summary(presentation)
                    fields
                    if let problem = form.problem {
                        // By Apply, which asks the radio again.
                        Label(problem.text, systemImage: "info.circle")
                            .font(settingsPane ? .system(size: 12) : .subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    actions
                }
            }
        }
        .magHopNavigationTitle()
        .onChange(of: form.radio.state) { form.follow() }
        .onChange(of: form.frequencyNote) { _, note in speak(note) }
        .onChange(of: form.powerNote) { _, note in speak(note) }
        .onChange(of: form.problem) { _, problem in
            if let problem { AccessibilityNotification.Announcement(problem.text).post() }
        }
        .radioSetup(form.radio, isPresented: $showsSetup)
    }

    /// The radio, as it is now, and the full address of one behind Wi-Fi.
    private func summary(_ presentation: RadioPresentation) -> some View {
        RowGroup {
            RouteRow(
                systemImage: presentation.symbol, title: presentation.name, detail: presentation.settingsDetail,
                status: presentation.ending == .reconnect ? "Disconnected" : presentation.status,
                tone: presentation.tone ?? .neutral, opens: false
            )
            if case .wifi(let host, let port) = form.radio.configuration?.way {
                Divider().magHopGroupDividerInsets(leading: 16)
                RadioFieldRow(title: "Wi-Fi address") {
                    Text("\(host) · Port \(String(port))")
                        .font(settingsPane ? .system(size: 12) : .subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// The settings of the radio.
    private var fields: some View {
        RowGroup {
            picker("Bandwidth", selection: $form.bandwidth, choices: form.bandwidths, label: RadioSettingsModel.kilohertz)
            Divider().magHopGroupDividerInsets(leading: 16)
            picker(
                "Spreading factor", selection: $form.spreadingFactor, choices: Array(RNodeSettings.spreadingFactorRange)
            ) { "SF\($0)" }
            Divider().magHopGroupDividerInsets(leading: 16)
            picker("Coding rate", selection: $form.codingRate, choices: Array(RNodeSettings.codingRateRange)) { "4/\($0)" }
            Divider().magHopGroupDividerInsets(leading: 16)
            frequency
            if let note = form.frequencyNote { self.note(note) }
            Divider().magHopGroupDividerInsets(leading: 16)
            picker(
                "TX power", selection: $form.txPower, choices: Array(RNodeSettings.txPowerRange),
                hint: (form.frequencyNote ?? form.powerNote)?.spoken
            ) { "\($0) dBm" }
            .disabled(!form.allowsPower)
            .opacity(form.allowsPower ? 1 : 0.5)
            .background { if !form.allowsPower { Rectangle().fill(MagHopThemedStyle.mutedFill) } }
            if let note = form.powerNote { self.note(note) }
        }
        // The notes follow the corners of the card.
        .clipShape(RoundedRectangle(cornerRadius: settingsPane ? MagHopStyle.settingsGroupRadius : MagHopStyle.groupRadius, style: .continuous))
        .disabled(form.isWaiting)
    }

    /// The frequency, typed in MHz.
    private var frequency: some View {
        RadioFieldRow(title: "Frequency") {
            HStack(spacing: 5) {
                TextField("Frequency", text: $form.frequency)
                    .textFieldStyle(.plain)
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .autocorrectionDisabled()
                    .focused($isTypingFrequency)
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                    .foregroundStyle(form.hasWrongFrequency ? AnyShapeStyle(MagHopTone.badText) : AnyShapeStyle(.primary))
                    .accessibilityLabel("Frequency in megahertz")
                    .accessibilityHint(form.frequencyNote?.spoken ?? "")
                Text("MHz")
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { isTypingFrequency = true }
    }

    /// A row with a menu of the possible values.
    private func picker<Value: Hashable>(
        _ title: String, selection: Binding<Value>, choices: [Value], hint: String? = nil, label: @escaping (Value) -> String
    ) -> some View {
        RadioFieldRow(title: title) {
            Picker(title, selection: selection) {
                ForEach(choices, id: \.self) { Text(label($0)).tag($0) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .tint(.primary)
            .fixedSize()
            #if os(iOS)
            // The menu has its own margin; its value ends where the others do.
            .padding(.horizontal, -12)
            #endif
            .accessibilityHint(hint ?? "")
        }
    }

    /// The guidance under a field.
    private func note(_ note: RadioSettingsModel.Note) -> some View {
        var text = AttributedString(note.title ?? "")
        text.inlinePresentationIntent = .stronglyEmphasized
        text += AttributedString(note.title == nil ? note.text : " " + note.text)
        return RadioNote(text: text, look: note == .highPower ? .warning : .information)
            .accessibilityElement(children: .combine)
    }

    /// Apply, and the way to another radio or method.
    @ViewBuilder private var actions: some View {
        let change = ScreenAction(title: "Change connection method") { showsSetup = true }
        let apply = ScreenAction(title: "Apply", isEnabled: form.canApply, isDefault: true) {
            isTypingFrequency = false
            form.apply()
        }
        let buttons = ScreenActions(primary: form.offersApply ? apply : nil, secondary: change)
        if settingsPane {
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                buttons
            }
        } else {
            VStack(spacing: 8) { buttons }
        }
    }

    /// Says a note once with VoiceOver, without moving away from the field.
    private func speak(_ note: RadioSettingsModel.Note?) {
        guard let note else { return }
        AccessibilityNotification.Announcement(note.spoken).post()
    }
}

/// A row of Radio settings: a title, and its value or control at the end, or below at the largest text
/// sizes.
private struct RadioFieldRow<Value: View>: View {
    let title: String
    @ViewBuilder let value: () -> Value
    @Environment(\.magHopSettingsPane) private var settingsPane
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The row.
    var body: some View {
        let isStacked = typeSize.isAccessibilitySize
        let layout = isStacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            Text(title)
                .font(settingsPane ? .system(size: 13, weight: .semibold) : .body.weight(.semibold))
                .fixedSize(horizontal: isStacked ? false : true, vertical: true)
            if !isStacked { Spacer(minLength: 8) }
            value()
                .font(settingsPane ? .system(size: 13) : .body)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .magHopGroupRowInsets(vertical: isStacked ? 8 : 0, minHeight: 52)
    }
}
