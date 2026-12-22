// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// The voice note recorder shown in place of the composer bar (`mvp-attachment-voice-*`):
/// the microphone permission and its "access is off" sheet, then **Cancel**, the elapsed
/// time, the live meter and **Stop**; Stop opens review, where the take can be played,
/// recorded again, discarded or added. On the Mac every phase, review included, is one
/// compact row in the composer's place. Only **Add** hands it to the composer; sending stays a
/// separate tap there.
///
/// The prototype shows review as the draft tray item; here the recorder keeps the take until
/// Add so that a take never reaches the draft without a choice (see `VoiceRecorderFlow`).
///
/// With Skip pause at the start on (RM-086), the take's opening silence is cut before it is
/// encoded; review plays the cut take at 1× and shows "1.4 s removed from the start" with
/// **Keep original**, which encodes the whole take again (`mvp-voice-pause-*`, Review).
struct VoiceRecorderView: View {
    /// Receives the note to keep, or nil. Called exactly once.
    let finish: @MainActor (VoiceNoteDraft?) -> Void

    @State private var flow = VoiceRecorderFlow()
    @State private var take = VoiceTake()
    @State private var capture = VoiceCapture()
    @State private var reviewKey = UUID().uuidString
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    /// Creates the recorder.
    ///
    /// - Parameter finish: Receives the kept note, or nil on cancel.
    init(finish: @escaping @MainActor (VoiceNoteDraft?) -> Void) {
        self.finish = finish
    }

    /// The bar for the current phase, and the access sheet (iOS) or row (Mac).
    var body: some View {
        #if os(macOS)
        macBody
        #else
        touchBody
        #endif
    }

    #if os(macOS)
    /// The Mac recorder (`record` board): one row in place of the composer field, and the
    /// "access is off" row with Open System Settings… instead of a sheet. Access is checked
    /// again when MagHop becomes the active app, after a trip to System Settings.
    private var macBody: some View {
        macContent
            .onAppear {
                guard flow.phase == .idle else { return }
                perform(flow.start(access: VoiceCapture.access))
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                perform(flow.accessChanged(VoiceCapture.access))
            }
            .onExitCommand {
                // Escape: discard the take, as the close button does; the draft stays.
                perform(flow.cancel())
            }
            .onDisappear {
                capture.stop()
                VoiceNotePlayer.shared.stop(key: reviewKey)
            }
    }

    /// The Mac row for the phase.
    @ViewBuilder
    private var macContent: some View {
        switch flow.phase {
        case .accessOff(let restricted):
            macAccessRow(restricted: restricted)
        case .idle, .askingPermission, .finished, .encoding:
            macRecordingRow(waiting: true)
        case .recording:
            macRecordingRow(waiting: false)
        case .review(let note):
            macReviewRow(note)
        case .failed(let message):
            macFailureRow(message)
        }
    }

    /// Discard, "Recording…", the live meter, the elapsed time and Stop, in the composer's
    /// place (`.recorder` on the board).
    private func macRecordingRow(waiting: Bool) -> some View {
        HStack(spacing: 12) {
            MacHeaderButton(title: "Discard recording", systemImage: "xmark", tint: .secondary) {
                perform(flow.cancel())
            }
            .help("Discard recording (Esc)")
            Text(flow.phase == .askingPermission ? "Waiting for access…" : "Recording…")
                .font(.system(size: 13.5, weight: .semibold))
                .lineLimit(1)
                .fixedSize()
            VoiceLevelMeter(levels: take.levels, count: take.levelCount, tint: AnyShapeStyle(MagHopThemedStyle.accent), barWidth: 3)
                .frame(height: 22)
            Text(VoiceNoteText.clock(take.duration))
                .font(.system(size: 13))
                .monospacedDigit()
                .accessibilityLabel("Recording time")
                .accessibilityValue(VoiceNoteText.spokenDuration(take.duration))
            Button {
                perform(flow.stop())
            } label: {
                Group {
                    if waiting {
                        ProgressView().controlSize(.small)
                    } else {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(MagHopStyle.error)
                            .frame(width: 12, height: 12)
                    }
                }
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(waiting)
            .keyboardShortcut(.return, modifiers: [])
            .help("Stop recording and review (Return)")
            .accessibilityLabel("Stop recording and review")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .frame(minHeight: 52)
        .background(MagHopSurface.field, in: RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous)
                .strokeBorder(ConversationStyle.hairline, lineWidth: 1)
        }
    }

    /// Review on the Mac, in the recorder row's place (`.recorder` in review on the `record`
    /// board, which has no board of its own): Discard, Play, "Review voice note", the
    /// waveform with seeking, the position, Record again and **Add to message**. A take cut by
    /// Skip pause at the start shows the notice and **Keep original** under a hairline.
    /// Return adds the take, Escape discards it; nothing is sent from here.
    private func macReviewRow(_ note: VoiceNoteDraft) -> some View {
        let player = VoiceNotePlayer.shared
        let playing = player.isPlaying(reviewKey)
        let position = player.position(of: reviewKey)
        let duration = player.range(of: reviewKey, received: false)?.playableDuration ?? note.duration ?? 0
        let colors = ConversationColors(theme: theme, scheme: colorScheme)
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                MacHeaderButton(title: "Discard recording", systemImage: "xmark", tint: .secondary) {
                    perform(flow.cancel())
                }
                .help("Discard recording (Esc)")
                Button {
                    toggleReview(note)
                } label: {
                    ZStack {
                        Circle().fill(colors.accentTile)
                        if player.loadingKey == reviewKey {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: playing ? "pause.fill" : "play.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(colors.accent)
                        }
                    }
                    .frame(width: 30, height: 30)
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(playing ? "Pause" : "Play")
                .accessibilityLabel(VoiceNoteText.controlLabel(owner: "Draft", duration: duration, isPlaying: playing))
                Text("Review voice note")
                    .font(.system(size: 13.5, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
                VoiceWaveformSlider(
                    bars: player.bars(of: reviewKey, received: false) ?? VoiceWaveform.placeholder,
                    position: position,
                    duration: duration,
                    played: colors.accent,
                    unplayed: colors.accent.opacity(0.35),
                    seek: { time in seekReview(note, to: time) }
                )
                .frame(minWidth: 60)
                .frame(height: 22)
                Text(VoiceNoteText.position(position, of: duration))
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
                    .accessibilityLabel("Position")
                    .accessibilityValue(VoiceNoteText.position(position, of: duration))
                MacHeaderButton(title: "Record again", systemImage: "arrow.counterclockwise", tint: .secondary) {
                    reviewKey = UUID().uuidString
                    take = VoiceTake()
                    perform(flow.recordAgain())
                }
                Button("Add to message") { perform(flow.add()) }
                    .buttonStyle(.macPanel(.main))
                    .keyboardShortcut(.return, modifiers: [])
                    .help("Add the voice note to the message (Return)")
                    .accessibilityLabel("Add voice note to message")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .frame(minHeight: 52)
            if let trimmed = note.trimmedLead, trimmed > 0 {
                Divider()
                HStack(spacing: 8) {
                    Text(VoiceNoteText.trimmedNotice(trimmed))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button("Keep original") { perform(flow.keepOriginal()) }
                        .buttonStyle(.macPanel(.link))
                        .accessibilityHint("Restores the full recording for this voice note")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
            }
        }
        .onAppear { player.prepareLevels(key: reviewKey) { note.data } }
        .onChange(of: reviewKey) { _, key in player.prepareLevels(key: key) { note.data } }
        .background(MagHopSurface.field, in: RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous)
                .strokeBorder(ConversationStyle.hairline, lineWidth: 1)
        }
        .overlay(alignment: .bottomLeading) {
            if player.failedKey == reviewKey {
                Text("This voice note can’t be played.")
                    .font(.system(size: 11))
                    .foregroundStyle(MagHopTone.badText)
                    .padding(.leading, 16)
                    .offset(y: 15)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Review voice note")
    }

    /// Plays or pauses the take under review at 1×.
    private func toggleReview(_ note: VoiceNoteDraft) {
        VoiceNotePlayer.shared.toggle(
            key: reviewKey, detail: VoiceNotePlayer.detail(mode: note.mode, size: note.data.count), data: { note.data }
        )
    }

    /// Seeks the take under review, starting it first when another note is current.
    private func seekReview(_ note: VoiceNoteDraft, to time: TimeInterval) {
        if VoiceNotePlayer.shared.currentKey != reviewKey {
            toggleReview(note)
        }
        VoiceNotePlayer.shared.seek(key: reviewKey, to: time)
    }

    /// A failed or too-short take in the recorder row's place: the reason, then Cancel and
    /// Record again as Mac panel buttons.
    private func macFailureRow(_ message: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 15))
                .foregroundStyle(MagHopTone.badText)
                .accessibilityHidden(true)
            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(MagHopTone.badText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Cancel") { perform(flow.cancel()) }
                .buttonStyle(.macPanel(.plain))
                .keyboardShortcut(.cancelAction)
            Button("Record again") {
                take = VoiceTake()
                perform(flow.recordAgain())
            }
            .buttonStyle(.macPanel(.main))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 52)
        .background(MagHopSurface.field, in: RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous)
                .strokeBorder(ConversationStyle.hairline, lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
    }

    /// "Microphone access is off" in the composer's place, with Cancel and Open System
    /// Settings… (Privacy & Security → Microphone); a restricted Mac only explains.
    private func macAccessRow(restricted: Bool) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "mic.slash")
                .font(.system(size: 17))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Microphone access is off")
                    .font(.system(size: 13.5, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(VoiceRecorderText.accessOffMessage(restricted: restricted))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button("Cancel") { perform(flow.cancel()) }
                .buttonStyle(.macPanel(.plain))
                .keyboardShortcut(.cancelAction)
            if !restricted {
                Button(SystemSettingsLink.buttonTitle) { SystemSettingsLink.microphone.open() }
                    .buttonStyle(.macPanel(.main))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(MagHopSurface.field, in: RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous)
                .strokeBorder(ConversationStyle.hairline, lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
    }
    #endif

    /// The touch recorder: the bar for the current phase, and the access sheet.
    private var touchBody: some View {
        content
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 8)
            .background(MagHopSurface.background.opacity(0.94))
            .sheet(isPresented: accessSheetShown) {
                accessSheet
                    .presentationDetents([.height(dynamicTypeSize.isAccessibilitySize ? 420 : 230), .large])
                    .presentationDragIndicator(.visible)
            }
            .onAppear {
                guard flow.phase == .idle else { return }
                perform(flow.start(access: VoiceCapture.access))
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    perform(flow.accessChanged(VoiceCapture.access))
                } else if phase == .background, flow.phase == .recording {
                    perform(flow.stop())
                }
            }
            .onDisappear {
                capture.stop()
                VoiceNotePlayer.shared.stop(key: reviewKey)
            }
    }

    /// The bar for the phase.
    @ViewBuilder
    private var content: some View {
        switch flow.phase {
        case .idle, .askingPermission, .accessOff, .finished:
            recordingBar(waiting: true)
        case .recording:
            recordingBar(waiting: false)
        case .encoding:
            recordingBar(waiting: true)
        case .review(let note):
            review(note)
        case .failed(let message):
            failure(message)
        }
    }

    // MARK: - Recording

    /// Cancel, the elapsed time, the meter and Stop (`maRecord`).
    private func recordingBar(waiting: Bool) -> some View {
        HStack(spacing: 12) {
            Button("Cancel") { perform(flow.cancel()) }
                .font(.body.weight(.semibold))
                .foregroundStyle(MagHopThemedStyle.accent)
                .buttonStyle(.plain)
                .frame(minHeight: MagHopStyle.minimumTarget)
                .accessibilityLabel("Cancel recording")
            Text(VoiceNoteText.clock(take.duration))
                .font(.body.weight(.semibold))
                .monospacedDigit()
                .accessibilityLabel("Recording time")
                .accessibilityValue(VoiceNoteText.spokenDuration(take.duration))
            VoiceLevelMeter(levels: take.levels, count: take.levelCount)
                .frame(height: 36)
            Button {
                perform(flow.stop())
            } label: {
                ZStack {
                    Circle().fill(MagHopTone.badFill)
                    if waiting {
                        ProgressView()
                    } else {
                        Image(systemName: "stop.circle")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(MagHopStyle.error)
                    }
                }
                .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
            }
            .buttonStyle(.plain)
            .disabled(waiting)
            .accessibilityLabel("Stop recording and review")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(MagHopSurface.field, in: RoundedRectangle(cornerRadius: 25, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 25, style: .continuous)
                .strokeBorder(ConversationStyle.hairline, lineWidth: 1)
        }
    }

    // MARK: - Review

    /// The take with play and seek, removal, Record again and Add (`maReview`).
    private func review(_ note: VoiceNoteDraft) -> some View {
        VStack(spacing: 10) {
            VStack(spacing: 0) {
                HStack(alignment: .center, spacing: 4) {
                    VoiceNoteBubbleContent(
                        mode: note.mode, data: note.data, duration: note.duration, isOutgoing: false,
                        key: reviewKey, owner: "Draft"
                    )
                    .id(reviewKey)
                    Button {
                        perform(flow.cancel())
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(MagHopThemedStyle.accent)
                            .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove voice note")
                }
                .padding(.trailing, 4)
                if let trimmed = note.trimmedLead, trimmed > 0 {
                    Divider()
                    trimRow(trimmed)
                }
            }
            .background(MagHopSurface.field, in: RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous)
                    .strokeBorder(ConversationStyle.hairline, lineWidth: 1)
            }
            actionRow(primary: "Add to message", primaryLabel: "Add voice note to message") {
                perform(flow.add())
            }
        }
    }

    /// "1.4 s removed from the start" and Keep original, wrapped at large sizes.
    private func trimRow(_ trimmed: TimeInterval) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            Text(VoiceNoteText.trimmedNotice(trimmed))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !dynamicTypeSize.isAccessibilitySize {
                Spacer(minLength: 0)
            }
            Button("Keep original") { perform(flow.keepOriginal()) }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(MagHopThemedStyle.accent)
                .buttonStyle(.plain)
                .frame(minHeight: MagHopStyle.minimumTarget)
                .accessibilityHint("Restores the full recording for this voice note")
        }
        .padding(.horizontal, 12)
    }

    /// Record again on the left and the primary action on the right, stacked at large sizes.
    private func actionRow(primary: String, primaryLabel: String, action: @escaping () -> Void) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Button {
                reviewKey = UUID().uuidString
                take = VoiceTake()
                perform(flow.recordAgain())
            } label: {
                Label("Record again", systemImage: "mic")
                    .font(.body.weight(.semibold))
                    .frame(minHeight: MagHopStyle.minimumTarget)
            }
            .buttonStyle(.plain)
            .foregroundStyle(MagHopThemedStyle.accent)
            if !dynamicTypeSize.isAccessibilitySize {
                Spacer(minLength: 0)
            }
            Button(action: action) {
                Text(primary)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(MagHopThemedStyle.actionText)
                    .padding(.horizontal, 18)
                    .frame(minHeight: MagHopStyle.minimumTarget)
                    .background(MagHopThemedStyle.action, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(primaryLabel)
        }
        .padding(.horizontal, 4)
    }

    /// A failed or too-short take, with Record again and Cancel.
    private func failure(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(message)
                .font(.subheadline)
                .foregroundStyle(MagHopTone.badText)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Button("Cancel") { perform(flow.cancel()) }
                    .font(.body.weight(.semibold))
                    .foregroundStyle(MagHopThemedStyle.accent)
                    .buttonStyle(.plain)
                    .frame(minHeight: MagHopStyle.minimumTarget)
                Spacer(minLength: 0)
                Button {
                    take = VoiceTake()
                    perform(flow.recordAgain())
                } label: {
                    Label("Record again", systemImage: "mic")
                        .font(.body.weight(.semibold))
                        .frame(minHeight: MagHopStyle.minimumTarget)
                }
                .buttonStyle(.plain)
                .foregroundStyle(MagHopThemedStyle.accent)
            }
        }
        .padding(14)
        .background(MagHopSurface.field, in: RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous))
    }

    // MARK: - Access

    /// Whether the "access is off" sheet is up.
    private var accessSheetShown: Binding<Bool> {
        Binding(
            get: { if case .accessOff = flow.phase { return true } else { return false } },
            set: { shown in
                if !shown, case .accessOff = flow.phase {
                    perform(flow.cancel())
                }
            }
        )
    }

    /// "Microphone access is off" with Open Settings (`maDenied`); a restricted device has
    /// no Settings switch, so it only explains.
    private var accessSheet: some View {
        let restricted = flow.phase == .accessOff(restricted: true)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Microphone access is off")
                    .font(.title3.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Button {
                    perform(flow.cancel())
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 36, height: 36)
                        .background(MagHopSurface.group, in: Circle())
                        .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }
            Text(VoiceRecorderText.accessOffMessage(restricted: restricted))
                .font(.body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !restricted {
                MagHopPrimaryButton(title: SystemSettingsLink.buttonTitle, action: openSettings)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    /// Opens the app's page in the system settings, where Microphone can be turned on. Access is
    /// rechecked when the app becomes active again.
    private func openSettings() {
        SystemSettingsLink.microphone.open()
    }

    // MARK: - Effects

    /// Performs the effects of a transition.
    private func perform(_ effects: [VoiceRecorderFlow.Effect]) {
        for effect in effects {
            switch effect {
            case .requestPermission:
                Task {
                    let access = await VoiceCapture.requestAccess()
                    perform(flow.accessChanged(access))
                }
            case .startCapture:
                startCapture()
            case .stopCapture:
                capture.stop()
                encodeTake()
            case .discardCapture:
                capture.stop()
                take = VoiceTake()
            case .stopPlayback:
                VoiceNotePlayer.shared.stop(key: reviewKey)
            case .announce(let text):
                AccessibilityNotification.Announcement(text).post()
            case .finish(let note):
                finish(note)
            case .encodeOriginal:
                encodeOriginal()
            }
        }
    }

    /// Starts a fresh take.
    private func startCapture() {
        take = VoiceTake()
        capture.onSamples = { samples in
            guard flow.phase == .recording else { return }
            take.append(samples)
            if take.isFull {
                perform(flow.stop())
            }
        }
        capture.onInterruption = {
            if flow.phase == .recording {
                perform(flow.stop())
            }
        }
        do {
            try capture.start()
        } catch {
            perform(flow.failed("The microphone couldn’t start. Try again."))
        }
    }

    /// Encodes the whole take again for Keep original; the review player starts over.
    private func encodeOriginal() {
        let take = take
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> VoiceNoteDraft? in
                try? take.encode(skippingOpeningPause: false)
            }.value
            guard let result else { return }
            reviewKey = UUID().uuidString
            perform(flow.restoredOriginal(result))
        }
    }

    /// Encodes the stopped take off the main actor, cutting its opening pause when Skip pause
    /// at the start is on.
    private func encodeTake() {
        let take = take
        let skipping = VoiceNotePreferences.shared.skipsOpeningPause
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> VoiceNoteDraft? in
                try? take.encode(skippingOpeningPause: skipping)
            }.value
            if let result {
                perform(flow.encoded(result))
            } else {
                perform(flow.failed("The voice note couldn’t be saved. Try again."))
            }
        }
    }
}

/// The recorder's words that differ by device.
enum VoiceRecorderText {
    /// The explanation under "Microphone access is off": where to turn it on, or, when a
    /// device policy blocks it, that it can't be turned on here.
    static func accessOffMessage(restricted: Bool) -> String {
        #if os(macOS)
        restricted
            ? "Microphone access is restricted on this Mac, for example by Screen Time or your organization, so a voice note can’t be recorded."
            : "Allow access in System Settings to record a voice note."
        #else
        restricted
            ? "Microphone access is restricted on this iPhone, for example by Screen Time, so a voice note can’t be recorded."
            : "Allow access in Settings to record a voice note."
        #endif
    }
}
