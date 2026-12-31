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

    @Environment(\.magHopSettingsPane) private var settingsPane
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The row, compact in a Mac Settings pane.
    var body: some View {
        HStack(spacing: settingsPane ? 10 : 14) {
            Image(systemName: systemImage)
                .font(.system(size: settingsPane ? 15 : 18))
                .foregroundStyle(MagHopThemedStyle.accent)
                .frame(width: settingsPane ? 20 : 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(settingsPane ? .system(size: 13, weight: .semibold) : .body.weight(.semibold))
                Text(detail)
                    .font(settingsPane ? .system(size: 12) : .subheadline)
                    .foregroundStyle(.secondary)
                if typeSize.isAccessibilitySize { ending }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if !typeSize.isAccessibilitySize { ending.fixedSize() }
            if tone != nil {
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

/// The radio of this device in Connection, with the note under it while its airtime is used up.
struct RadioRows: View {
    let radio: RadioModel
    let presentation: RadioPresentation
    let now: Date
    @ViewState private var showsRadio = false

    /// One button for the row: it opens the radio, or connects it again.
    var body: some View {
        Button {
            if presentation.ending == .reconnect { radio.reconnect() } else { showsRadio = true }
        } label: {
            // The system has no Bluetooth symbol for apps, so the radio shows its waves.
            RouteRow(
                systemImage: presentation.isWiFi ? "wifi" : "antenna.radiowaves.left.and.right",
                title: presentation.name, detail: presentation.detail, status: presentation.status, tone: tone
            )
        }
        .buttonStyle(.plain)
        .accessibilityHint(presentation.ending == .reconnect ? presentation.status : "")
        .onChange(of: presentation.ending == .connected) {
            AccessibilityNotification.Announcement(presentation.spoken).post()
        }
        #if DEBUG
        .sheet(isPresented: $showsRadio) { RadioTrialView(radio: radio) }
        #endif
        if let wait = radio.airtimeWait {
            Divider()
            RadioLimitNote(wait: wait, now: now)
        }
    }

    /// The color of the status; nil while the row offers to connect again.
    private var tone: MagHopTone? {
        switch presentation.ending {
        case .connected: .good
        case .connecting: .progress
        case .reconnect: nil
        }
    }
}

/// The neutral note under a radio that used up its airtime: no error, since everything else works.
struct RadioLimitNote: View {
    let wait: RadioModel.AirtimeWait
    let now: Date
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// A clock and the sentence, with the time in bold when one is known.
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "clock")
                .accessibilityHidden(true)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .font(settingsPane ? .system(size: 12) : .subheadline)
        .foregroundStyle(.secondary)
        .padding(.horizontal, settingsPane ? MagHopStyle.settingsRowInset : 16)
        .padding(.vertical, settingsPane ? 9 : 12)
        .background { Rectangle().fill(MagHopThemedStyle.mutedFill) }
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
    /// Says once with VoiceOver that the radio used up its airtime, however many messages wait.
    func announcesRadioLimit(_ model: MessengerModel) -> some View {
        onChange(of: model.radio?.airtimeWait != nil) { _, waits in
            guard waits, let wait = model.radio?.airtimeWait else { return }
            AccessibilityNotification.Announcement(RadioPresentation.limitNote(wait, now: Date()).text).post()
        }
    }
}
