// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// Connection at the end of the first setup with a radio and no server (`first-connected`, `first-failed`
/// and `first-listen` in design/radio): the radio as it is, a sentence, the action that helps, Choose a
/// server and Open chats. It has no Back: the setup ends here, or goes on from one of its actions.
struct FirstRadioView: View {
    let setup: RadioSetupModel
    let result: FirstRadioResult
    /// Runs an action.
    let act: (FirstRadioResult.Action) -> Void

    /// Whether the user went away to allow the local network, so that the return starts one attempt.
    @ViewState private var checksOnReturn = false
    @Environment(\.setupPanel) private var panel
    @Environment(\.scenePhase) private var scenePhase

    /// The page: a screen, or the centered panel of the setup in a wide window.
    var body: some View {
        Group {
            if panel {
                SetupPanelPage {
                    SetupPanelHeader(
                        title: "Connection", message: nil,
                        systemImage: result.presentation.problem == nil ? "point.3.connected.trianglepath.dotted" : "info.circle"
                    )
                    summary
                        .multilineTextAlignment(.leading)
                        #if os(macOS)
                        // The compact rows of the Mac panes.
                        .environment(\.magHopSettingsPane, true)
                        #endif
                    VStack(spacing: 6) { buttons }
                        .padding(.top, 18)
                }
                .navigationBarHiddenOnIOS()
            } else {
                SettingsContactScreen(title: "Connection") {
                    VStack(alignment: .leading, spacing: MagHopStyle.groupGap) {
                        summary
                        VStack(spacing: 4) { buttons }
                    }
                }
                .magHopNavigationTitle()
            }
        }
        .navigationBarBackButtonHidden(true)
        // Once for each reason and for the return, not for every new attempt.
        .onChange(of: News(isOn: result.presentation.isOn, note: result.note), initial: true) { _, news in
            guard news.isOn || news.note != nil, !setup.isOpen else { return }
            AccessibilityNotification.Announcement(spoken).post()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            setup.radio.checkPermission()
            if checksOnReturn { setup.radio.reconnect() }
            checksOnReturn = false
        }
    }

    /// The radio with its note, and the sentence below one that carries messages.
    private var summary: some View {
        VStack(alignment: .leading, spacing: 12) {
            FirstRadioCard(result: result) { act(.editSettings) }
            if result.presentation.ending == .connected { RadioSetupNote(text: FirstRadioResult.readyNote) }
        }
    }

    /// The actions in their order, the first one as the main one.
    private var buttons: some View {
        ForEach(result.actions, id: \.self) { action in
            let isPrimary = action == result.actions.first
            // More presses would only cut a running attempt short.
            let isWaiting = result.isTrying && Self.connects(action)
            button(isWaiting ? "Connecting…" : Self.title(of: action), isPrimary: isPrimary) { perform(action) }
                .keyboardShortcut(isPrimary ? .defaultAction : nil)
                .disabled(isWaiting)
        }
    }

    /// A button in the style of the page.
    @ViewBuilder private func button(_ title: LocalizedStringKey, isPrimary: Bool, action: @escaping () -> Void) -> some View {
        switch (panel, isPrimary) {
        case (true, true): SetupPanelButton(title: title, isPrimary: true, layout: Self.mainLayout, action: action)
        case (true, false): SetupPanelQuietButton(title: title, action: action)
        case (false, true): MagHopPrimaryButton(title: title, action: action)
        case (false, false): MagHopSecondaryButton(title: title, action: action)
        }
    }

    /// The main button: the whole width on iPad, and as wide as Connect before it on the Mac.
    private static var mainLayout: SetupPanelButton.Layout {
        #if os(macOS)
        .footer
        #else
        .panelAction
        #endif
    }

    /// Runs an action, and remembers the visit to the settings of the system.
    private func perform(_ action: FirstRadioResult.Action) {
        checksOnReturn = action == .recover(.openLocalNetwork)
        act(action)
    }

    /// Whether the action starts an attempt.
    private static func connects(_ action: FirstRadioResult.Action) -> Bool {
        if case .recover(let recovery) = action { recovery.connects } else { false }
    }

    /// The words on a button.
    static func title(of action: FirstRadioResult.Action) -> LocalizedStringKey {
        switch action {
        case .recover(let recovery): recovery.title
        case .editAddress: "Edit address"
        case .editSettings: "Edit radio settings"
        case .chooseServer: "Choose a server"
        case .openChats: "Open chats"
        }
    }

    /// The row and its note as VoiceOver says them.
    private var spoken: String {
        [result.presentation.spoken, result.note].compactMap(\.self).joined(separator: ". ")
    }

    /// What VoiceOver says once.
    private struct News: Equatable {
        let isOn: Bool
        let note: String?
    }
}

/// The card of the radio: its row, which opens the settings of a radio that is on, and the note.
private struct FirstRadioCard: View {
    let result: FirstRadioResult
    let openSettings: () -> Void
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The card.
    var body: some View {
        RowGroup {
            if result.presentation.isOn {
                Button(action: openSettings) { row }
                    .buttonStyle(.plain)
            } else {
                row
            }
            if let note = result.note {
                Divider()
                RadioNote(text: AttributedString(note), look: .neutral)
                    .accessibilityElement(children: .combine)
            }
        }
        // The note follows the corners of the card.
        .clipShape(RoundedRectangle(
            cornerRadius: settingsPane ? MagHopStyle.settingsGroupRadius : MagHopStyle.groupRadius, style: .continuous
        ))
    }

    /// The radio with its state. One that is away has no settings to change.
    private var row: some View {
        let radio = result.presentation
        let isOff = radio.ending == .reconnect
        return RouteRow(
            systemImage: radio.symbol, title: radio.name, detail: isOff ? radio.settingsDetail : radio.detail,
            status: isOff ? "Disconnected" : radio.status, tone: radio.tone ?? .neutral, opens: radio.isOn
        )
    }
}
