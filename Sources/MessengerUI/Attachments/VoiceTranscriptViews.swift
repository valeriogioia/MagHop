// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// On-device voice note transcription in a bubble (RM-088, `mvp-voice-transcript-*` boards):
// the Transcribe link, the explanation, preparation and progress, inline errors, and the
// quoted transcript clamped to eight lines with its chevron.

/// The message a voice note bubble belongs to, with the identity's transcription, so the
/// player can show its transcript. Set by the attachments bubble; nil in the recorder's
/// review.
struct VoiceTranscriptContext {
    /// The identity's transcription.
    let controller: VoiceTranscriptionController
    /// The message that carries the note.
    let message: StoredMessage
}

/// The environment key of `VoiceTranscriptContext`.
private struct VoiceTranscriptContextKey: EnvironmentKey {
    static let defaultValue: VoiceTranscriptContext? = nil
}

extension EnvironmentValues {
    /// The transcription context of voice notes here; nil outside conversations.
    var voiceTranscriptContext: VoiceTranscriptContext? {
        get { self[VoiceTranscriptContextKey.self] }
        set { self[VoiceTranscriptContextKey.self] = newValue }
    }
}

/// What a chat bubble lends its playable voice note (`mvp-maVCompact`): the typed caption,
/// drawn between the player and the transcript controls, and the timing button, drawn at
/// the trailing edge of the 44 pt footer opposite Transcribe. Set by the message row only
/// when the bubble moves its time inside; nil elsewhere (review, menu preview, mixed content).
struct VoiceBubbleAccessories {
    /// The visible caption, or nil when the message has none (`PhotoCaption`).
    let caption: AnyView?
    /// The timing on one line ("Sent 12:53 · Arrived 12:55").
    let timing: AnyView
    /// The same timing with its phrases stacked at the trailing edge, for narrow widths and
    /// accessibility text; it wraps when even that does not fit.
    let stackedTiming: AnyView
}

/// The measures of the last line of a voice note: Transcribe and the timing.
enum VoiceNoteFooter {
    #if os(macOS)
    /// The least height of the line, its action and its timing (Mac voice notes,
    /// design/Implementation-review-2026-12-22.md).
    static let minimumHeight: CGFloat = 22
    /// The space on each side of the spacer between the action and the timing.
    static let spacing: CGFloat = 4
    /// The space above the line when no transcript precedes it (desktop.css .voice-foot).
    static let topInset: CGFloat = 5
    #else
    /// The least height of the line, its action and its timing.
    static let minimumHeight = MagHopStyle.minimumTarget
    /// The space on each side of the spacer between the action and the timing.
    static let spacing: CGFloat = 8
    /// The space above the line when no transcript precedes it.
    static let topInset: CGFloat = 0
    #endif
}

/// The environment key of `VoiceBubbleAccessories`.
private struct VoiceBubbleAccessoriesKey: EnvironmentKey {
    static var defaultValue: VoiceBubbleAccessories? { nil }
}

extension EnvironmentValues {
    /// The caption and timing a message row lends its voice note; nil outside such rows.
    var voiceBubbleAccessories: VoiceBubbleAccessories? {
        get { self[VoiceBubbleAccessoriesKey.self] }
        set { self[VoiceBubbleAccessoriesKey.self] = newValue }
    }
}

/// The secondary text and link colours of a transcript on each bubble fill, at full opacity,
/// as the hand-off measures them.
struct TranscriptPalette {
    /// The transcript and status text.
    let text: Color
    /// Transcribe, Try again and the other actions.
    let link: Color

    /// The colours of `theme` in `scheme` on an outgoing or incoming bubble.
    init(theme: MagHopTheme, scheme: ColorScheme, outgoing: Bool) {
        let dark = scheme == .dark
        switch (theme, dark, outgoing) {
        case (.pop, false, false): (text, link) = (Self.hex(0x525562), Self.hex(0x0A32E5))
        case (.pop, false, true): (text, link) = (Self.hex(0x333812), Self.hex(0x14237A))
        case (.pop, true, false): (text, link) = (Self.hex(0xBEC1CE), Self.hex(0xA8BAFF))
        case (.glass, false, false): (text, link) = (Self.hex(0x475970), Self.hex(0x1255AE))
        case (.glass, true, false): (text, link) = (Self.hex(0xADBED2), Self.hex(0xA7CAFF))
        case (_, _, true): (text, link) = (Self.hex(0xE1EEFF), .white)
        }
    }

    /// A colour from a 24-bit RGB value.
    private static func hex(_ value: UInt32) -> Color {
        Color(
            red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255
        )
    }
}

/// Everything below the player of a playable chat voice note: Transcribe, the explanation,
/// Preparing transcription… and Transcribing…, the inline errors, and the transcript.
struct VoiceTranscriptSection: View {
    let context: VoiceTranscriptContext
    let attachment: StoredAttachment
    let isOutgoing: Bool
    /// Whether this is the lifted, static menu preview: the transcript only, two lines.
    let staticPreview: Bool

    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    /// The timing the message row lends the footer; nil keeps the time outside the bubble.
    @Environment(\.voiceBubbleAccessories) private var accessories
    /// The Mac bubble around the note, whose insets already hold the text; nil elsewhere.
    @Environment(\.attachmentBubbleKind) private var kind
    /// Whether the language picker is open after Language unavailable.
    @State private var choosingLanguage = false

    /// The colours on this bubble.
    private var palette: TranscriptPalette {
        TranscriptPalette(theme: theme, scheme: colorScheme, outgoing: isOutgoing)
    }

    private var controller: VoiceTranscriptionController { context.controller }
    private var message: StoredMessage { context.message }

    /// The transcript or the longer states, then the footer: Transcribe or its progress at
    /// the leading edge and, when the bubble lends it, the timing at the trailing edge.
    var body: some View {
        let transcript = controller.visibleTranscript(messageID: message.id, attachmentID: attachment.id)
        VStack(alignment: .leading, spacing: 0) {
            if let transcript {
                ClampedTranscript(
                    text: quotedText(transcript.text),
                    lineLimit: staticPreview ? 2 : 8,
                    isExpanded: !staticPreview && controller.expanded.contains(attachment.id),
                    isUnclamped: !staticPreview && dynamicTypeSize.isAccessibilitySize,
                    color: palette.text,
                    chevronColor: palette.link,
                    showsChevron: !staticPreview
                ) { expand in
                    controller.setExpanded(expand, attachmentID: attachment.id)
                }
                .padding(.top, 8)
                .padding(.bottom, staticPreview ? 0 : 6)
            } else if !staticPreview {
                statusBody
            }
            if !staticPreview {
                footer(showsLeading: transcript == nil)
                    .padding(.top, transcript == nil ? VoiceNoteFooter.topInset : 0)
            }
        }
        .padding(.horizontal, kind == nil ? 6 : 0)
        .onChange(of: scenePhase) { _, phase in
            // Recheck access on return from Settings; resumes only the pending request.
            if phase == .active, case .failed(.accessDenied)? = controller.activities[attachment.id] {
                Task { await controller.recheckAccess() }
            }
        }
        .sheet(isPresented: $choosingLanguage) {
            TranscriptionLanguagePicker(
                selected: controller.preferences.language, explanation: VoiceTranscriptText.chooseLanguage, title: "Transcription language"
            ) { language in
                choosingLanguage = false
                controller.retry(attachment, of: message, in: language)
            }
            .presentationDetents([.medium, .large])
        }
    }

    /// The transcript between typographic quotation marks, with the words Search in chat
    /// found highlighted.
    private func quotedText(_ text: String) -> AttributedString {
        var quoted = AttributedString(VoiceTranscriptText.quoted(text))
        guard let query = controller.highlightedQuery(attachmentID: attachment.id) else { return quoted }
        let plain = String(quoted.characters)
        for range in ChatSearch.ranges(of: query, in: plain) {
            let lower = plain.distance(from: plain.startIndex, to: range.lowerBound)
            let length = plain.distance(from: range.lowerBound, to: range.upperBound)
            let start = quoted.index(quoted.startIndex, offsetByCharacters: lower)
            let end = quoted.index(start, offsetByCharacters: length)
            quoted[start ..< end].backgroundColor = Color(red: 1, green: 0.87, blue: 0.4)
            quoted[start ..< end].foregroundColor = Color.black
        }
        return quoted
    }

    /// The longer states above the footer when no transcript shows: the explanation, the
    /// measured preparation and an error.
    @ViewBuilder
    private var statusBody: some View {
        switch controller.activities[attachment.id] {
        case .explaining?:
            explanation
        case .preparing(let fraction?)?:
            preparing(fraction)
        case .failed(let error)?:
            failure(error)
        default:
            EmptyView()
        }
    }

    /// Whether the footer has a leading control: Transcribe, Preparing transcription… or
    /// Transcribing….
    private var hasLeading: Bool {
        switch controller.activities[attachment.id] {
        case .preparing(nil)?, .transcribing?: return true
        case nil: return controller.canTranscribe(attachment, in: message)
        default: return false
        }
    }

    /// The leading control of the footer, when `hasLeading`.
    @ViewBuilder
    private var leadingControl: some View {
        switch controller.activities[attachment.id] {
        case .preparing(nil)?:
            busy(VoiceTranscriptText.preparing)
        case .transcribing?:
            busy(VoiceTranscriptText.transcribing)
        case nil:
            if controller.canTranscribe(attachment, in: message) {
                transcribeButton
                    .accessibilityHint("Turns this voice note into text on this device")
            }
        default:
            EmptyView()
        }
    }

    /// Transcribe, as tall as the footer; the Mac boards put a waveform before it.
    private var transcribeButton: some View {
        #if os(macOS)
        link(VoiceTranscriptText.transcribe, systemImage: "waveform", minimumHeight: VoiceNoteFooter.minimumHeight) {
            controller.transcribe(attachment, of: message)
        }
        #else
        link(VoiceTranscriptText.transcribe) {
            controller.transcribe(attachment, of: message)
        }
        #endif
    }

    /// The footer (44 pt, 22 pt on the Mac): the leading control and, when the bubble lends one,
    /// the timing button at the trailing edge, at least 8 pt apart. When the two do not fit on one line the
    /// timing phrases stack at the trailing edge first; only then does the timing move below
    /// the action and wrap. Accessibility text starts from the stacked phrases.
    @ViewBuilder
    private func footer(showsLeading: Bool) -> some View {
        let leading = showsLeading && hasLeading
        if let accessories {
            let stackedRow = HStack(alignment: .center, spacing: VoiceNoteFooter.spacing) {
                if leading { leadingControl.fixedSize() }
                Spacer(minLength: 0)
                accessories.stackedTiming.fixedSize()
            }
            let column = VStack(alignment: .leading, spacing: 0) {
                if leading { leadingControl.fixedSize(horizontal: false, vertical: true) }
                accessories.stackedTiming
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    ViewThatFits(in: .horizontal) {
                        stackedRow
                        column
                    }
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .center, spacing: VoiceNoteFooter.spacing) {
                            if leading { leadingControl.fixedSize() }
                            Spacer(minLength: 0)
                            accessories.timing.fixedSize()
                        }
                        stackedRow
                        column
                    }
                }
            }
            .frame(minHeight: VoiceNoteFooter.minimumHeight)
        } else if leading {
            leadingControl
        }
    }

    /// A plain text action in the link colour, 15 pt semibold, on a 44 pt target unless the
    /// footer sets another height, with a symbol before it when given.
    private func link(
        _ title: String, systemImage: String? = nil, minimumHeight: CGFloat = MagHopStyle.minimumTarget, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .accessibilityHidden(true)
                }
                Text(title)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(palette.link)
            .frame(minHeight: minimumHeight, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// The in-place explanation of the first request, with Continue and Not Now.
    private var explanation: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(VoiceTranscriptText.consent)
                .font(.subheadline)
                .foregroundStyle(isOutgoing ? palette.text : Color.primary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            HStack(spacing: 20) {
                link("Continue") { controller.continueAfterExplanation(attachment, of: message) }
                link("Not Now") { controller.dismissExplanation(attachment) }
            }
        }
    }

    /// Preparing transcription… with the measured percentage and bar, or a quiet indicator.
    @ViewBuilder
    private func preparing(_ fraction: Double?) -> some View {
        if let fraction {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(VoiceTranscriptText.preparing)
                    Spacer(minLength: 8)
                    Text("\(Int((fraction * 100).rounded()))%")
                        .monospacedDigit()
                }
                .font(.subheadline)
                .foregroundStyle(palette.text)
                ProgressView(value: fraction)
                    .tint(palette.link)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 10)
            .accessibilityElement(children: .combine)
        } else {
            busy(VoiceTranscriptText.preparing)
        }
    }

    /// A 13 pt indicator, a 6 pt gap and the status; a stationary symbol with Reduce Motion.
    private func busy(_ title: String) -> some View {
        HStack(spacing: 6) {
            if reduceMotion {
                Image(systemName: "waveform")
                    .font(.system(size: 13))
                    .accessibilityHidden(true)
            } else {
                ProgressView()
                    .controlSize(.mini)
                    .tint(palette.text)
                    .frame(width: 13, height: 13)
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(.subheadline)
        }
        .foregroundStyle(palette.text)
        .frame(minHeight: VoiceNoteFooter.minimumHeight, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// The status and its action on one line, wrapping when it does not fit.
    private func failure(_ error: VoiceTranscriptionError) -> some View {
        let status = Text(error.status)
            .font(.subheadline)
            .foregroundStyle(palette.text)
            .accessibilityLabel(error.spokenStatus)
        let action = link(error.action) { perform(error) }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                status.lineLimit(1)
                Spacer(minLength: 8)
                action
            }
            VStack(alignment: .leading, spacing: 0) {
                status.fixedSize(horizontal: false, vertical: true).padding(.top, 8)
                action
            }
        }
    }

    /// Runs the action of an error.
    private func perform(_ error: VoiceTranscriptionError) {
        switch error {
        case .noSpeech, .failed:
            controller.retry(attachment, of: message)
        case .languageUnavailable:
            choosingLanguage = true
        case .accessDenied:
            controller.awaitSettings(attachment, of: message)
            #if canImport(UIKit)
            if let url = URL(string: UIApplication.openSettingsURLString) {
                openURL(url)
            }
            #endif
        }
    }
}

/// The quoted transcript, clamped to `lineLimit` lines with an ellipsis; when it overflows, a
/// trailing 44 pt chevron expands it in place and collapses it again. The overflow is
/// measured from the actual layout, so it follows width and type size changes.
struct ClampedTranscript: View {
    let text: AttributedString
    let lineLimit: Int
    let isExpanded: Bool
    /// At accessibility sizes the text wraps in full, with no clamp.
    let isUnclamped: Bool
    let color: Color
    let chevronColor: Color
    let showsChevron: Bool
    let setExpanded: (Bool) -> Void

    /// The height of the whole text at the current width.
    @State private var fullHeight: CGFloat = 0
    /// The height of the clamped text at the current width.
    @State private var clampedHeight: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Whether the clamp hides lines.
    private var overflows: Bool {
        !isUnclamped && fullHeight > clampedHeight + 1
    }

    /// The text and the chevron.
    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            Text(text)
                .font(.callout)
                .foregroundStyle(color)
                .lineLimit(isExpanded || isUnclamped ? nil : lineLimit)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(alignment: .topLeading) { measurements }
            if showsChevron, overflows {
                Button {
                    if reduceMotion {
                        setExpanded(!isExpanded)
                    } else {
                        withAnimation(.easeInOut(duration: 0.2)) { setExpanded(!isExpanded) }
                    }
                } label: {
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(chevronColor)
                        .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isExpanded ? "Collapse transcript" : "Expand transcript")
            }
        }
    }

    /// Hidden copies of the text, whole and clamped, that measure the overflow.
    private var measurements: some View {
        ZStack(alignment: .topLeading) {
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
                .background(GeometryReader { proxy in
                    Color.clear
                        .onAppear { fullHeight = proxy.size.height }
                        .onChange(of: proxy.size.height) { _, height in fullHeight = height }
                })
            Text(text).font(.callout).lineLimit(lineLimit).fixedSize(horizontal: false, vertical: true)
                .background(GeometryReader { proxy in
                    Color.clear
                        .onAppear { clampedHeight = proxy.size.height }
                        .onChange(of: proxy.size.height) { _, height in clampedHeight = height }
                })
        }
        .hidden()
        .accessibilityHidden(true)
    }
}

/// The list of transcription languages: Settings → Voice notes → Transcription language, and
/// the one-note picker after Language unavailable.
struct TranscriptionLanguagePicker: View {
    /// The language checked.
    let selected: VoiceTranscriptionLanguage
    /// The explanation above the list (the one-note picker) or below it (Settings).
    let explanation: String
    /// The heading of the sheet.
    let title: String
    /// Called with the choice.
    let choose: (VoiceTranscriptionLanguage) -> Void
    @Environment(\.dismiss) private var dismiss

    /// The heading, the explanation and the rows.
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top) {
                    Text(title)
                        .font(.title2.weight(.bold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.body.weight(.semibold))
                            .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close")
                }
                Text(explanation)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                TranscriptionLanguageRows(selected: selected, choose: choose)
            }
            .padding(MagHopStyle.screenInset)
        }
    }
}

/// The language rows: Automatic (the device language) and each offered language, with a
/// checkmark on the selected one.
struct TranscriptionLanguageRows: View {
    let selected: VoiceTranscriptionLanguage
    let choose: (VoiceTranscriptionLanguage) -> Void

    /// The rows.
    var body: some View {
        RowGroup {
            ForEach(Array(VoiceTranscriptionLanguage.suggested.enumerated()), id: \.offset) { index, language in
                if index > 0 { Divider().padding(.leading, 16) }
                Button {
                    choose(language)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(language.title)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(language == selected ? MagHopStyle.accent : Color.primary)
                            if language == .automatic {
                                Text("Use the device language")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if language == selected {
                            Image(systemName: "checkmark")
                                .foregroundStyle(MagHopStyle.accent)
                                .accessibilityHidden(true)
                        }
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 52)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(language == selected ? .isSelected : [])
            }
        }
    }
}
