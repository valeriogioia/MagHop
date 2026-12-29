// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI

/// The voice note inside a bubble or the recorder's review (`mvp-attachment-voice-*`,
/// Review, Playback and Unsupported audio): a round play/pause control, the waveform that
/// doubles as the seek slider, "0:02 / 0:06" and the size. Audio this device cannot decode
/// shows "Voice note", the reason and **Save to Files**, with no Play control.
///
/// In a chat bubble (not in review or a static menu preview) the playback speed sits beside
/// the waveform (RM-087, `mvp-voice-speed-*`), and the timing reads the playable duration at
/// rest and the wall-clock time left at that speed while playing or paused ("0:03 left"). A
/// received note skips its opening pause when the setting is on (RM-086, `mvp-voice-listen-*`).
///
/// It draws no bubble background: the message bubble (or the review card) around it does.
/// Colors follow `isOutgoing` and the theme (`ConversationColors`): the bubble's text color on
/// our bubble, the accent on an incoming one.
struct VoiceNoteBubbleContent: View {
    /// The LXMF audio mode (`LXMFAudioMode`).
    let mode: UInt8
    /// The encoded audio size in bytes.
    let size: Int
    /// The duration from the message or the draft, if known.
    let duration: TimeInterval?
    /// Whether the note sits in our blue bubble.
    let isOutgoing: Bool
    /// Identity of the note in the shared player.
    let key: String
    /// Who recorded it, for VoiceOver ("You", a contact name, "Draft").
    let owner: String
    /// Reads the bytes; nil once the local copy is gone.
    let data: @MainActor () -> Data?
    /// Saves the original bytes to Files; nil hides the action.
    let saveToFiles: (@MainActor () -> Void)?
    /// Whether the mode and bytes can play, decided once.
    private let playability: VoiceNotePlayability
    /// Whether it sits in a chat bubble (speed control, time left, skipped opening) rather
    /// than in the recorder's review.
    private let inChat: Bool
    /// The stored record of a chat note, for its transcript (RM-088); nil in review.
    private let attachment: StoredAttachment?
    /// Whether it is the lifted, static preview of the message menu.
    @Environment(\.voiceNoteStaticPreview) private var staticPreview
    /// The message and transcription of a chat note; nil in review.
    @Environment(\.voiceTranscriptContext) private var transcriptContext
    /// The caption and timing the message row lends a chat note; nil elsewhere.
    @Environment(\.voiceBubbleAccessories) private var bubbleAccessories
    /// The Mac bubble around a chat note, for its insets; nil elsewhere.
    @Environment(\.attachmentBubbleKind) private var kind
    @Environment(\.conversationColors) private var colors

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The shared player.
    private var player: VoiceNotePlayer { .shared }

    /// Creates the content from the note's mode, bytes and duration, as the attachments
    /// bubble embeds it.
    ///
    /// - Parameters:
    ///   - mode: The LXMF audio mode.
    ///   - data: The encoded audio.
    ///   - duration: The duration in seconds, if known.
    ///   - isOutgoing: Whether it is in our blue bubble.
    ///   - key: A stable identity for the shared player; derived from the bytes when nil.
    ///   - owner: Who recorded it, for VoiceOver.
    ///   - saveToFiles: Saves the original to Files, offered for audio that cannot play.
    init(
        mode: UInt8, data: Data, duration: TimeInterval?, isOutgoing: Bool, key: String? = nil,
        owner: String? = nil, saveToFiles: (@MainActor () -> Void)? = nil
    ) {
        self.init(
            mode: mode, size: data.count, duration: duration, isOutgoing: isOutgoing,
            key: key ?? "bytes-\(data.count)-\(data.hashValue)", owner: owner ?? (isOutgoing ? "You" : "Voice note"),
            playability: VoiceNotePlayability.decide(mode: mode, data: data), data: { data }, saveToFiles: saveToFiles,
            inChat: false, attachment: nil
        )
    }

    /// Creates the content for a stored attachment (the bubble player slot).
    ///
    /// - Parameters:
    ///   - attachment: The stored voice note record.
    ///   - isOutgoing: Whether it is in our blue bubble.
    ///   - data: Reads the private copy.
    ///   - saveToFiles: Saves the original to Files.
    init(
        attachment: StoredAttachment, isOutgoing: Bool, data: @escaping @MainActor () -> Data?,
        saveToFiles: @escaping @MainActor () -> Void
    ) {
        let mode = attachment.audioMode ?? LXMFAudioMode.custom
        let playable = attachment.usability == .ready && mode == LXMFAudioMode.opusOgg && !attachment.isRemoved
        self.init(
            mode: mode, size: attachment.size, duration: attachment.duration, isOutgoing: isOutgoing,
            key: attachment.id.uuidString, owner: isOutgoing ? "You" : "Voice note",
            playability: playable ? .playable(duration: attachment.duration) : .saveOnly, data: data,
            saveToFiles: attachment.isRemoved ? nil : saveToFiles, inChat: true, attachment: attachment
        )
    }

    /// Stores every value.
    private init(
        mode: UInt8, size: Int, duration: TimeInterval?, isOutgoing: Bool, key: String, owner: String,
        playability: VoiceNotePlayability, data: @escaping @MainActor () -> Data?,
        saveToFiles: (@MainActor () -> Void)?, inChat: Bool, attachment: StoredAttachment?
    ) {
        self.inChat = inChat
        self.attachment = attachment
        self.mode = mode
        self.size = size
        self.duration = duration
        self.isOutgoing = isOutgoing
        self.key = key
        self.owner = owner
        self.data = data
        self.saveToFiles = saveToFiles
        self.playability = playability
    }

    /// The player, or the unsupported-audio fallback.
    var body: some View {
        switch playability {
        case .playable(let parsed):
            playerView(duration: player.range(of: key, received: received)?.playableDuration ?? duration ?? parsed)
        case .saveOnly:
            unsupportedView
        }
    }

    // MARK: - Player

    /// Whether this is a received chat note, whose opening pause may be skipped.
    private var received: Bool {
        inChat && !isOutgoing
    }

    /// Whether the speed control shows: chat bubbles only, never review or a static preview.
    private var showsSpeed: Bool {
        inChat && !staticPreview
    }

    /// Plays or pauses this note.
    private func toggle() {
        player.toggle(
            key: key, detail: VoiceNotePlayer.detail(mode: mode, size: size), received: received, followsSpeed: inChat, data: data
        )
    }

    /// Play control, waveform, times, size and speed.
    private func playerView(duration: TimeInterval?) -> some View {
        let playing = player.isPlaying(key)
        let position = player.position(of: key)
        let large = dynamicTypeSize.isAccessibilitySize
        return VStack(alignment: .leading, spacing: 0) {
            playerRow(duration: duration, playing: playing, position: position, large: large)
            // A typed caption sits between the player and the transcript controls
            // (`mvp-maVCompact`); with none, no row, padding or spacer.
            if inChat, !staticPreview, let caption = bubbleAccessories?.caption {
                caption
                    .padding(.horizontal, kind == nil ? 6 : 0)
                    .padding(.top, 6)
            }
            // Transcribe, the transcript and the footer (RM-088), in chat bubbles only.
            if inChat, let transcriptContext, let attachment {
                VoiceTranscriptSection(context: transcriptContext, attachment: attachment, isOutgoing: isOutgoing, staticPreview: staticPreview)
            }
        }
        .padding(kind?.playerInsets ?? EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
        .animation(reduceMotion ? nil : .default, value: playing)
        .onAppear { player.prepareLevels(key: key, data: data) }
        .overlay(alignment: .bottomLeading) {
            if player.failedKey == key {
                Text("This voice note can’t be played.")
                    .font(.caption2)
                    .foregroundStyle(isOutgoing ? colors.outgoingText : MagHopTone.badText)
                    .offset(y: 14)
            }
        }
    }

    /// Play control, waveform, times, size and speed on one row.
    private func playerRow(duration: TimeInterval?, playing: Bool, position: TimeInterval, large: Bool) -> some View {
        HStack(alignment: .center, spacing: 11) {
            Button {
                toggle()
            } label: {
                ZStack {
                    Circle().fill(controlFill)
                    if player.loadingKey == key {
                        ProgressView().tint(foreground)
                    } else {
                        Image(systemName: playing ? "pause.fill" : "play.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(foreground)
                    }
                }
                .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(VoiceNoteText.controlLabel(owner: owner, duration: duration, isPlaying: playing))
            VStack(alignment: .leading, spacing: 4) {
                VoiceWaveformSlider(
                    bars: player.bars(of: key, received: received) ?? VoiceWaveform.placeholder,
                    position: position,
                    duration: duration ?? 0,
                    played: foreground,
                    unplayed: foreground.opacity(0.35),
                    seek: { time in seek(to: time) }
                )
                .frame(height: 30)
                timesRow(position: position, duration: duration, playing: playing)
            }
            if showsSpeed, !large {
                speedButton
            }
        }
    }

    /// The timing and the size. Review shows "0:02 / 0:06", wrapped at accessibility sizes.
    /// A chat bubble shows the playable duration at rest and "0:03 left" while playing or
    /// paused; at accessibility sizes the speed joins this row.
    @ViewBuilder
    private func timesRow(position: TimeInterval, duration: TimeInterval?, playing: Bool) -> some View {
        if inChat {
            let large = dynamicTypeSize.isAccessibilitySize
            HStack(alignment: .center, spacing: large ? 12 : 8) {
                Group {
                    Text(chatTiming(position: position, duration: duration, playing: playing))
                        .monospacedDigit()
                    if !large {
                        Spacer(minLength: 0)
                    }
                    Text(AttachmentSizeText.item(size))
                }
                .font(large ? .body : .caption)
                .magHopSupportingText(otherwise: isOutgoing ? colors.outgoingSecondary : Color.secondary, isTinted: isOutgoing)
                .accessibilityElement(children: .combine)
                if large, showsSpeed {
                    Spacer(minLength: 0)
                    speedButton
                }
            }
        } else {
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                : AnyLayout(HStackLayout(spacing: 8))
            layout {
                Text(VoiceNoteText.position(position, of: duration))
                    .monospacedDigit()
                if !dynamicTypeSize.isAccessibilitySize {
                    Spacer(minLength: 0)
                }
                Text(AttachmentSizeText.item(size))
            }
            .font(.caption)
            .magHopSupportingText(otherwise: isOutgoing ? colors.outgoingSecondary : Color.secondary, isTinted: isOutgoing)
            .accessibilityElement(children: .combine)
        }
    }

    /// "0:06" at rest or finished; "0:03 left" at the saved speed while playing or paused.
    private func chatTiming(position: TimeInterval, duration: TimeInterval?, playing: Bool) -> String {
        guard let duration else { return VoiceNoteText.clock(position) }
        let active = player.currentKey == key && (playing || position > 0)
        guard active else { return VoiceNoteText.clock(duration) }
        let range = player.range(of: key, received: received) ?? VoicePlaybackRange(fullDuration: duration)
        return VoiceNoteText.timeLeft(range.secondsLeft(at: position, rate: speed.rawValue))
    }

    /// The saved playback speed.
    private var speed: VoicePlaybackSpeed {
        player.preferences.speed
    }

    /// The speed pill shared with the other audio bubbles.
    private var speedButton: some View {
        PlaybackSpeedPill(isOutgoing: isOutgoing)
    }

    /// Seeks, starting the note first when another one is current.
    private func seek(to time: TimeInterval) {
        if player.currentKey != key {
            toggle()
        }
        player.seek(key: key, to: time)
    }

    /// Glyph and played-bar color.
    private var foreground: Color {
        isOutgoing ? colors.outgoingText : colors.accent
    }

    /// Fill of the round control.
    private var controlFill: Color {
        isOutgoing ? colors.outgoingTile(glassOpacity: 0.2) : colors.accentTile
    }

    // MARK: - Unsupported

    /// "Voice note", the reason and Save to Files, with no Play control.
    private var unsupportedView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 11) {
                Image(systemName: "mic")
                    .font(.system(size: 19, weight: .regular))
                    .foregroundStyle(foreground)
                    .frame(width: 40, height: 40)
                    .background(controlFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Voice note")
                        .font(.subheadline.weight(.semibold))
                    Text(VoiceNotePlayability.unsupportedReason(mode: mode))
                        .font(.caption)
                        .magHopSupportingText(otherwise: isOutgoing ? colors.outgoingSecondary : Color.secondary, isTinted: isOutgoing)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            if let saveToFiles {
                Button(AttachmentSaveText.save, action: saveToFiles)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isOutgoing ? colors.outgoingText : colors.accent)
                    .buttonStyle(.plain)
                    .frame(minHeight: MagHopStyle.minimumTarget)
                    .accessibilityLabel(AttachmentSaveText.spokenVoiceNote)
            }
        }
        .padding(kind?.playerInsets ?? EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
    }
}

/// Whether a voice note is the lifted, static preview of the message menu, which omits the
/// speed control.
private struct VoiceNoteStaticPreviewKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Whether voice notes here are static menu previews (no speed control).
    var voiceNoteStaticPreview: Bool {
        get { self[VoiceNoteStaticPreviewKey.self] }
        set { self[VoiceNoteStaticPreviewKey.self] = newValue }
    }
}

/// The waveform bars of a voice note, which also seek: drag or tap to move, and VoiceOver
/// adjusts it like a slider ("Playback position", "0:02 of 0:06").
struct VoiceWaveformSlider: View {
    /// Bar heights from 0 to 1.
    let bars: [Float]
    /// The position in seconds.
    let position: TimeInterval
    /// The duration in seconds; 0 disables seeking.
    let duration: TimeInterval
    /// Color of bars already played.
    let played: Color
    /// Color of bars still to play.
    let unplayed: Color
    /// Called with the new position.
    let seek: (TimeInterval) -> Void
    /// The pixels in a point, to which the bars are aligned.
    @Environment(\.displayScale) private var displayScale
    /// When the current touch began, to tell a hold from a tap or a drag.
    @State private var touchStart: Date?

    /// A touch held this long within `holdTolerance` opens the message menu instead of
    /// seeking (RM-085, `mvp-voice-arrival-*`).
    static let holdDuration: TimeInterval = 0.4
    /// How far a held touch may move, in points, and still count as a hold.
    static let holdTolerance: CGFloat = 9

    /// The bars, with the drag gesture and the adjustable accessibility element.
    var body: some View {
        let heard = VoiceWaveform.playedBars(count: bars.count, position: position, duration: duration)
        GeometryReader { geometry in
            ZStack {
                VoiceWaveformBars(bars: bars, shown: heard ..< bars.count, scale: displayScale).fill(unplayed)
                VoiceWaveformBars(bars: bars, shown: 0 ..< heard, scale: displayScale).fill(played)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if touchStart == nil { touchStart = value.time }
                    }
                    .onEnded { value in
                        let start = touchStart ?? value.time
                        touchStart = nil
                        let moved = hypot(value.translation.width, value.translation.height)
                        // A stationary hold opened the message menu: leave the position alone.
                        if value.time.timeIntervalSince(start) >= Self.holdDuration, moved <= Self.holdTolerance { return }
                        guard duration > 0, geometry.size.width > 0 else { return }
                        let fraction = min(1, max(0, value.location.x / geometry.size.width))
                        seek(duration * fraction)
                    }
            )
        }
        .accessibilityElement()
        .accessibilityLabel("Playback position")
        .accessibilityValue(VoiceNoteText.seekValue(position, of: duration))
        .accessibilityAdjustableAction { direction in
            guard duration > 0 else { return }
            let step = max(1, duration / 10)
            switch direction {
            case .increment: seek(min(duration, position + step))
            case .decrement: seek(max(0, position - step))
            @unknown default: break
            }
        }
    }
}

/// The bars of a waveform as one shape: a view for each bar made a voice note the slowest row of
/// a scrolling conversation.
struct VoiceWaveformBars: Shape {
    /// Bar heights from 0 to 1.
    let bars: [Float]
    /// The bars to draw; the others keep their place.
    let shown: Range<Int>
    /// The pixels in a point.
    let scale: CGFloat

    /// The space between two bars.
    static let spacing: CGFloat = 2
    /// The height of the lowest bar.
    static let minimumHeight: CGFloat = 3

    /// The bars, equally wide, centered on the height of `rect`.
    nonisolated func path(in rect: CGRect) -> Path {
        var path = Path()
        for index in shown.clamped(to: 0 ..< bars.count) {
            path.addPath(Capsule().path(in: Self.frame(of: index, in: bars, rect: rect, scale: scale)))
        }
        return path
    }

    /// The frame of a bar, with its edges on whole pixels, so that they stay sharp.
    nonisolated static func frame(of index: Int, in bars: [Float], rect: CGRect, scale: CGFloat) -> CGRect {
        let width = max(0, (rect.width - spacing * CGFloat(bars.count - 1)) / CGFloat(bars.count))
        let height = max(minimumHeight, rect.height * CGFloat(bars[index]))
        let left = rect.minX + CGFloat(index) * (width + spacing), top = rect.midY - height / 2
        /// The nearest whole pixel.
        func aligned(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale }
        let x = aligned(left), y = aligned(top)
        return CGRect(x: x, y: y, width: aligned(left + width) - x, height: aligned(top + height) - y)
    }
}

/// The live input meter of the recorder: the latest levels in red, scrolling in from the
/// right. Under Reduce Motion it is a stationary waveform.
struct VoiceLevelMeter: View {
    /// The recent levels, oldest first.
    let levels: [Float]
    /// How many bars to draw.
    let count: Int
    /// The bars' color: the recording red on iOS, the accent in the Mac recorder row.
    var tint = AnyShapeStyle(MagHopStyle.error)
    /// A fixed bar width with the bars spread over the row (the Mac recorder row); nil lets
    /// the bars share the width.
    var barWidth: CGFloat?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The bars.
    var body: some View {
        let shown: [Float] = reduceMotion
            ? Array(VoiceWaveform.placeholder.prefix(count))
            : Array(repeating: 0, count: max(0, count - levels.count)) + levels.suffix(count)
        GeometryReader { geometry in
            HStack(alignment: .center, spacing: 2) {
                ForEach(Array(shown.enumerated()), id: \.offset) { _, level in
                    Capsule()
                        .fill(tint)
                        .frame(width: barWidth, height: max(3, geometry.size.height * CGFloat(max(0.08, level))))
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(maxHeight: .infinity)
        }
        .accessibilityHidden(true)
    }
}
