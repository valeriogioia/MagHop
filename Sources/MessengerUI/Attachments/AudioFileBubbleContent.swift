// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import Observation
import RNSKit
import SwiftUI

/// The verdicts of the audio file check, per attachment, for this launch. A check runs once,
/// off the main actor, the first time a bubble with a candidate file appears.
@MainActor
@Observable
final class AudioFileVerdicts {
    /// The shared cache.
    static let shared = AudioFileVerdicts()

    /// Verdicts by attachment id.
    private(set) var verdicts: [UUID: AudioFileVerdict] = [:]
    /// Verified files whose decoding failed at play time.
    private(set) var playbackFailures: Set<UUID> = []
    /// Attachments being checked.
    @ObservationIgnored private var running: Set<UUID> = []

    /// Records that a verified file failed to decode, so that its bubble keeps the fallback.
    func markPlaybackFailed(_ id: UUID) {
        playbackFailures.insert(id)
    }

    /// Starts the check of `attachment` unless it has a verdict or is being checked.
    ///
    /// - Parameters:
    ///   - attachment: The stored file record.
    ///   - url: Its private file, read off the main actor; nil when it is gone.
    func check(_ attachment: StoredAttachment, url: URL?) {
        let id = attachment.id
        guard verdicts[id] == nil, !running.contains(id) else { return }
        guard AudioFileValidator.isCandidate(attachment) else {
            verdicts[id] = .rejected(.notAudio)
            return
        }
        running.insert(id)
        let name = attachment.name
        Task {
            let verdict = await Task.detached(priority: .utility) {
                await AudioFileValidator.validate(name: name, data: url.flatMap { try? Data(contentsOf: $0, options: .mappedIfSafe) })
            }.value
            self.running.remove(id)
            self.verdicts[id] = verdict
        }
    }
}

/// An audio file attachment inside a bubble, played like a voice note once it is verified
/// (`AudioFileValidator`; `mvp-audio-files-*` boards): the round 44 pt control, the waveform
/// that seeks and the speed pill of voice notes, the elapsed and total media time beneath the
/// waveform at every speed, and the music symbol, original file name and size on the second
/// line. There is no skipped opening pause and no Transcribe.
///
/// While the check runs the control shows progress and does nothing; a file that fails it
/// shows the plain file row with its existing actions. Nothing plays until the user taps Play,
/// and playback shares the one `VoiceNotePlayer`, so starting it stops any voice note.
struct AudioFileBubbleContent: View {
    /// The stored file record.
    let attachment: StoredAttachment
    /// Whether it sits in our bubble.
    let isOutgoing: Bool
    /// The private file, for the check; nil when it is gone.
    let url: URL?
    /// Reads the bytes for playback.
    let data: @MainActor () -> Data?
    /// Saves the original with the Files exporter.
    let saveToFiles: () -> Void
    /// Whether the name and size line shows under the player; Shared in chat leaves it out
    /// because the file row above already names the file.
    var showsNameLine = true
    /// Opens File details, from the file row or the name line.
    let openFile: () -> Void

    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.voiceNoteStaticPreview) private var staticPreview
    /// The Mac bubble around the player, for its insets; nil elsewhere.
    @Environment(\.attachmentBubbleKind) private var kind

    /// The shared player.
    private var player: VoiceNotePlayer { .shared }
    /// The verdict cache.
    private var verdicts: AudioFileVerdicts { .shared }
    /// Identity in the shared player.
    private var key: String { Self.key(for: attachment) }

    /// The conversation's colors in the active theme and color scheme.
    private var colors: ConversationColors {
        ConversationColors(theme: theme, scheme: colorScheme)
    }

    var body: some View {
        switch AudioFileBubbleState.decide(attachment, verdict: verdicts.verdicts[attachment.id]) {
        case .fileRow:
            FileAttachmentRow(attachment: attachment, outgoing: isOutgoing, open: openFile)
        case .checking:
            playerView(facts: nil)
                .task { verdicts.check(attachment, url: url) }
        case .player(let facts):
            if verdicts.playbackFailures.contains(attachment.id) {
                failedView
            } else {
                playerView(facts: facts)
            }
        }
    }

    /// The player; without facts, the control shows progress while the file is checked.
    private func playerView(facts: AudioFileFacts?) -> some View {
        let playing = player.isPlaying(key)
        let position = player.position(of: key)
        let duration = facts?.duration
        let large = dynamicTypeSize.isAccessibilitySize
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 11) {
                playButton(facts: facts, playing: playing)
                VStack(alignment: .leading, spacing: 4) {
                    VoiceWaveformSlider(
                        bars: facts?.levels ?? VoiceWaveform.placeholder.map { _ in 0.08 },
                        position: position,
                        duration: duration ?? 0,
                        played: foreground,
                        unplayed: foreground.opacity(0.35),
                        seek: { time in if let facts { seek(to: time, facts: facts) } }
                    )
                    .frame(height: 30)
                    HStack(spacing: 8) {
                        Text(duration.map { VoiceNoteText.position(position, of: $0) } ?? "–:–")
                            .monospacedDigit()
                        Spacer(minLength: 0)
                        if large, facts != nil, !staticPreview {
                            speedButton
                        }
                    }
                    .font(large ? .body : .caption)
                    .magHopSupportingText(otherwise: secondary, isTinted: isOutgoing)
                }
                if !large, facts != nil, !staticPreview {
                    speedButton
                }
            }
            if showsNameLine {
                nameButton(large: large)
            }
        }
        .foregroundStyle(isOutgoing ? colors.outgoingText : colors.incomingText)
        .padding(kind?.playerInsets ?? EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
        .animation(reduceMotion ? nil : .default, value: playing)
        .onChange(of: player.failedKey) { _, failed in
            if failed == key { verdicts.markPlaybackFailed(attachment.id) }
        }
    }

    /// The name line, which opens File details without starting or seeking playback
    /// (`.wf-audio-file`); plain text in the lifted preview of the message menu.
    @ViewBuilder
    private func nameButton(large: Bool) -> some View {
        if staticPreview {
            nameLine(large: large)
        } else {
            Button(action: openFile) {
                nameLine(large: large)
                    #if os(iOS)
                    // A 44 pt target that reaches into the bubble's bottom inset.
                    .padding(.top, 6)
                    .padding(.bottom, 12)
                    .frame(minHeight: MagHopStyle.minimumTarget)
                    .contentShape(Rectangle())
                    .padding(.bottom, -10)
                    #else
                    .frame(minHeight: 24)
                    .contentShape(Rectangle())
                    #endif
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the file details")
        }
    }

    /// The music symbol, the original file name and the size (`mvp-audio-files-*`): one line
    /// with the size at the trailing edge, or the name wrapped in full with the size below at
    /// accessibility sizes.
    @ViewBuilder
    private func nameLine(large: Bool) -> some View {
        let name = Text(FileNameText.isolated(attachment.name)).fixedSize(horizontal: false, vertical: true)
        let size = Text(AttachmentSizeText.item(attachment.size)).monospacedDigit()
        Group {
            if large {
                VStack(alignment: .leading, spacing: 2) {
                    Label { name } icon: { Image(systemName: "music.note") }
                    size
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Label { name.lineLimit(2) } icon: { Image(systemName: "music.note").font(.caption) }
                    Spacer(minLength: 4)
                    size
                }
            }
        }
        .font(large ? .body : .subheadline)
        .accessibilityElement(children: .combine)
    }

    /// A verified file whose decoding failed: the reason, the name line and Save to Files in
    /// place of the controls (`mvp-audio-files-*`, File fallback).
    private var failedView: some View {
        let large = dynamicTypeSize.isAccessibilitySize
        return VStack(alignment: .leading, spacing: 6) {
            Text(AudioFileText.playbackFailed)
                .font((large ? Font.body : .subheadline).weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            nameButton(large: large)
            Button(AttachmentSaveText.save, action: saveToFiles)
                .font((large ? Font.body : .subheadline).weight(.semibold))
                .foregroundStyle(isOutgoing ? colors.outgoingText : colors.accent)
                .buttonStyle(.plain)
                .frame(minHeight: MagHopStyle.minimumTarget)
                .accessibilityLabel(AttachmentSaveText.spoken(attachment.name))
        }
        .foregroundStyle(isOutgoing ? colors.outgoingText : colors.incomingText)
        .padding(kind?.playerInsets ?? EdgeInsets(top: 10, leading: 10, bottom: 0, trailing: 10))
    }

    /// The round play/pause control; progress while checking or loading.
    private func playButton(facts: AudioFileFacts?, playing: Bool) -> some View {
        Button {
            if let facts { toggle(facts) }
        } label: {
            ZStack {
                Circle().fill(controlFill)
                if facts == nil || player.loadingKey == key {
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
        .disabled(facts == nil)
        .accessibilityLabel(facts == nil
            ? "Audio file, \(attachment.name), checking"
            : AudioFileText.controlLabel(name: attachment.name, size: attachment.size, duration: facts?.duration, isPlaying: playing))
    }

    /// The speed pill shared with the other audio bubbles.
    private var speedButton: some View {
        PlaybackSpeedPill(isOutgoing: isOutgoing)
    }

    /// The key of a file in the shared player: playback and export are keyed by attachment.
    static func key(for attachment: StoredAttachment) -> String {
        "file-" + attachment.id.uuidString
    }

    /// Pauses a file if it is playing, keeping its position.
    static func pause(_ attachment: StoredAttachment) {
        VoiceNotePlayer.shared.pause(key: key(for: attachment))
    }

    /// Plays or pauses the verified file in the shared player.
    private func toggle(_ facts: AudioFileFacts) {
        player.toggle(
            key: key, detail: AudioFileText.logDetail(container: facts.container, size: facts.size),
            received: false, followsSpeed: true, data: data, decoder: Self.decoder(facts),
            failureAnnouncement: AudioFileText.playbackFailed
        )
    }

    /// Seeks, starting the file first when another one is current.
    private func seek(to time: TimeInterval, facts: AudioFileFacts) {
        if player.currentKey != key {
            toggle(facts)
        }
        player.seek(key: key, to: time)
    }

    /// Hands the verified bytes to the system player as they are. Bytes that no longer match
    /// what was checked (size or sniffed container) are refused.
    static func decoder(_ facts: AudioFileFacts) -> VoiceNotePlayer.Decoder {
        { bytes in
            guard bytes.count == facts.size, AudioFileSniffer.sniff(bytes) == facts.container else {
                return .failure(.decode("changed since checked"))
            }
            return .success(VoiceNotePlayer.Decoded(
                wav: bytes, levels: facts.levels, playableLevels: facts.levels, duration: facts.duration, lead: 0,
                openingLead: nil, fileTypeHint: facts.container.typeIdentifier
            ))
        }
    }

    /// Glyph and played-bar color.
    private var foreground: Color {
        isOutgoing ? colors.outgoingText : colors.accent
    }

    /// Secondary text color.
    private var secondary: Color {
        isOutgoing ? colors.outgoingSecondary : Color.secondary
    }

    /// Fill of the round control.
    private var controlFill: Color {
        isOutgoing ? colors.outgoingTile(glassOpacity: 0.2) : colors.accentTile
    }
}
