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
    /// What Connect does in the first setup; nil connects the radio here and goes back once it is on.
    var connectFirst: (() -> Void)?
    /// Whether the first step says what a radio can’t do: in the guided setup, which has no list of
    /// connections that says it before.
    var showsLimits = false

    /// The step.
    var body: some View {
        Group {
            switch step {
            case .method: RadioMethodStep(setup: setup, showsLimits: showsLimits)
            case .bluetooth: RadioNearbyStep(setup: setup)
            case .wifi: RadioAddressStep(setup: setup)
            case .settings: RadioSettingsStep(setup: setup)
            case .review: RadioReviewStep(setup: setup, connect: connectFirst ?? setup.connect)
            }
        }
        .magHopNavigationTitle()
        .onAppear { setup.enter(step) }
        .onDisappear { setup.leave(step) }
    }
}

/// The page of a radio step: a screen of Connection, or in a wide window of the first setup its centered
/// panel, with Back beside the action, or at the top of a page without one (`first-method` in
/// design/radio).
struct RadioStepScreen<Content: View>: View {
    let title: String
    var message: String?
    /// The action that goes on, under the content.
    var primary: ScreenAction?
    @ViewBuilder let content: () -> Content

    @Environment(\.setupPanel) private var panel
    @Environment(\.magHopSettingsPane) private var settingsPane
    @Environment(\.dismiss) private var dismiss

    /// The page in the layout of the window.
    var body: some View {
        if panel {
            panelBody
        } else {
            SettingsContactScreen(title: title, message: message) {
                VStack(alignment: .leading, spacing: MagHopStyle.groupGap) {
                    content()
                    if let primary {
                        let buttons = ScreenActions(primary: primary)
                        if settingsPane {
                            HStack { Spacer(minLength: 0); buttons }
                        } else {
                            buttons
                        }
                    }
                }
            }
        }
    }

    /// The centered panel.
    private var panelBody: some View {
        SetupPanelPage {
            if primary == nil { backLink }
            SetupPanelHeader(title: title, message: message, systemImage: "antenna.radiowaves.left.and.right")
            VStack(alignment: .leading, spacing: MagHopStyle.groupGap, content: content)
                .multilineTextAlignment(.leading)
                #if os(macOS)
                // The compact rows of the Mac panes.
                .environment(\.magHopSettingsPane, true)
                #endif
            if let primary {
                HStack(spacing: 10) {
                    SetupPanelButton(title: "Back", isPrimary: false) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                    SetupPanelButton(title: primary.title, isPrimary: true, action: primary.action)
                        .keyboardShortcut(primary.isDefault ? .defaultAction : nil)
                        .disabled(!primary.isEnabled)
                }
                .padding(.top, 20)
            }
        }
        .navigationBarHiddenOnIOS()
        #if os(macOS)
        // The panel has its own Back.
        .navigationBarBackButtonHidden(true)
        #endif
    }

    /// Back in the corner of the panel.
    private var backLink: some View {
        Button { dismiss() } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.left").accessibilityHidden(true)
                Text("Back")
            }
            .font(SetupPanelMetrics.buttonFont)
            .foregroundStyle(MagHopThemedStyle.accent)
            .frame(minHeight: SetupPanelMetrics.buttonHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.cancelAction)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, -14)
    }
}

/// A sentence under a group of the setup.
struct RadioSetupNote: View {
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
    let showsLimits: Bool
    @Environment(\.pushRoute) private var pushRoute

    /// The methods.
    var body: some View {
        RadioStepScreen(title: "Add radio", message: "How does this device connect to your RNode?") {
            VStack(alignment: .leading, spacing: 12) {
                RowGroup {
                    if setup.hasBluetooth {
                        row("antenna.radiowaves.left.and.right", "Bluetooth LE", "Find a nearby radio.", .bluetooth)
                        Divider().magHopGroupDividerInsets(leading: 56)
                    }
                    row("wifi", "Wi-Fi", "Enter the radio’s address and port.", .wifi)
                }
                RadioSetupNote(
                    text: showsLimits ? RelayPresentation.radioNote : "Both options use LoRa to send and receive messages."
                )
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The radios, or why there are none.
    var body: some View {
        RadioStepScreen(title: "Bluetooth LE", message: setup.nearby.isEmpty ? nil : "Select a nearby RNode.") {
            VStack(alignment: .leading, spacing: 12) {
                RowGroup {
                    if let problem = setup.searchProblem, problem.action == nil {
                        // The search goes on by itself.
                        line(problem.text) { waves }
                    } else if let problem = setup.searchProblem {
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
                if setup.searchProblem == nil, setup.nearby.isEmpty {
                    RadioSetupNote(text: "Keep your radio on and nearby.")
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

    /// The search, while no radio answered. Without motion the waves stand still in place of the wheel.
    private var searching: some View {
        line("Searching for radios…") {
            if reduceMotion { waves } else { ProgressView().controlSize(.small) }
        }
    }

    /// The symbol of the radios.
    private var waves: some View {
        Image(systemName: "antenna.radiowaves.left.and.right")
            .font(.system(size: settingsPane ? 15 : 18))
            .foregroundStyle(MagHopThemedStyle.accent)
    }

    /// A row that only tells something.
    private func line(_ text: String, @ViewBuilder symbol: () -> some View) -> some View {
        HStack(spacing: 14) {
            symbol()
                .frame(width: settingsPane ? 20 : 26)
                .accessibilityHidden(true)
            Text(text)
                .font(settingsPane ? .system(size: 13, weight: .semibold) : .body.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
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
        RadioStepScreen(
            title: "Connect over Wi-Fi", message: "Enter the local name or address of your RNode or Wi-Fi bridge.",
            primary: ScreenAction(
                title: setup.addressProblem == nil ? "Continue" : "Try again", isDefault: true, action: proceed
            )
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
            }
        }
        .onSubmit(proceed)
    }

    /// What is wrong with the fields, or why the address did not answer.
    private var issue: String? {
        setup.hostError ?? setup.portError ?? setup.addressProblem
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
        pushRoute?.pushSettings(of: setup, isRetry: isRetry)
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

/// The radio that is being set up, over its settings: its name or address, and how it is reached.
private struct RadioTargetRow: View {
    let way: RadioConfiguration.Way

    /// The row.
    var body: some View {
        RouteRow(
            systemImage: RadioPresentation.symbol(isWiFi: isWiFi), title: RadioPresentation.name(of: way),
            detail: RadioPresentation.detail(of: way), status: nil, tone: .neutral, opens: false
        )
    }

    /// Whether the radio is reached over Wi-Fi.
    private var isWiFi: Bool {
        if case .wifi = way { true } else { false }
    }
}

/// Radio settings before the first connection: those of the network the radio should join.
private struct RadioSettingsStep: View {
    let setup: RadioSetupModel
    @Environment(\.pushRoute) private var pushRoute

    /// The radio, its settings, and the way to the review.
    var body: some View {
        RadioStepScreen(
            title: "Radio settings",
            primary: ScreenAction(title: "Continue", isEnabled: setup.form.settings != nil, isDefault: true) {
                setup.reviewAgain()
                pushRoute?(.radioSetup(.review))
            }
        ) {
            if let way = setup.way { RowGroup { RadioTargetRow(way: way) } }
            RadioFields(form: setup.form)
        }
    }
}

/// Review your radio: what the radio will be asked for, and Connect. If it does not come on, the reason
/// stands under the radio with the one thing to do.
private struct RadioReviewStep: View {
    let setup: RadioSetupModel
    let connect: () -> Void
    @Environment(\.pushRoute) private var pushRoute
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The list and the actions.
    var body: some View {
        RadioStepScreen(title: "Review your radio", primary: setup.configuration == nil ? nil : action) {
            if let configuration = setup.configuration {
                target(configuration.way)
                list(configuration.settings)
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
            if phase == .active { setup.appReturned() } else { setup.appLeft() }
        }
    }

    /// The radio, and why it did not come on.
    private func target(_ way: RadioConfiguration.Way) -> some View {
        RowGroup {
            RadioTargetRow(way: way)
            if let problem = setup.problem {
                Divider()
                RadioProblemNote(problem: problem, isTrying: false, offersConnection: false) { act(on: problem) }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    /// The settings. A radio that may only receive has no power.
    private func list(_ settings: RNodeSettings) -> some View {
        RowGroup {
            row("Frequency", "\(RadioSettingsModel.megahertz(settings.frequency)) MHz")
            if let note = setup.form.frequencyNote { RadioNote(note) }
            row("Bandwidth", RadioSettingsModel.kilohertz(settings.bandwidth), isFirst: false)
            row("Spreading factor", "SF\(settings.spreadingFactor)", isFirst: false)
            row("Coding rate", "4/\(settings.codingRate)", isFirst: false)
            if setup.form.allowsPower {
                row("TX power", "\(settings.txPower) dBm", isFirst: false)
                if let note = setup.form.powerNote { RadioNote(note) }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    /// The radius of the cards.
    private var radius: CGFloat {
        settingsPane ? MagHopStyle.settingsGroupRadius : MagHopStyle.groupRadius
    }

    /// A line of the review.
    @ViewBuilder private func row(_ title: String, _ value: String, isFirst: Bool = true) -> some View {
        if !isFirst { Divider().magHopGroupDividerInsets(leading: 16) }
        RadioFieldRow(title: title) {
            Text(value)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    /// Connect, or the same attempt again after a failure that allows it. Without a button while the user
    /// has something else to do first: Back leads to the settings.
    private var action: ScreenAction? {
        guard offersConnection else { return nil }
        return ScreenAction(title: connectTitle, isEnabled: !setup.isConnecting, isDefault: true, action: connect)
    }

    /// Whether another attempt can help now: not before the user did what the reason asks for. The return
    /// to the app starts it after a permission.
    private var offersConnection: Bool {
        guard let problem = setup.problem else { return true }
        return problem.action?.connects == true
    }

    /// The words on the button.
    private var connectTitle: LocalizedStringKey {
        if setup.isConnecting { return "Connecting…" }
        return setup.problem?.action?.title ?? "Connect"
    }

    /// Runs the action of a problem.
    private func act(on problem: RadioProblem) {
        switch problem.action {
        case .openSettings: SystemSettingsLink.bluetooth.open()
        case .openLocalNetwork: SystemSettingsLink.localNetwork.open()
        case .tryAgain, .reconnect: connect()
        case .addRadio, .chooseRadio:
            pushRoute?.leave { [.radioSetup(.review), .radioSetup(.settings), .radioSetup(.wifi)].contains($0) }
        case .reviewSettings: dismiss()
        // Only for a saved radio, never for the one under review.
        case .editAddress, nil: break
        }
    }
}

extension PushRoute {
    /// Goes on from the chosen radio: to its settings, and over them to the review when the present radio
    /// confirmed them, or when the same attempt is made again.
    @MainActor func pushSettings(of setup: RadioSetupModel, isRetry: Bool = false) {
        push(.radioSetup(.settings))
        if isRetry || setup.skipsSettings { push(.radioSetup(.review)) }
    }
}
