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
    let status: String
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
        .accessibilityLabel(tone == nil ? "\(title), \(detail)" : "\(title), \(detail), \(status)")
    }

    /// The status, or the action.
    @ViewBuilder private var ending: some View {
        let font: Font = settingsPane ? .system(size: 12, weight: tone == nil ? .semibold : .regular) : .subheadline.weight(.semibold)
        if let tone {
            StatusLabel(tone: tone, text: status, font: font)
        } else {
            Text(status).font(font).foregroundStyle(MagHopThemedStyle.accent)
        }
    }
}

/// The radio of this device in Connection: its row, and under it why it is away with the one thing to
/// do, or the note while its airtime is used up (design/radio/README.md).
struct RadioRows: View {
    let radio: RadioModel
    let presentation: RadioPresentation
    let now: Date
    @ViewState private var showsSetup = false
    /// Whether the action under the row was used, so that VoiceOver goes back to the row on success.
    @ViewState private var usedAction = false
    @AccessibilityFocusState private var isRowSpoken: Bool
    @Environment(\.pushRoute) private var pushRoute
    @Environment(\.scenePhase) private var scenePhase

    /// The row and what stands under it.
    var body: some View {
        row
            .accessibilityFocused($isRowSpoken)
            // Once for each reason and for the return, not for every new attempt.
            .onChange(of: RadioNews(isOn: presentation.isOn, problem: presentation.problem)) {
                AccessibilityNotification.Announcement(presentation.announcement).post()
                if presentation.isOn, usedAction {
                    usedAction = false
                    isRowSpoken = true
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { radio.checkPermission() }
            }
            .radioSetup(radio, isPresented: $showsSetup)
        if let problem = presentation.problem {
            Divider()
            RadioProblemNote(problem: problem, isTrying: radio.state == .connecting) { act(on: problem) }
        } else if let wait = radio.airtimeWait {
            Divider()
            RadioLimitNote(wait: wait, now: now)
        }
    }

    /// One button for the row, which opens Radio settings or connects the radio again. A radio that is
    /// away or connecting has nothing to open: what helps stands under it.
    @ViewBuilder private var row: some View {
        switch presentation.ending {
        case .connected, .listenOnly:
            Button { pushRoute?(.radio) } label: { label(opens: true) }
                .buttonStyle(.plain)
        case .reconnect:
            Button(action: radio.reconnect) { label(opens: false) }
                .buttonStyle(.plain)
                .accessibilityHint(presentation.status)
        case .connecting, .disconnected:
            label(opens: false)
        }
    }

    /// The symbol, the name, the method and the status.
    private func label(opens: Bool) -> some View {
        RouteRow(
            systemImage: presentation.symbol, title: presentation.name, detail: presentation.detail,
            status: presentation.status, tone: presentation.tone, opens: opens
        )
    }

    /// Runs the action of a problem.
    private func act(on problem: RadioProblem) {
        usedAction = true
        switch problem.action {
        case .openSettings: SystemSettingsLink.bluetooth.open()
        case .tryAgain, .reconnect: radio.reconnect()
        case .addRadio, .chooseRadio: showsSetup = true
        case .reviewSettings: pushRoute?(.radio)
        case nil: break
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
    var symbol: String {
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
    }

    let systemImage: String
    let text: AttributedString
    let look: Look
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
        Text(text).fixedSize(horizontal: false, vertical: true)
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
        }
    }

    /// The background.
    private var fill: AnyShapeStyle {
        switch look {
        case .neutral: AnyShapeStyle(MagHopThemedStyle.mutedFill)
        case .information: AnyShapeStyle(MagHopThemedStyle.infoFill)
        case .warning: AnyShapeStyle(MagHopTone.warningFill)
        }
    }
}

extension RadioNote where Action == EmptyView {
    /// Creates a note that only tells something.
    init(systemImage: String = "info.circle", text: AttributedString, look: Look) {
        self.init(systemImage: systemImage, text: text, look: look) { EmptyView() }
    }
}

/// Why a radio is away, with the action that helps.
struct RadioProblemNote: View {
    let problem: RadioProblem
    /// Whether an attempt runs, so that another one would only cut it short.
    let isTrying: Bool
    let act: () -> Void
    @Environment(\.magHopSettingsPane) private var settingsPane
    @Environment(\.isDuo) private var isDuo

    /// The sentence and the button.
    var body: some View {
        RadioNote(systemImage: "info.circle", text: AttributedString(problem.text), look: .neutral) {
            if let action = problem.action {
                button(action)
                    .disabled(isTrying && action.connects)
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
        case .openSettings: SystemSettingsLink.buttonTitle
        case .tryAgain: "Try again"
        case .reconnect: "Reconnect"
        case .addRadio: "Add radio"
        case .chooseRadio: "Choose radio"
        case .reviewSettings: "Review settings"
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
    /// Shows the setup of a radio. Only the trial of debug builds exists so far, and no release build
    /// has a radio.
    @ViewBuilder
    func radioSetup(_ radio: RadioModel, isPresented: Binding<Bool>) -> some View {
        #if DEBUG
        sheet(isPresented: isPresented) { RadioTrialView(radio: radio) }
        #else
        self
        #endif
    }

    /// Says once with VoiceOver that the radio used up its airtime, however many messages wait.
    func announcesRadioLimit(_ model: MessengerModel) -> some View {
        onChange(of: model.radio?.airtimeWait != nil) { _, waits in
            guard waits, let wait = model.radio?.airtimeWait else { return }
            AccessibilityNotification.Announcement(RadioPresentation.limitNote(wait, now: Date()).text).post()
        }
    }
}
