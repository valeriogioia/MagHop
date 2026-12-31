// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI

/// Radio settings, the details of the radio (design/radio/README.md, Connection, and Frequency and
/// power): the radio with the settings it confirmed or why it is away, its address, the fields with the
/// guidance under them, Apply once something changed, and the ways to change or remove it.
///
/// The boards have one LoRa profile. No profile is defined in the app yet, so its three values stand in
/// its place.
struct RadioSettingsView: View {
    let setup: RadioSetupModel
    @ViewState private var form: RadioSettingsModel
    @ViewState private var confirmsRemoval = false
    @Environment(\.magHopSettingsPane) private var settingsPane
    @Environment(\.pushRoute) private var pushRoute

    /// Creates the screen for the radio of this device.
    init(setup: RadioSetupModel) {
        self.setup = setup
        let form = RadioSettingsModel(radio: setup.radio)
        #if DEBUG
        // Once: this runs for every new value of the view.
        if let edit = RadioBoard.edit {
            RadioBoard.edit = nil
            edit(form)
        }
        #endif
        _form = ViewState(initialValue: form)
        #if DEBUG
        _confirmsRemoval = ViewState(initialValue: RadioBoard.confirmsRemoval)
        #endif
    }

    /// The screen.
    var body: some View {
        SettingsContactScreen(title: "Radio settings") {
            if let presentation = form.radio.presentation {
                VStack(alignment: .leading, spacing: MagHopStyle.groupGap) {
                    summary(presentation)
                    RadioFields(form: form)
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
        .onChange(of: form.problem) { _, problem in
            if let problem { AccessibilityNotification.Announcement(problem.text).post() }
        }
    }

    /// Remove radio?, which points at the button that asks for it where there is room.
    private var question: RadioRemovalQuestion {
        RadioRemovalQuestion(name: form.radio.presentation?.name ?? "", isPresented: $confirmsRemoval, remove: remove)
    }

    /// The radio as it is now, why it is away, and the full address of one behind Wi-Fi, which opens
    /// to be changed.
    private func summary(_ presentation: RadioPresentation) -> some View {
        RowGroup {
            RouteRow(
                systemImage: presentation.symbol, title: presentation.name, detail: presentation.settingsDetail,
                status: presentation.ending == .reconnect ? "Disconnected" : presentation.status,
                tone: presentation.tone ?? .neutral, opens: false
            )
            if let problem = presentation.problem, form.problem == nil {
                Divider()
                RadioProblemNote(problem: problem, isTrying: form.radio.state == .connecting) { act(on: problem) }
            }
            if case .wifi(let host, let port) = form.radio.configuration?.way {
                Divider().magHopGroupDividerInsets(leading: 16)
                Button {
                    setup.beginWithAddress()
                    pushRoute?(.radioSetup(.wifi))
                } label: {
                    RadioFieldRow(title: "Wi-Fi address") {
                        HStack(spacing: 8) {
                            Text("\(host) · Port \(String(port))")
                                .font(settingsPane ? .system(size: 12) : .subheadline)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Image(systemName: "chevron.right")
                                .font(settingsPane ? .system(size: 11, weight: .semibold) : .footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
            }
        }
        // The note follows the corners of the card.
        .clipShape(RoundedRectangle(cornerRadius: settingsPane ? MagHopStyle.settingsGroupRadius : MagHopStyle.groupRadius, style: .continuous))
    }

    /// Apply, the way to another radio or method, Disconnect radio on iPad and Mac, and Remove radio… as
    /// in the details of a server.
    @ViewBuilder private var actions: some View {
        let change = ScreenAction(title: "Change connection method") { open(.method) }
        let apply = ScreenAction(title: "Apply", isEnabled: form.canApply, isDefault: true) { form.apply() }
        let disconnect = MagHopDevice.isPhone || form.radio.state == .off
            ? nil : ScreenAction(title: "Disconnect radio", action: disconnect)
        #if os(macOS)
        if settingsPane {
            // On one line where the window has room for it.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    removeLink
                    Spacer(minLength: 0)
                    ScreenActions(primary: form.offersApply ? apply : nil, secondary: change, tertiary: disconnect)
                }
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        removeLink
                        Spacer(minLength: 0)
                        ScreenActions(secondary: disconnect)
                    }
                    HStack(spacing: 8) {
                        Spacer(minLength: 0)
                        ScreenActions(primary: form.offersApply ? apply : nil, secondary: change)
                    }
                }
            }
            .modifier(question)
        } else {
            stacked(ScreenActions(primary: form.offersApply ? apply : nil, secondary: change, tertiary: disconnect))
        }
        #else
        stacked(ScreenActions(primary: form.offersApply ? apply : nil, secondary: change, tertiary: disconnect))
        #endif
    }

    #if os(macOS)
    /// Remove radio… at the start of a Mac line.
    private var removeLink: some View {
        Button("Remove radio…", role: .destructive) { confirmsRemoval = true }
            .buttonStyle(.macPanel(.dangerLink))
            .fixedSize()
    }
    #endif

    /// Disconnects the radio and goes back to Connection, whose row offers Reconnect.
    private func disconnect() {
        let name = form.radio.presentation?.name ?? "Radio"
        setup.disconnect()
        AccessibilityNotification.Announcement("\(name) disconnected.").post()
        pushRoute?.leave { $0.isRadio }
    }

    /// The actions below each other.
    private func stacked(_ buttons: ScreenActions) -> some View {
        VStack(spacing: MagHopStyle.groupGap) {
            VStack(spacing: 8) { buttons }
            RowGroup {
                Button { confirmsRemoval = true } label: {
                    CardRow(systemImage: "trash", title: "Remove radio…", tint: MagHopStyle.error, titleTint: MagHopStyle.error)
                }
                .buttonStyle(.plain)
            }
            .modifier(question)
        }
    }

    /// Runs the action of a problem.
    private func act(on problem: RadioProblem) {
        switch problem.action {
        case .openSettings: SystemSettingsLink.bluetooth.open()
        case .openLocalNetwork: SystemSettingsLink.localNetwork.open()
        case .tryAgain, .reconnect: form.radio.reconnect()
        case .addRadio: open(.method)
        case .chooseRadio: open(setup.hasBluetooth ? .bluetooth : .method)
        case .reviewSettings, nil: break
        }
    }

    /// Opens the setup; the present radio stays until another one is on.
    private func open(_ step: RadioSetupModel.Step) {
        setup.begin()
        pushRoute?(.radioSetup(step))
    }

    /// Removes the radio and goes back to Connection.
    private func remove() {
        let name = form.radio.presentation?.name ?? "Radio"
        form.radio.remove()
        AccessibilityNotification.Announcement("\(name) removed.").post()
        pushRoute?.leave { $0.isRadio }
    }
}

/// Remove radio?, in the way each system asks for a server.
private struct RadioRemovalQuestion: ViewModifier {
    let name: String
    @Binding var isPresented: Bool
    let remove: () -> Void
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The question over the screen.
    func body(content: Content) -> some View {
        #if os(macOS)
        if settingsPane {
            content.sheet(isPresented: $isPresented) {
                MacRemoveRadioSheet(name: name, remove: remove) { isPresented = false }
            }
        } else {
            dialog(content)
        }
        #else
        dialog(content)
        #endif
    }

    /// The dialog of the system.
    private func dialog(_ content: Content) -> some View {
        content.confirmationDialog("Remove \(name)?", isPresented: $isPresented, titleVisibility: .visible) {
            Button("Remove radio", role: .destructive, action: remove)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("MagHop stops using this radio. Your chats and contacts stay on this device.")
        }
    }
}

extension MainRoute {
    /// Whether the screen belongs to the radio: its settings, or a step of its setup.
    var isRadio: Bool {
        switch self {
        case .radio, .radioSetup: true
        default: false
        }
    }
}

/// The settings of a radio with their guidance, in one group: for the radio in use, and for one that is
/// still to be connected.
struct RadioFields: View {
    @Bindable var form: RadioSettingsModel
    @FocusState private var isTypingFrequency: Bool
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The fields; each note is said once when it comes.
    var body: some View {
        fields
            .onChange(of: form.frequencyNote) { _, note in speak(note) }
            .onChange(of: form.powerNote) { _, note in speak(note) }
            // The one value that nobody but the user knows.
            .onAppear { if form.frequency.isEmpty { isTypingFrequency = true } }
            .onChange(of: form.isWaiting) { _, isWaiting in
                if isWaiting { isTypingFrequency = false }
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
            if let note = form.frequencyNote { RadioNote(note) }
            Divider().magHopGroupDividerInsets(leading: 16)
            picker(
                "TX power", selection: $form.txPower, choices: Array(RNodeSettings.txPowerRange),
                hint: (form.frequencyNote ?? form.powerNote)?.spoken
            ) { "\($0) dBm" }
            .disabled(!form.allowsPower)
            .opacity(form.allowsPower ? 1 : 0.5)
            .background { if !form.allowsPower { Rectangle().fill(MagHopThemedStyle.mutedFill) } }
            if let note = form.powerNote { RadioNote(note) }
        }
        // The notes follow the corners of the card.
        .clipShape(RoundedRectangle(cornerRadius: settingsPane ? MagHopStyle.settingsGroupRadius : MagHopStyle.groupRadius, style: .continuous))
        .disabled(form.isWaiting)
    }

    /// The frequency, typed in MHz.
    private var frequency: some View {
        RadioFieldRow(title: "Frequency") {
            HStack(spacing: 5) {
                TextField("Frequency", text: $form.frequency, prompt: Text(verbatim: ""))
                    .textFieldStyle(.plain)
                    .labelsHidden()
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

    /// Says a note once with VoiceOver, without moving away from the field.
    private func speak(_ note: RadioSettingsModel.Note?) {
        guard let note else { return }
        AccessibilityNotification.Announcement(note.spoken).post()
    }
}

/// A row of Radio settings: a title, and its value or control at the end, or below at the largest text
/// sizes.
struct RadioFieldRow<Value: View>: View {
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
                .multilineTextAlignment(isStacked ? .leading : .trailing)
                .font(settingsPane ? .system(size: 13) : .body)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .magHopGroupRowInsets(vertical: isStacked ? 8 : 0, minHeight: 52)
    }
}
