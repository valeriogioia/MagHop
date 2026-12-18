// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// What a voice note bubble offers for its audio mode and bytes.
public enum VoiceNotePlayability: Equatable, Sendable {
    /// Ogg Opus that parses: the player, with play, pause and seek.
    case playable(duration: TimeInterval?)
    /// A mode this app cannot decode (Codec2, raw Opus profiles, custom) or bytes that do not
    /// parse: the reason and **Save to Files**, never a working Play control.
    case saveOnly

    /// The reason shown under "Voice note" for audio that cannot play.
    public static let unsupportedReason = "This audio format can’t play here."

    /// The reason for audio of `mode` that cannot play, naming the format: "Voice note in an
    /// unsupported format (Codec2 2400)." Opus in Ogg that does not parse is "damaged" instead.
    ///
    /// - Parameter mode: The LXMF audio mode (`LXMFAudioMode`).
    public static func unsupportedReason(mode: UInt8) -> String {
        if mode == LXMFAudioMode.opusOgg {
            return "This voice note is damaged and can’t play here."
        }
        return "Voice note in an unsupported format (\(LXMFAudioMode.name(mode)))."
    }
    /// The receipt-line note for audio that cannot play.
    public static let unsupportedStatus = "Unsupported audio format"

    /// Decides from the LXMF audio mode (`LXMFAudioMode`) and the bytes.
    ///
    /// Only `AM_OPUS_OGG` is decoded, with packets of any Opus duration: it is what other
    /// LXMF clients send in their default (high quality) voice mode, often with 60 ms packets.
    /// Codec2 modes need a Codec2 decoder this app does not include.
    /// The `AM_OPUS_*` profile modes 0x11–0x19 carry bare Opus frames without the Ogg
    /// framing that gives their packet boundaries, so they are saved rather than guessed.
    public static func decide(mode: UInt8, data: Data) -> VoiceNotePlayability {
        let check = ReceivedAttachments.audioUsability(mode: mode, data: data)
        guard check.usability == .ready else { return .saveOnly }
        return .playable(duration: check.duration)
    }
}

/// Text of the voice note recorder, review and bubble.
public enum VoiceNoteText {
    /// A time as the recorder and the player show it: "0:04", "1:05", "12:00".
    public static func clock(_ seconds: TimeInterval) -> String {
        let total = seconds.isFinite ? max(0, Int(seconds.rounded(.down))) : 0
        return "\(total / 60):" + String(format: "%02d", total % 60)
    }

    /// The bubble's position line: "0:02 / 0:06", or "0:02" when the duration is unknown.
    public static func position(_ position: TimeInterval, of duration: TimeInterval?) -> String {
        guard let duration else { return clock(position) }
        return clock(min(position, duration)) + " / " + clock(duration)
    }

    /// A duration for VoiceOver: "6 seconds", "1 second", "1 minute 5 seconds".
    public static func spokenDuration(_ seconds: TimeInterval) -> String {
        let total = seconds.isFinite ? max(0, Int(seconds.rounded())) : 0
        let minutes = total / 60
        let rest = total % 60
        let secondsText = rest == 1 ? "1 second" : "\(rest) seconds"
        guard minutes > 0 else { return secondsText }
        let minutesText = minutes == 1 ? "1 minute" : "\(minutes) minutes"
        return rest == 0 ? minutesText : minutesText + " " + secondsText
    }

    /// The label of a voice note's play control, as in the prototype:
    /// "Play, Maya Chen, voice note, 6 seconds" or "Pause, You, voice note, 6 seconds".
    public static func controlLabel(owner: String, duration: TimeInterval?, isPlaying: Bool) -> String {
        var label = (isPlaying ? "Pause" : "Play") + ", " + owner + ", voice note"
        if let duration {
            label += ", " + spokenDuration(duration)
        }
        return label
    }

    /// Seconds with one decimal, as the trim notices show them: "1.4".
    public static func tenths(_ seconds: TimeInterval) -> String {
        String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), max(0, seconds))
    }

    /// The review line of a cut take: "1.4 s removed from the start".
    public static func trimmedNotice(_ seconds: TimeInterval) -> String {
        "\(tenths(seconds)) s removed from the start"
    }

    /// Message info of our cut note: "1.4 s removed from the start before sending."
    public static func sentTrimNotice(_ seconds: TimeInterval) -> String {
        "\(tenths(seconds)) s removed from the start before sending."
    }

    /// Message info of a received note whose opening pause playback skips.
    public static func playbackSkipNotice(_ seconds: TimeInterval) -> String {
        "Playback skips the first \(tenths(seconds)) s. Saved and shared copies include the full recording."
    }

    /// The bubble's timing while a note is playing or paused: "0:03 left".
    public static func timeLeft(_ seconds: Int) -> String {
        clock(TimeInterval(seconds)) + " left"
    }

    /// The value of the seek slider: "0:02 of 0:06".
    public static func seekValue(_ position: TimeInterval, of duration: TimeInterval) -> String {
        clock(min(position, duration)) + " of " + clock(duration)
    }
}

/// The bars of a voice note waveform.
public enum VoiceWaveform {
    /// The number of bars in a bubble and in review.
    public static let barCount = 36

    /// Fixed bar heights for audio whose samples are not decoded yet, and for the recording
    /// meter under Reduce Motion (the prototype's sample shape), from 0 to 1.
    public static let placeholder: [Float] = [
        0.12, 0.24, 0.46, 0.29, 0.60, 0.78, 0.50, 0.33, 0.48, 0.72, 0.97, 0.48, 0.26, 0.34, 0.65, 0.41, 0.22, 0.57,
        0.77, 0.91, 0.53, 0.32, 0.14, 0.50, 0.73, 0.55, 0.34, 0.21, 0.48, 0.79, 0.63, 0.38, 0.53, 0.40, 0.22, 0.11,
    ]

    /// Bar heights from peak levels: scaled so the loudest bar is full, with a visible
    /// minimum so silence still draws a short bar.
    public static func bars(fromLevels levels: [Float], minimum: Float = 0.08) -> [Float] {
        guard let peak = levels.max(), peak > 0 else { return levels.map { _ in minimum } }
        return levels.map { max(minimum, min(1, $0 / peak)) }
    }

    /// How many of `count` bars are played at `position` of `duration`.
    public static func playedBars(count: Int, position: TimeInterval, duration: TimeInterval) -> Int {
        guard duration > 0, count > 0 else { return 0 }
        let fraction = min(1, max(0, position / duration))
        return Int((fraction * Double(count)).rounded(.down))
    }
}
