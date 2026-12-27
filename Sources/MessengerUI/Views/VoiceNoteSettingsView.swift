// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Settings → Preferences → Voice notes (RM-086 and RM-088, `mvp-voice-settings-*`): Skip
/// pause at the start, off by default (choosing here also suppresses the one-time suggestion),
/// then Transcription: Automatic transcription, off by default and enabled only after the
/// on-device explanation and speech access, and the transcription language, Automatic by
/// default. The two settings stay independent.
struct VoiceNoteSettingsView: View {
    /// The app model, for speech access.
    @Bindable var model: MessengerModel
    /// The device's voice note preferences.
    @State private var preferences = VoiceNotePreferences.shared
    /// The device's transcription preferences.
    @State private var transcription = VoiceTranscriptionPreferences.shared
    /// Whether the on-device explanation shows under the switch, before enabling it.
    @State private var explaining = false
    /// Whether speech access is off, with Open Settings.
    @State private var accessOff = false
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// What the switch does, under it.
    static let explanation = "Trim opening silence on send and skip it on playback."
    /// What stays on the device.
    static let deviceNote = VoiceTranscriptText.deviceNote
    /// What the switch does, under it in the Mac Settings pane (`voice` board).
    static let paneExplanation = "Trim opening silence from new recordings and skip it when listening. Received files stay intact."
    /// What Automatic transcription does, under the group in the Mac Settings pane.
    static let paneAutomaticHint = "Transcribe new voice notes you receive on this device. You can still transcribe any playable voice note manually."
    /// The language and where transcripts stay, the last note of the Mac Settings pane.
    static let paneDeviceNote = "Automatic uses your device language. Transcripts stay on this device."

    /// The Settings row summary: "Opening pauses kept" or "Opening pauses skipped".
    static func summary(skipping: Bool) -> String {
        skipping ? "Opening pauses skipped" : "Opening pauses kept"
    }

    /// The switch and its explanations.
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("Voice notes")
                    .magHopLargeTitle()
                    .accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: 10) {
                    // The Mac board titles this group like Transcription (`voice` board).
                    if settingsPane {
                        SectionTitle(text: "Recording and playback")
                    }
                    RowGroup {
                        Toggle(isOn: Binding(
                            get: { preferences.skipsOpeningPause },
                            set: { preferences.chooseInSettings($0) }
                        )) {
                            Text("Skip pause at the start")
                                .font(.body.weight(.semibold))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .magHopSwitch()
                        .magHopGroupRowInsets(vertical: 8, minHeight: 54)
                        .accessibilityHint(settingsPane ? Self.paneExplanation : Self.explanation)
                    }
                    Text(settingsPane ? Self.paneExplanation : Self.explanation)
                        .magHopSettingsNote()
                        .accessibilityHidden(true)
                }
                transcriptionSection
                // The Mac board ends Transcription with a plain note instead (`voice` board).
                if !settingsPane {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionTitle(text: "On this device")
                        Text(Self.deviceNote)
                            .magHopSettingsNote()
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .magHopScreenInsets(top: 12)
            .padding(.bottom, 24)
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .magHopNavigationTitle()
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, accessOff else { return }
            Task { await recheckAccess() }
        }
    }

    /// Automatic transcription, the language row, the hint and the consent or recovery line.
    private var transcriptionSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Transcription")
            RowGroup {
                Toggle(isOn: Binding(
                    get: { transcription.isAutomatic },
                    set: { setAutomatic($0) }
                )) {
                    Text("Automatic transcription")
                        .font(.body.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .magHopSwitch()
                .magHopGroupRowInsets(vertical: 8, minHeight: 54)
                .accessibilityHint(settingsPane ? Self.paneAutomaticHint : VoiceTranscriptText.automaticHint)
                Divider().magHopGroupDividerInsets(leading: 16)
                if settingsPane {
                    languageMenuRow
                } else {
                    NavigationLink {
                        TranscriptionLanguageSettingsView(transcription: transcription)
                            .clearOfDuoFold(.above)
                    } label: {
                        CardRow(systemImage: nil, title: "Transcription language", subtitle: transcription.language.title, showsChevron: true)
                    }
                    .buttonStyle(.plain)
                }
            }
            Text(settingsPane ? Self.paneAutomaticHint : VoiceTranscriptText.automaticHint)
                .magHopSettingsNote()
                .accessibilityHidden(true)
            if settingsPane {
                Text(Self.paneDeviceNote)
                    .magHopSettingsNote()
            }
            if explaining {
                consentPrompt
            } else if accessOff {
                HStack {
                    Text(VoiceTranscriptText.accessOff)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Button(SystemSettingsLink.buttonTitle) { openSystemSettings() }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(MagHopThemedStyle.accent)
                        .buttonStyle(.plain)
                        .frame(minHeight: MagHopStyle.minimumTarget)
                }
                .padding(.horizontal, 4)
            }
        }
    }

    /// The Mac Settings pane's Transcription language row (`voice` board, review 13): the label
    /// leading and the language in a trailing menu, which applies at once to future transcripts.
    /// A long language name wraps the label before it truncates the menu.
    private var languageMenuRow: some View {
        var languages = VoiceTranscriptionLanguage.suggested
        if !languages.contains(transcription.language) {
            languages.append(transcription.language)
        }
        return SettingsPickerRow(
            title: "Transcription language",
            selection: Binding(get: { transcription.language }, set: { transcription.setLanguage($0) }),
            choices: languages,
            label: \.title,
            hint: VoiceTranscriptText.languageHint
        )
    }

    /// The on-device explanation, with Continue and Not Now, before the switch turns on.
    private var consentPrompt: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(VoiceTranscriptText.consent)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 20) {
                Button("Continue") { Task { await enableAfterConsent() } }
                Button("Not Now") { explaining = false }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(MagHopThemedStyle.accent)
            .buttonStyle(.plain)
            .frame(minHeight: MagHopStyle.minimumTarget)
        }
        .padding(.horizontal, 4)
    }

    /// Turning on explains first; turning off keeps completed transcripts.
    private func setAutomatic(_ enabled: Bool) {
        if enabled {
            explaining = true
        } else {
            explaining = false
            transcription.setAutomatic(false)
        }
    }

    /// Continue: records consent, asks iOS once if needed, and turns the switch on only when
    /// speech access is allowed.
    private func enableAfterConsent() async {
        explaining = false
        let access = await model.voiceTranscription.requestAccessForAutomatic()
        if access == .granted {
            accessOff = false
            transcription.setAutomatic(true)
            AccessibilityNotification.Announcement("Automatic transcription on").post()
        } else {
            accessOff = true
        }
    }

    /// Checks access again after a return from Settings.
    private func recheckAccess() async {
        await model.voiceTranscription.recheckAccess()
        if model.voiceTranscription.access == .granted {
            accessOff = false
        }
    }

    /// Opens this app's page in the Settings app.
    private func openSystemSettings() {
        SystemSettingsLink.speechRecognition.open()
    }
}

/// Settings → Voice notes → Transcription language: Automatic (the device language) or one
/// language, for future transcripts only.
struct TranscriptionLanguageSettingsView: View {
    /// The device's transcription preferences.
    let transcription: VoiceTranscriptionPreferences

    /// The title, the rows and the hint.
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Transcription language")
                    .magHopLargeTitle()
                    .accessibilityAddTraits(.isHeader)
                TranscriptionLanguageRows(selected: transcription.language) { language in
                    transcription.setLanguage(language)
                }
                Text(VoiceTranscriptText.languageHint)
                    .magHopSettingsNote()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .magHopScreenInsets(top: 12)
            .padding(.bottom, 24)
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .magHopNavigationTitle()
    }
}

/// The Voice notes row of Settings → Preferences, with the saved choice.
struct VoiceNoteSettingsRow: View {
    /// The device's voice note preferences.
    @State private var preferences = VoiceNotePreferences.shared

    /// The row.
    var body: some View {
        NavigationLink(value: MainRoute.voiceNotes) {
            CardRow(
                systemImage: "mic",
                title: "Voice notes",
                subtitle: VoiceNoteSettingsView.summary(skipping: preferences.skipsOpeningPause),
                showsChevron: true
            )
        }
        .buttonStyle(.plain)
    }
}
