// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI

/// A step of the setup of a radio (design/radio/README.md, Connection): Add radio with the methods, the
/// radios nearby, the address for Wi-Fi, the settings, and Review your radio, which connects it.
struct RadioSetupView: View {
    let setup: RadioSetupModel
    let step: RadioSetupModel.Step

    /// The step.
    var body: some View {
        Group {
            switch step {
            case .method: RadioMethodStep(setup: setup)
            case .bluetooth: RadioNearbyStep(setup: setup)
            case .wifi: RadioAddressStep(setup: setup)
            case .settings: RadioSettingsStep(form: setup.form)
            case .review: RadioReviewStep(setup: setup)
            }
        }
        .magHopNavigationTitle()
        .onAppear { setup.enter(step) }
        .onDisappear { setup.leave(step) }
    }
}

/// A sentence under a group of the setup.
private struct RadioSetupNote: View {
    let text: String
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The sentence.
    var body: some View {
        Text(text)
            .font(settingsPane ? .system(size: 12) : .subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
    }
}

/// Add radio: Bluetooth LE or Wi-Fi. A method that the build or the device lacks is left out.
private struct RadioMethodStep: View {
    let setup: RadioSetupModel
    @Environment(\.pushRoute) private var pushRoute

    /// The methods.
    var body: some View {
        SettingsContactScreen(title: "Add radio", message: "How does this device connect to your RNode?") {
            VStack(alignment: .leading, spacing: 12) {
                RowGroup {
                    if setup.hasBluetooth {
                        row("antenna.radiowaves.left.and.right", "Bluetooth LE", "Find a nearby radio.", .bluetooth)
                        Divider().magHopGroupDividerInsets(leading: 56)
                    }
                    row("wifi", "Wi-Fi", "Enter the radio’s address and port.", .wifi)
                }
                RadioSetupNote(text: "Both options use LoRa to send and receive messages.")
            }
        }
    }

    /// A method, which opens its step.
    private func row(_ systemImage: String, _ title: String, _ detail: String, _ step: RadioSetupModel.Step) -> some View {
        Button { pushRoute?(.radioSetup(step)) } label: {
            RouteRow(systemImage: systemImage, title: title, detail: detail, status: nil, tone: .neutral)
        }
        .buttonStyle(.plain)
    }
}

/// Bluetooth LE: the radios nearby. The system asks for the permission here, and pairs when the radio is
/// connected.
private struct RadioNearbyStep: View {
    let setup: RadioSetupModel
    @Environment(\.pushRoute) private var pushRoute
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The radios, or why there are none.
    var body: some View {
        SettingsContactScreen(title: "Bluetooth LE", message: "Select a nearby RNode.") {
            VStack(alignment: .leading, spacing: 12) {
                RowGroup {
                    if let problem = setup.searchProblem {
                        RadioProblemNote(problem: problem, isTrying: false) { SystemSettingsLink.bluetooth.open() }
                    } else if setup.nearby.isEmpty {
                        searching
                    } else {
                        ForEach(setup.nearby) { radio in
                            if radio.id != setup.nearby.first?.id { Divider().magHopGroupDividerInsets(leading: 56) }
                            row(radio)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: settingsPane ? MagHopStyle.settingsGroupRadius : MagHopStyle.groupRadius, style: .continuous))
                if setup.searchProblem == nil {
                    RadioSetupNote(text: setup.nearby.isEmpty
                        ? "Put the RNode in pairing mode and keep it near your device."
                        : "If \(Self.system) asks, confirm pairing with this radio.")
                }
            }
        }
        .task { await setup.findRadios() }
        .onChange(of: setup.nearby.count) { _, count in
            if count > 0, let radio = setup.nearby.last { AccessibilityNotification.Announcement("\(radio.name) found.").post() }
        }
        .onChange(of: setup.searchProblem) { _, problem in
            if let problem { AccessibilityNotification.Announcement(problem.text).post() }
        }
    }

    /// The name of the system that asks.
    private static var system: String {
        #if os(macOS)
        "macOS"
        #else
        MagHopDevice.isPhone ? "iOS" : "iPadOS"
        #endif
    }

    /// The search, while no radio answered.
    private var searching: some View {
        HStack(spacing: 14) {
            ProgressView()
                .controlSize(.small)
                .frame(width: settingsPane ? 20 : 26)
            Text("Searching for radios…")
                .font(settingsPane ? .system(size: 13) : .body)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .magHopGroupRowInsets(minHeight: 60)
        .accessibilityElement(children: .combine)
    }

    /// A radio, which goes on with its settings.
    private func row(_ radio: NearbyRadio) -> some View {
        Button {
            setup.choose(radio)
            pushRoute?.pushSettings(of: setup)
        } label: {
            RouteRow(
                systemImage: "antenna.radiowaves.left.and.right", title: radio.name, detail: "Bluetooth LE", status: nil, tone: .neutral
            )
        }
        .buttonStyle(.plain)
    }
}

/// Connect over Wi-Fi: the address and the port. After an attempt that reached nothing, the reason and
/// Try again, with everything that was typed.
private struct RadioAddressStep: View {
    /// The fields of the form.
    private enum Field { case host, port }

    @Bindable var setup: RadioSetupModel
    @FocusState private var focus: Field?
    @Environment(\.pushRoute) private var pushRoute
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The form.
    var body: some View {
        SettingsContactScreen(
            title: "Connect over Wi-Fi", message: "Enter the local name or address of your RNode or Wi-Fi bridge."
        ) {
            VStack(alignment: .leading, spacing: 12) {
                RowGroup {
                    field("Host or IP address", text: $setup.host, prompt: "alba.local", kind: .host, isWrong: setup.hostError != nil)
                    Divider().magHopGroupDividerInsets(leading: 16)
                    field(
                        "Port", text: $setup.port, prompt: String(TCPRadioTransport.defaultPort), kind: .port,
                        isWrong: setup.portError != nil
                    )
                }
                RadioSetupNote(text: "The default port is 7633. Messages travel over LoRa once they reach the radio.")
                if let issue {
                    Text(issue)
                        .font(settingsPane ? .system(size: 12) : .subheadline)
                        .foregroundStyle(MagHopTone.badText)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                }
                actions.padding(.top, 8)
            }
        }
        .onSubmit(proceed)
    }

    /// What is wrong with the fields, or why the address did not answer.
    private var issue: String? {
        setup.hostError ?? setup.portError ?? setup.addressProblem
    }

    /// Continue, or Try again for an address that did not answer.
    @ViewBuilder private var actions: some View {
        let buttons = ScreenActions(primary: ScreenAction(
            title: setup.addressProblem == nil ? "Continue" : "Try again", isDefault: true, action: proceed
        ))
        if settingsPane {
            HStack { Spacer(minLength: 0); buttons }
        } else {
            buttons
        }
    }

    /// Checks the fields and goes on; an address that is tried again is connected at once.
    private func proceed() {
        let isRetry = setup.addressProblem != nil
        guard setup.submitAddress() else {
            focus = setup.hostError == nil ? .port : .host
            if let issue { AccessibilityNotification.Announcement(issue).post() }
            return
        }
        focus = nil
        pushRoute?.pushSettings(of: setup)
        if isRetry { setup.connect() }
    }

    /// A row with a text field.
    private func field(_ title: String, text: Binding<String>, prompt: String, kind: Field, isWrong: Bool) -> some View {
        RadioFieldRow(title: title) {
            TextField(title, text: text, prompt: Text(prompt))
                .textFieldStyle(.plain)
                .labelsHidden()
                .autocorrectionDisabled()
                .focused($focus, equals: kind)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .keyboardType(kind == .port ? .numberPad : .URL)
                .submitLabel(.continue)
                #endif
                .foregroundStyle(isWrong ? AnyShapeStyle(MagHopTone.badText) : AnyShapeStyle(.primary))
                .accessibilityLabel(title)
                .accessibilityHint(isWrong ? issue ?? "" : "")
        }
        .contentShape(Rectangle())
        .onTapGesture { focus = kind }
    }
}

/// Radio settings before the first connection: those of the network the radio should join.
private struct RadioSettingsStep: View {
    let form: RadioSettingsModel
    @Environment(\.pushRoute) private var pushRoute
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The settings, and the way to the review.
    var body: some View {
        SettingsContactScreen(title: "Radio settings", message: "Match the frequency and modem profile used by your mesh.") {
            VStack(alignment: .leading, spacing: MagHopStyle.groupGap) {
                RadioFields(form: form)
                let buttons = ScreenActions(primary: ScreenAction(
                    title: "Review settings", isEnabled: form.settings != nil, isDefault: true
                ) { pushRoute?(.radioSetup(.review)) })
                if settingsPane {
                    HStack { Spacer(minLength: 0); buttons }
                } else {
                    buttons
                }
            }
        }
    }
}

/// Review your radio: what the radio will be asked for, and Connect radio. If it does not come on, the
/// reason stands under the radio with the one thing to do.
private struct RadioReviewStep: View {
    let setup: RadioSetupModel
    @Environment(\.pushRoute) private var pushRoute
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The list and the actions.
    var body: some View {
        SettingsContactScreen(title: "Review your radio") {
            if let configuration = setup.configuration {
                VStack(alignment: .leading, spacing: MagHopStyle.groupGap) {
                    list(configuration)
                    actions
                }
            }
        }
        .onChange(of: setup.radio.state) { setup.follow() }
        .onChange(of: setup.radio.candidate) { setup.follow() }
        .onChange(of: setup.finished) {
            if let name = setup.radio.presentation?.name { AccessibilityNotification.Announcement("\(name) connected.").post() }
            pushRoute?.leave { $0.isRadio }
        }
        .onChange(of: setup.problem) { _, problem in
            guard let problem else { return }
            AccessibilityNotification.Announcement(problem.text).post()
            // An address that did not answer is corrected where it was typed.
            if setup.addressProblem != nil { pushRoute?.leave { [.radioSetup(.review), .radioSetup(.settings)].contains($0) } }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { setup.radio.checkPermission() }
        }
    }

    /// The radio with its way and its settings.
    private func list(_ configuration: RadioConfiguration) -> some View {
        let settings = configuration.settings
        return RowGroup {
            row("Radio", RadioPresentation.name(of: configuration.way))
            switch configuration.way {
            case .bluetooth:
                row("Transport", "Bluetooth LE", isFirst: false)
            case .wifi(let host, let port):
                row("Transport", "Wi-Fi", isFirst: false)
                row("Wi-Fi address", "\(host) · Port \(String(port))", isFirst: false)
            }
            if let problem = setup.problem {
                RadioProblemNote(problem: problem, isTrying: false, offersConnection: false) { act(on: problem) }
            }
            row("Frequency", "\(RadioSettingsModel.megahertz(settings.frequency)) MHz", isFirst: false)
            if let note = setup.form.frequencyNote { RadioNote(note) }
            row("Spreading factor", "SF\(settings.spreadingFactor)", isFirst: false)
            row("Modem", "\(RadioSettingsModel.kilohertz(settings.bandwidth)) · 4/\(settings.codingRate)", isFirst: false)
            row("TX power", "\(settings.txPower) dBm", isFirst: false)
            if let note = setup.form.powerNote { RadioNote(note) }
        }
        .clipShape(RoundedRectangle(cornerRadius: settingsPane ? MagHopStyle.settingsGroupRadius : MagHopStyle.groupRadius, style: .continuous))
    }

    /// A line of the review.
    @ViewBuilder private func row(_ title: String, _ value: String, isFirst: Bool = true) -> some View {
        if !isFirst { Divider().magHopGroupDividerInsets(leading: 16) }
        RadioFieldRow(title: title) {
            Text(value)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    /// Connect radio, or the same attempt again after a failure that allows it, and the way back to the
    /// settings.
    @ViewBuilder private var actions: some View {
        let edit = ScreenAction(title: "Edit configuration", isEnabled: !setup.isConnecting) { dismiss() }
        let connect = ScreenAction(title: connectTitle, isEnabled: canConnect, isDefault: true, action: setup.connect)
        let buttons = ScreenActions(primary: connect, secondary: edit)
        if settingsPane {
            HStack(spacing: 8) { Spacer(minLength: 0); buttons }
        } else {
            VStack(spacing: 8) { buttons }
        }
    }

    /// Whether another attempt can help now: not before the user did what the reason asks for. Only
    /// Bluetooth tells when that is done, not the permission for the local network.
    private var canConnect: Bool {
        guard !setup.isConnecting else { return false }
        guard let problem = setup.problem else { return true }
        return problem.action?.connects == true || problem.action == .openLocalNetwork
    }

    /// The words on the button.
    private var connectTitle: LocalizedStringKey {
        if setup.isConnecting { return "Connecting…" }
        guard let action = setup.problem?.action, action.connects else { return "Connect radio" }
        return action.title
    }

    /// Runs the action of a problem.
    private func act(on problem: RadioProblem) {
        switch problem.action {
        case .openSettings: SystemSettingsLink.bluetooth.open()
        case .openLocalNetwork: SystemSettingsLink.localNetwork.open()
        case .tryAgain, .reconnect: setup.connect()
        case .addRadio, .chooseRadio:
            pushRoute?.leave { [.radioSetup(.review), .radioSetup(.settings), .radioSetup(.wifi)].contains($0) }
        case .reviewSettings: dismiss()
        case nil: break
        }
    }
}

extension PushRoute {
    /// Goes on from the chosen radio: to its settings, and over them to the review when they are known.
    @MainActor func pushSettings(of setup: RadioSetupModel) {
        push(.radioSetup(.settings))
        if setup.hasSettings { push(.radioSetup(.review)) }
    }
}
