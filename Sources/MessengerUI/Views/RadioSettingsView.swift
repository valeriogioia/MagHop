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
/// The three values of the modem stand for themselves: named LoRa profiles may follow later.
struct RadioSettingsView: View {
    let setup: RadioSetupModel
    /// Whether a server is saved, for the question before the radio goes.
    let hasServers: Bool
    /// Whether it is a step of the first setup: only the settings change there. The ways to another radio,
    /// and to none, are in Connection.
    let isFirstSetup: Bool
    @ViewState private var form: RadioSettingsModel
    @ViewState private var confirmsRemoval = false
    @Environment(\.magHopSettingsPane) private var settingsPane
    @Environment(\.isDuo) private var isDuo
    @Environment(\.pushRoute) private var pushRoute

    /// Creates the screen for the radio of this device.
    init(setup: RadioSetupModel, hasServers: Bool, isFirstSetup: Bool = false) {
        self.setup = setup
        self.hasServers = hasServers
        self.isFirstSetup = isFirstSetup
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
        RadioStepScreen(title: "Radio settings", primary: isFirstSetup ? apply : nil) {
            if let presentation = form.radio.presentation {
                VStack(alignment: .leading, spacing: MagHopStyle.groupGap) {
                    summary(presentation)
                    RadioFields(form: form)
                    // A refused frequency has its reason under the field.
                    if let problem = form.problem, form.frequencyIssue == nil {
                        // By Apply, which asks the radio again.
                        Label(problem.text, systemImage: "info.circle")
                            .font(settingsPane ? .system(size: 12) : .subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !isFirstSetup { actions }
                }
            }
        }
        .magHopNavigationTitle()
        #if DEBUG
        .onChange(of: hasServers) {
            if RadioBoard.confirmsOnlyRadio, !hasServers { confirmsRemoval = true }
        }
        #endif
        .onChange(of: form.radio.state) { form.follow() }
        .onChange(of: form.problem) { _, problem in
            if let problem { AccessibilityNotification.Announcement(problem.text).post() }
        }
    }

    /// Remove radio?, which points at the button that asks for it where there is room.
    private var question: RadioRemovalQuestion {
        RadioRemovalQuestion(message: setup.removalWarning(hasServers: hasServers), isPresented: $confirmsRemoval, remove: remove)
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
            // Edit address above leads to the same form.
            if !isFirstSetup, presentation.problem?.action != .editAddress, case .wifi(let host, let port) = form.radio.configuration?.way {
                Divider().magHopGroupDividerInsets(leading: 16)
                Button(action: editAddress) {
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

    /// Asks the radio for the settings.
    private var apply: ScreenAction {
        ScreenAction(title: "Apply", isEnabled: form.canApply, isDefault: true) { form.apply() }
    }

    /// Apply, and under it the way to another radio or method, Disconnect radio on iPad and Mac, and
    /// Remove radio…: on one line where there is room, below each other on iPhone.
    @ViewBuilder private var actions: some View {
        VStack(spacing: settingsPane ? 12 : 8) {
            if form.offersApply {
                let buttons = ScreenActions(primary: apply)
                if settingsPane {
                    HStack { Spacer(minLength: 0); buttons }
                } else {
                    buttons
                }
            }
            if MagHopDevice.isPhone, !isDuo {
                stackedLinks
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 20) {
                        changeLink
                        if offersDisconnect { disconnectLink }
                        Spacer(minLength: 0)
                        removeLink
                    }
                    stackedLinks
                }
            }
        }
        .modifier(question)
    }

    /// Whether the radio can be disconnected here. The iPhone has no such action in the design.
    private var offersDisconnect: Bool {
        !MagHopDevice.isPhone && form.radio.state != .off
    }

    /// The actions under Apply, below each other.
    private var stackedLinks: some View {
        VStack(spacing: settingsPane ? 4 : 8) {
            changeLink
            if offersDisconnect { disconnectLink }
            removeLink
        }
        .frame(maxWidth: .infinity)
    }

    /// The way to another radio or method.
    private var changeLink: some View {
        RadioTextButton(title: "Change connection method") { open(.method) }
    }

    /// Turns the radio off and keeps it.
    private var disconnectLink: some View {
        RadioTextButton(title: "Disconnect radio", action: disconnect)
    }

    /// Asks before the radio is forgotten.
    private var removeLink: some View {
        RadioTextButton(title: "Remove radio…", isDestructive: true) { confirmsRemoval = true }
    }

    /// Disconnects the radio and goes back to Connection, whose row offers Reconnect.
    private func disconnect() {
        let name = form.radio.presentation?.name ?? "Radio"
        setup.disconnect()
        AccessibilityNotification.Announcement("\(name) disconnected.").post()
        pushRoute?.leave { $0.isRadio }
    }

    /// Runs the action of a problem.
    private func act(on problem: RadioProblem) {
        switch problem.action {
        case .openSettings: SystemSettingsLink.bluetooth.open()
        case .openLocalNetwork: SystemSettingsLink.localNetwork.open()
        case .tryAgain, .reconnect: form.radio.reconnect()
        case .addRadio: open(.method)
        case .chooseRadio: open(setup.hasBluetooth ? .bluetooth : .method)
        case .editAddress: editAddress()
        case .reviewSettings, nil: break
        }
    }

    /// Opens the address of the radio, filled in.
    private func editAddress() {
        setup.beginWithAddress()
        pushRoute?(.radioSetup(.wifi))
    }

    /// Opens the setup; the present radio stays until another one is on.
    private func open(_ step: RadioSetupModel.Step) {
        setup.begin()
        pushRoute?(.radioSetup(step))
    }

    /// Removes the radio and goes back to Connection.
    private func remove() {
        let name = form.radio.presentation?.name ?? "Radio"
        setup.remove()
        AccessibilityNotification.Announcement("\(name) removed.").post()
        pushRoute?.leave { $0.isRadio }
    }
}

/// An action in words: a link of the panel on the Mac, else accent or red text of the full height of a
/// target.
private struct RadioTextButton: View {
    let title: LocalizedStringKey
    var isDestructive = false
    let action: () -> Void
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The button.
    var body: some View {
        #if os(macOS)
        if settingsPane {
            Button(title, role: isDestructive ? .destructive : nil, action: action)
                .buttonStyle(.macPanel(isDestructive ? .dangerLink : .link))
                .fixedSize()
        } else {
            words
        }
        #else
        words
        #endif
    }

    /// The words outside a panel.
    private var words: some View {
        Button(role: isDestructive ? .destructive : nil, action: action) {
            Text(title)
                .font(.headline)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: MagHopStyle.minimumTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(isDestructive ? AnyShapeStyle(MagHopTone.badText) : AnyShapeStyle(MagHopThemedStyle.accent))
    }
}

/// Remove radio?, as an alert with Cancel first. Only the radio is forgotten: its pairing with this device,
/// the servers, the chats and the contacts stay.
struct RadioRemovalQuestion: ViewModifier {
    /// What the removal means.
    let message: String
    @Binding var isPresented: Bool
    let remove: () -> Void
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The question over the screen.
    func body(content: Content) -> some View {
        #if os(macOS)
        if settingsPane {
            content.sheet(isPresented: $isPresented) {
                MacRemoveSheet(title: "Remove radio?", message: message, action: "Remove", remove: remove) { isPresented = false }
            }
        } else {
            alert(content)
        }
        #else
        alert(content)
        #endif
    }

    /// The alert of the system.
    private func alert(_ content: Content) -> some View {
        content.alert("Remove radio?", isPresented: $isPresented) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive, action: remove)
        } message: {
            Text(message)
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
    /// Counts the edits of the frequency, to notice a pause.
    @ViewState private var edits = 0
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The fields; each note is said once when it comes.
    var body: some View {
        fields
            .onChange(of: form.frequencyIssue) { _, issue in speak(issue?.text) }
            .onChange(of: form.frequencyNote) { _, note in speak(note?.text) }
            .onChange(of: form.powerNote) { _, note in speak(note?.text) }
            // The one value that nobody but the user knows.
            .onAppear { if form.frequency.isEmpty { isTypingFrequency = true } }
            .onChange(of: isTypingFrequency) { _, isTyping in
                if !isTyping { form.finishFrequency() }
            }
            .onChange(of: form.frequency) { edits += 1 }
            .task(id: edits) {
                guard edits > 0 else { return }
                try? await Task.sleep(for: .seconds(1.5))
                if !Task.isCancelled { form.finishFrequency() }
            }
            .onChange(of: form.isWaiting) { _, isWaiting in
                if isWaiting { isTypingFrequency = false }
            }
    }

    /// The radius of the card.
    private var radius: CGFloat {
        settingsPane ? MagHopStyle.settingsGroupRadius : MagHopStyle.groupRadius
    }

    /// The settings of the radio.
    private var fields: some View {
        RowGroup {
            frequency
            if let issue = form.frequencyIssue {
                RadioNote(issue)
            } else if let note = form.frequencyNote {
                RadioNote(note)
            }
            Divider().magHopGroupDividerInsets(leading: 16)
            picker("Bandwidth", selection: $form.bandwidth, choices: form.bandwidths, label: RadioSettingsModel.kilohertz)
            Divider().magHopGroupDividerInsets(leading: 16)
            picker(
                "Spreading factor", selection: $form.spreadingFactor, choices: Array(RNodeSettings.spreadingFactorRange)
            ) { "SF\($0)" }
            Divider().magHopGroupDividerInsets(leading: 16)
            picker("Coding rate", selection: $form.codingRate, choices: Array(RNodeSettings.codingRateRange)) { "4/\($0)" }
            Divider().magHopGroupDividerInsets(leading: 16)
            picker(
                "TX power", selection: $form.txPower, choices: Array(RNodeSettings.txPowerRange),
                hint: (form.frequencyNote ?? form.powerNote)?.text
            ) { "\($0) dBm" }
            .disabled(!form.allowsPower)
            .opacity(form.allowsPower ? 1 : 0.5)
            .background { if !form.allowsPower { Rectangle().fill(MagHopThemedStyle.mutedFill) } }
            if let note = form.powerNote { RadioNote(note) }
        }
        // The notes follow the corners of the card.
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .disabled(form.isWaiting)
    }

    /// The frequency, typed in MHz, with a red line around it when it cannot be used.
    private var frequency: some View {
        let issue = form.frequencyIssue
        return RadioFieldRow(title: "Frequency") {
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
                    .foregroundStyle(issue == nil ? AnyShapeStyle(.primary) : AnyShapeStyle(MagHopTone.badText))
                    .accessibilityLabel("Frequency in megahertz")
                    .accessibilityHint(issue?.text ?? form.frequencyNote?.text ?? "")
                Text("MHz")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { isTypingFrequency = true }
        .overlay {
            if issue != nil {
                UnevenRoundedRectangle(topLeadingRadius: radius, topTrailingRadius: radius, style: .continuous)
                    .strokeBorder(MagHopTone.badText, lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
        }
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
    private func speak(_ note: String?) {
        guard let note else { return }
        AccessibilityNotification.Announcement(note).post()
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
