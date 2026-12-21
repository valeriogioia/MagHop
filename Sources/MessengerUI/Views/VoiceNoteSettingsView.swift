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
                    RowGroup {
                        Toggle(isOn: Binding(
                            get: { preferences.skipsOpeningPause },
                            set: { preferences.chooseInSettings($0) }
                        )) {
                            Text("Skip pause at the start")
                                .font(.body.weight(.semibold))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .frame(minHeight: 54)
                        .accessibilityHint(Self.explanation)
                    }
                    Text(Self.explanation)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                        .accessibilityHidden(true)
                }
                transcriptionSection
                VStack(alignment: .leading, spacing: 10) {
                    SectionTitle(text: "On this device")
                    Text(Self.deviceNote)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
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
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .frame(minHeight: 54)
                .accessibilityHint(VoiceTranscriptText.automaticHint)
                Divider().padding(.leading, 16)
                if settingsPane {
                    languageMenuRow
                } else {
                    NavigationLink {
                        TranscriptionLanguageSettingsView(transcription: transcription)
                    } label: {
                        CardRow(systemImage: nil, title: "Transcription language", subtitle: transcription.language.title, showsChevron: true)
                    }
                    .buttonStyle(.plain)
                }
            }
            Text(VoiceTranscriptText.automaticHint)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
                .accessibilityHidden(true)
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
                        .foregroundStyle(MagHopStyle.accent)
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
        return HStack(spacing: 10) {
            Text("Transcription language")
                .font(.body.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHidden(true)
            Picker("Transcription language", selection: Binding(
                get: { transcription.language },
                set: { transcription.setLanguage($0) }
            )) {
                ForEach(languages, id: \.self) { language in
                    Text(language.title).tag(language)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
            .accessibilityHint(VoiceTranscriptText.languageHint)
        }
        .magHopGroupRowInsets(minHeight: 52)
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
            .foregroundStyle(MagHopStyle.accent)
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
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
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
