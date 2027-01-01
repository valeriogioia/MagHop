// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// A way into the network in Connection: symbol, name, detail, and its status before the chevron
/// (`mvp-connection-radio` and design/radio). At accessibility sizes the status stands below.
struct RouteRow: View {
    let systemImage: String
    let title: String
    let detail: String
    /// The status; nil for a row that only opens something.
    let status: String?
    /// The color of the status with its dot; nil for an action, which has the accent and no chevron.
    let tone: MagHopTone?
    /// Whether the row opens something, which its chevron tells.
    var opens = true

    @Environment(\.magHopSettingsPane) private var settingsPane
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The row, compact in a Mac Settings pane.
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: settingsPane ? 15 : 18))
                .foregroundStyle(MagHopThemedStyle.accent)
                .frame(width: settingsPane ? 20 : 26)
                .padding(.trailing, settingsPane ? 2 : 6)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(settingsPane ? .system(size: 13, weight: .semibold) : .body.weight(.semibold))
                // On one line where it can be, a little smaller if that is what it takes.
                ViewThatFits(in: .horizontal) {
                    Text(detail).lineLimit(1)
                    Text(detail).font(settingsPane ? .system(size: 11) : .footnote).lineLimit(1)
                    Text(detail)
                }
                .font(settingsPane ? .system(size: 12) : .subheadline)
                .foregroundStyle(.secondary)
                if typeSize.isAccessibilitySize { ending }
            }
            .fixedSize(horizontal: false, vertical: true)
            // Before the room between the two, which would take half of it.
            .layoutPriority(1)
            Spacer(minLength: 0)
            if !typeSize.isAccessibilitySize { ending.fixedSize() }
            if tone != nil, opens {
                Image(systemName: "chevron.right")
                    .font(settingsPane ? .system(size: 11, weight: .semibold) : .footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, settingsPane ? MagHopStyle.settingsRowInset : 16)
        .padding(.vertical, settingsPane ? 7 : 10)
        .frame(minHeight: settingsPane ? MagHopStyle.settingsRowHeight : 60)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([title, detail, tone == nil ? nil : status].compactMap(\.self).joined(separator: ", "))
    }

    /// The status, or the action.
    @ViewBuilder private var ending: some View {
        let font: Font = settingsPane ? .system(size: 12, weight: tone == nil ? .semibold : .regular) : .subheadline.weight(.semibold)
        if let status, let tone {
            StatusLabel(tone: tone, text: status, font: font)
        } else if let status {
            Text(status).font(font).foregroundStyle(MagHopThemedStyle.accent)
        }
    }
}

/// The radio of this device in Connection: its row, and under it why it is away with the one thing to
/// do, or the note while its airtime is used up (design/radio/README.md). Without a radio, Add radio.
struct RadioRows: View {
    let setup: RadioSetupModel
    let now: Date
    /// Whether the action under the row was used, so that VoiceOver goes back to the row on success.
    @ViewState private var usedAction = false
    @AccessibilityFocusState private var isRowSpoken: Bool
    @Environment(\.pushRoute) private var pushRoute
    @Environment(\.scenePhase) private var scenePhase

    /// The rows.
    var body: some View {
        if let presentation = setup.radio.presentation {
            chosen(presentation)
        } else {
            Button { add(.method) } label: {
                RouteRow(
                    systemImage: "antenna.radiowaves.left.and.right", title: "Add radio",
                    detail: setup.hasBluetooth ? "Bluetooth LE or Wi-Fi" : "Wi-Fi", status: nil, tone: .neutral
                )
            }
            .buttonStyle(.plain)
            .accessibilityFocused($isRowSpoken)
            .modifier(returnedFocus)
        }
    }

    /// Moves VoiceOver to the row after the setup or the details, or to Add radio after a removal.
    private var returnedFocus: RadioReturnFocus {
        RadioReturnFocus(setup: setup) { isRowSpoken = true }
    }

    /// The row of the chosen radio and what stands under it.
    @ViewBuilder private func chosen(_ presentation: RadioPresentation) -> some View {
        let radio = setup.radio
        row(presentation)
            .accessibilityFocused($isRowSpoken)
            // Once for each reason and for the return, not for every new attempt.
            .onChange(of: RadioNews(isOn: presentation.isOn, problem: presentation.problem)) {
                guard !setup.isOpen else { return }
                AccessibilityNotification.Announcement(presentation.announcement).post()
                if presentation.isOn, usedAction {
                    usedAction = false
                    isRowSpoken = true
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { radio.checkPermission() }
            }
            .modifier(returnedFocus)
        if let problem = presentation.problem {
            Divider()
            RadioProblemNote(problem: problem, isTrying: radio.state == .connecting, route: presentation.name) { act(on: problem) }
        } else if let wait = radio.airtimeWait {
            Divider()
            RadioLimitNote(wait: wait, now: now)
        }
    }

    /// One button for the row, which opens Radio settings, or connects a radio that was turned off.
    @ViewBuilder private func row(_ presentation: RadioPresentation) -> some View {
        let opens = presentation.ending != .reconnect
        Button {
            if opens { pushRoute?(.radio) } else { setup.radio.reconnect() }
        } label: {
            RouteRow(
                systemImage: presentation.symbol, title: presentation.name, detail: presentation.detail,
                status: presentation.status, tone: presentation.tone, opens: opens
            )
        }
        .buttonStyle(.plain)
        .accessibilityHint(opens ? "" : presentation.status)
    }

    /// Runs the action of a problem.
    private func act(on problem: RadioProblem) {
        usedAction = true
        switch problem.action {
        case .openSettings: SystemSettingsLink.bluetooth.open()
        case .openLocalNetwork: SystemSettingsLink.localNetwork.open()
        case .tryAgain, .reconnect: setup.radio.reconnect()
        case .addRadio: add(.method)
        case .chooseRadio: add(setup.hasBluetooth ? .bluetooth : .method)
        case .reviewSettings: pushRoute?(.radio)
        case .editAddress:
            setup.beginWithAddress()
            pushRoute?(.radioSetup(.wifi))
        case nil: break
        }
    }

    /// Opens the setup.
    private func add(_ step: RadioSetupModel.Step) {
        setup.begin()
        pushRoute?(.radioSetup(step))
    }
}

/// Runs an action once Connection is back on the screen from the setup or the details of the radio. Until
/// the way back is over, the row is covered.
private struct RadioReturnFocus: ViewModifier {
    let setup: RadioSetupModel
    let focus: () -> Void

    /// The row, waiting.
    func body(content: Content) -> some View {
        content.task(id: setup.returnsToRow) {
            guard setup.returnsToRow else { return }
            try? await Task.sleep(for: .milliseconds(700))
            if !Task.isCancelled, setup.takeReturn() { focus() }
        }
    }
}

/// What VoiceOver says about a radio once: that it is on, or why it is not.
private struct RadioNews: Equatable {
    let isOn: Bool
    let problem: RadioProblem?
}

extension RadioPresentation {
    /// The symbol of the way to the radio. The system has no Bluetooth symbol for apps, so such a radio
    /// shows its waves.
    var symbol: String { Self.symbol(isWiFi: isWiFi) }

    /// See `symbol`.
    static func symbol(isWiFi: Bool) -> String {
        isWiFi ? "wifi" : "antenna.radiowaves.left.and.right"
    }

    /// The color of the status; nil while the row offers to connect again.
    var tone: MagHopTone? {
        switch ending {
        case .connected: .good
        case .connecting: .progress
        case .listenOnly, .disconnected: .neutral
        case .reconnect: nil
        }
    }
}

/// A note under a row of a radio, over the whole width of its card: a symbol and a sentence.
struct RadioNote<Action: View>: View {
    /// What the note is about, by its color.
    enum Look {
        /// Something that stopped, or a fact.
        case neutral
        case information
        case warning
        /// A value that cannot be used.
        case wrong
    }

    let systemImage: String
    let text: AttributedString
    let look: Look
    /// The way into the network that the note is about, which VoiceOver names before the sentence; nil where
    /// the screen is about one way alone.
    var route: String?
    /// What to do, if anything.
    @ViewBuilder let action: () -> Action

    @ViewState private var width: CGFloat = 0
    @Environment(\.magHopSettingsPane) private var settingsPane
    @Environment(\.isDuo) private var isDuo
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The note, with its action beside the sentence where there is room, else under it.
    var body: some View {
        HStack(alignment: isBeside ? .center : .firstTextBaseline, spacing: 10) {
            Image(systemName: systemImage)
                .foregroundStyle(symbolStyle)
                .accessibilityHidden(true)
            if isBeside {
                sentence
                Spacer(minLength: 0)
                action()
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    sentence
                    action()
                }
                Spacer(minLength: 0)
            }
        }
        .font(settingsPane ? .system(size: 12) : .subheadline)
        .padding(.horizontal, settingsPane ? MagHopStyle.settingsRowInset : 16)
        .padding(.vertical, settingsPane ? 9 : 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .background { Rectangle().fill(fill) }
    }

    /// The sentence, over as many lines as it needs.
    private var sentence: some View {
        Text(text)
            .accessibilityLabel(route.map { Text(verbatim: "\($0). \(String(text.characters))") } ?? Text(text))
            .foregroundStyle(look == .wrong ? AnyShapeStyle(MagHopTone.badText) : AnyShapeStyle(.foreground))
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Whether the action stands beside the sentence: on iPad and Mac, with room for both.
    private var isBeside: Bool {
        settingsPane || (!MagHopDevice.isPhone && !isDuo && width >= 420 && !typeSize.isAccessibilitySize)
    }

    /// The color of the symbol.
    private var symbolStyle: AnyShapeStyle {
        switch look {
        case .neutral: AnyShapeStyle(.secondary)
        case .information: AnyShapeStyle(MagHopThemedStyle.accent)
        case .warning: AnyShapeStyle(MagHopTone.warningText)
        case .wrong: AnyShapeStyle(MagHopTone.badText)
        }
    }

    /// The background.
    private var fill: AnyShapeStyle {
        switch look {
        case .neutral: AnyShapeStyle(MagHopThemedStyle.mutedFill)
        case .information: AnyShapeStyle(MagHopThemedStyle.infoFill)
        case .warning: AnyShapeStyle(MagHopTone.warningFill)
        case .wrong: AnyShapeStyle(MagHopTone.badFill)
        }
    }
}

extension RadioNote where Action == EmptyView {
    /// Creates a note that only tells something.
    init(systemImage: String = "info.circle", text: AttributedString, look: Look, route: String? = nil) {
        self.init(systemImage: systemImage, text: text, look: look, route: route) { EmptyView() }
    }

    /// Creates the guidance under a setting.
    init(_ note: RadioSettingsModel.Note) {
        self.init(text: AttributedString(note.text), look: note == .highPower ? .warning : .information)
    }

    /// Creates the reason why a frequency cannot be used.
    init(_ error: RadioSettingsModel.FrequencyError) {
        self.init(text: AttributedString(error.text), look: .wrong)
    }
}

/// Why a radio is away, with the action that helps.
struct RadioProblemNote: View {
    let problem: RadioProblem
    /// Whether an attempt runs, so that another one would only cut it short.
    let isTrying: Bool
    /// Whether an action that connects the radio stands here; false where the screen has its own button.
    var offersConnection = true
    /// The name of the radio, which VoiceOver says with the note and its button; nil where the screen is about
    /// the radio alone.
    var route: String?
    let act: () -> Void
    @Environment(\.magHopSettingsPane) private var settingsPane
    @Environment(\.isDuo) private var isDuo

    /// The sentence and the button.
    var body: some View {
        RadioNote(systemImage: "info.circle", text: AttributedString(problem.text), look: .neutral, route: route) {
            if let action = problem.action, offersConnection || !action.connects {
                button(action)
                    .disabled(isTrying && action.connects)
                    .accessibilityLabel(route.map { Text("\(Text(action.title)), \($0)") } ?? Text(action.title))
            }
        }
    }

    /// The action: a capsule on iPad and Mac, words of the full height of a target elsewhere.
    @ViewBuilder private func button(_ action: RadioProblem.Action) -> some View {
        #if os(macOS)
        Button(action.title, action: act)
            .buttonStyle(.macPanel(.plain))
            .fixedSize()
        #else
        if MagHopDevice.isPhone || isDuo {
            Button(action: act) {
                Text(action.title)
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: MagHopStyle.minimumTarget, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .tint(MagHopThemedStyle.accent)
            .buttonStyle(.borderless)
        } else {
            Button(action: act) {
                MagHopCompactActionLabel(title: action.title)
                    .frame(minHeight: MagHopStyle.minimumTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
        }
        #endif
    }
}

extension RadioProblem.Action {
    /// The words on the button; the settings of the system have their own name on the Mac.
    var title: LocalizedStringKey {
        switch self {
        case .openSettings, .openLocalNetwork: SystemSettingsLink.buttonTitle
        case .tryAgain: "Try again"
        case .reconnect: "Reconnect"
        case .addRadio: "Add radio"
        case .chooseRadio: "Choose radio"
        case .reviewSettings: "Review settings"
        case .editAddress: "Edit address"
        }
    }
}

/// The neutral note under a radio that used up its airtime: no error, since everything else works.
struct RadioLimitNote: View {
    let wait: RadioModel.AirtimeWait
    let now: Date

    /// A clock and the sentence, with the time in bold when one is known.
    var body: some View {
        RadioNote(systemImage: "clock", text: text, look: .neutral)
            .foregroundStyle(.secondary)
            .accessibilityElement(children: .combine)
    }

    /// The sentence.
    private var text: AttributedString {
        let note = RadioPresentation.limitNote(wait, now: now)
        var text = AttributedString(note.text)
        if let time = note.time, let range = text.range(of: time, options: .backwards) {
            text[range].inlinePresentationIntent = .stronglyEmphasized
            text[range].foregroundColor = .primary
        }
        return text
    }
}

extension View {
    /// Says each change of the overall connection once with VoiceOver, never a new attempt or a retry time.
    func announcesConnection(_ model: MessengerModel) -> some View {
        onChange(of: model.overallStatus) { previous, status in
            guard let text = status.announcement(from: previous) else { return }
            AccessibilityNotification.Announcement(text).post()
        }
    }

    /// Says once with VoiceOver that the radio used up its airtime, however many messages wait.
    func announcesRadioLimit(_ model: MessengerModel) -> some View {
        onChange(of: model.radio?.airtimeWait != nil) { _, waits in
            guard waits, let wait = model.radio?.airtimeWait else { return }
            AccessibilityNotification.Announcement(RadioPresentation.limitNote(wait, now: Date()).text).post()
        }
    }
}
