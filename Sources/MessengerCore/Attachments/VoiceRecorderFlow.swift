// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// Microphone authorization as the voice note recorder sees it.
public enum MicrophoneAccess: Equatable, Sendable {
    /// The user has not answered the system prompt yet.
    case undetermined
    /// Recording is allowed.
    case granted
    /// The user turned access off. It can be turned on in Settings.
    case denied
    /// A device policy (for example Screen Time) blocks access. The user may not change it.
    case restricted
}

/// The voice note recorder's states and transitions (`mvp-attachment-voice-*`), without any
/// audio hardware, so that they can be tested.
///
/// Tap to record; **Cancel** drops only the current take (the rest of the draft, including a
/// voice note already in it, stays because the recorder then finishes with nil); **Stop**
/// opens review; only an explicit **Add** in review hands the note to the composer, where Send
/// is yet another tap. The recorder finishes exactly once.
public struct VoiceRecorderFlow: Equatable, Sendable {
    /// Where the recorder is.
    public enum Phase: Equatable, Sendable {
        /// Not started.
        case idle
        /// Waiting for the answer to the system microphone prompt.
        case askingPermission
        /// Microphone access is off; `restricted` when Settings cannot turn it on.
        case accessOff(restricted: Bool)
        /// Capturing the current take.
        case recording
        /// The take was stopped and is being encoded.
        case encoding
        /// The encoded take, ready to play back, discard or add.
        case review(VoiceNoteDraft)
        /// Recording or encoding failed, with a message for the user.
        case failed(String)
        /// The recorder has finished and handed its result to the composer.
        case finished
    }

    /// Side effects the view performs for a transition, in order.
    public enum Effect: Equatable, Sendable {
        /// Show the system microphone prompt.
        case requestPermission
        /// Start capturing a new take.
        case startCapture
        /// Stop capturing and encode the take.
        case stopCapture
        /// Stop capturing and throw the take away.
        case discardCapture
        /// Stop any playback of the take under review.
        case stopPlayback
        /// Post one VoiceOver announcement.
        case announce(String)
        /// Hand the result to the composer: the note to keep, or nil.
        case finish(VoiceNoteDraft?)
        /// Encode the whole take again, without the cut (Keep original).
        case encodeOriginal
    }

    /// Announced once when a take starts.
    public static let startedAnnouncement = "Recording started."
    /// Announced once when a take stops and review opens.
    public static let stoppedAnnouncement = "Recording stopped. Review your voice note."
    /// Takes shorter than this are dropped as accidental taps (other LXMF clients use 0.6 s).
    public static let minimumDuration: TimeInterval = 0.5
    /// A take stops by itself at this length and opens review.
    public static let maximumDuration: TimeInterval = 300

    /// The current phase.
    public private(set) var phase: Phase = .idle

    /// Creates a recorder flow in `idle`.
    public init() {}

    /// Starts the recorder with the current microphone authorization.
    public mutating func start(access: MicrophoneAccess) -> [Effect] {
        guard phase == .idle else { return [] }
        return apply(access, askIfUndetermined: true)
    }

    /// The answer to the system prompt, or the authorization rechecked on return from Settings.
    public mutating func accessChanged(_ access: MicrophoneAccess) -> [Effect] {
        switch phase {
        case .askingPermission:
            return apply(access, askIfUndetermined: false)
        case .accessOff:
            return access == .granted ? apply(access, askIfUndetermined: false) : []
        default:
            return []
        }
    }

    /// Cancel or close: drops only the current take (or the take under review) and finishes
    /// with nil.
    public mutating func cancel() -> [Effect] {
        switch phase {
        case .finished:
            return []
        case .recording, .encoding:
            phase = .finished
            return [.discardCapture, .announce("Recording canceled."), .finish(nil)]
        case .review:
            phase = .finished
            return [.stopPlayback, .finish(nil)]
        case .idle, .askingPermission, .accessOff, .failed:
            phase = .finished
            return [.finish(nil)]
        }
    }

    /// Stop: ends the take and opens review once it is encoded.
    public mutating func stop() -> [Effect] {
        guard phase == .recording else { return [] }
        phase = .encoding
        return [.stopCapture]
    }

    #if os(macOS)
    /// Why a take that is too short opens no review: a Mac user clicks.
    static let tooShortMessage = "The recording was too short. Click Record again to try again."
    #else
    /// Why a take that is too short opens no review.
    static let tooShortMessage = "The recording was too short. Tap Record again to try again."
    #endif

    /// The encoded take. Too short a take returns to an error the user can dismiss.
    public mutating func encoded(_ note: VoiceNoteDraft) -> [Effect] {
        guard phase == .encoding else { return [] }
        if note.data.isEmpty || (note.duration ?? 0) < Self.minimumDuration {
            phase = .failed(Self.tooShortMessage)
            return [.announce("The recording was too short.")]
        }
        phase = .review(note)
        guard let trimmed = note.trimmedLead, trimmed > 0 else { return [.announce(Self.stoppedAnnouncement)] }
        return [.announce(Self.stoppedAnnouncement + " " + VoiceNoteText.trimmedNotice(trimmed) + ".")]
    }

    /// Keep original in review: asks for the whole take again. Only a take that was cut
    /// offers it; the preference stays on.
    public mutating func keepOriginal() -> [Effect] {
        guard case .review(let note) = phase, (note.trimmedLead ?? 0) > 0 else { return [] }
        return [.stopPlayback, .encodeOriginal]
    }

    /// The whole take, encoded again after Keep original: it replaces the cut take in review.
    public mutating func restoredOriginal(_ note: VoiceNoteDraft) -> [Effect] {
        guard case .review(let current) = phase, (current.trimmedLead ?? 0) > 0, note.trimmedLead == nil,
              !note.data.isEmpty else { return [] }
        phase = .review(note)
        return [.announce("Original recording kept.")]
    }

    /// Capture or encoding failed.
    public mutating func failed(_ message: String) -> [Effect] {
        switch phase {
        case .recording, .encoding:
            phase = .failed(message)
            return [.discardCapture, .announce(message)]
        default:
            return []
        }
    }

    /// Record again from review or after a failure: drops the current take and starts a new
    /// one. Access was already granted.
    public mutating func recordAgain() -> [Effect] {
        switch phase {
        case .review:
            phase = .recording
            return [.stopPlayback, .startCapture, .announce(Self.startedAnnouncement)]
        case .failed:
            phase = .recording
            return [.startCapture, .announce(Self.startedAnnouncement)]
        default:
            return []
        }
    }

    /// Add: the only way the take reaches the draft.
    public mutating func add() -> [Effect] {
        guard case .review(let note) = phase else { return [] }
        phase = .finished
        return [.stopPlayback, .finish(note)]
    }

    /// Moves on from an authorization.
    private mutating func apply(_ access: MicrophoneAccess, askIfUndetermined: Bool) -> [Effect] {
        switch access {
        case .undetermined where askIfUndetermined:
            phase = .askingPermission
            return [.requestPermission]
        case .undetermined, .denied:
            phase = .accessOff(restricted: false)
            return []
        case .restricted:
            phase = .accessOff(restricted: true)
            return []
        case .granted:
            phase = .recording
            return [.startCapture, .announce(Self.startedAnnouncement)]
        }
    }
}

/// The samples of the take being recorded, mono at `OpusVoiceCodec.sampleRate`, with the
/// recent input levels for the live meter.
public struct VoiceTake: Equatable, Sendable {
    /// The captured samples.
    public private(set) var samples: [Float] = []
    /// The most recent levels, 0 to 1, oldest first, at most `levelCount`.
    public private(set) var levels: [Float] = []
    /// How many levels the meter shows.
    public let levelCount: Int
    /// The sample rate of `samples`.
    public let sampleRate: Double
    /// Identity of this take, so that one recording counts once toward the suggestion.
    public let id: UUID

    /// Creates an empty take.
    public init(levelCount: Int = 28, sampleRate: Double = OpusVoiceCodec.sampleRate, id: UUID = UUID()) {
        self.levelCount = max(1, levelCount)
        self.sampleRate = sampleRate
        self.id = id
    }

    /// The recorded length in seconds.
    public var duration: TimeInterval {
        Double(samples.count) / sampleRate
    }

    /// Whether the take has reached `VoiceRecorderFlow.maximumDuration`.
    public var isFull: Bool {
        duration >= VoiceRecorderFlow.maximumDuration
    }

    /// Appends captured samples, up to the maximum duration, and records their level.
    public mutating func append(_ chunk: [Float]) {
        guard !chunk.isEmpty else { return }
        let room = Int(VoiceRecorderFlow.maximumDuration * sampleRate) - samples.count
        guard room > 0 else { return }
        samples.append(contentsOf: chunk.prefix(room))
        levels.append(Self.level(of: chunk))
        if levels.count > levelCount {
            levels.removeFirst(levels.count - levelCount)
        }
    }

    /// The meter level of a chunk: its RMS on a 50 dB scale, from 0 (silence) to 1.
    public static func level(of chunk: [Float]) -> Float {
        guard !chunk.isEmpty else { return 0 }
        let power = chunk.reduce(Float(0)) { $0 + $1 * $1 } / Float(chunk.count)
        guard power > 0 else { return 0 }
        let decibels = 10 * log10(power)
        return min(1, max(0, (decibels + 50) / 50))
    }

    /// Encodes the take to an Ogg Opus voice note with its duration (RM-086). The whole take
    /// is measured before compression; with `skippingOpeningPause` its opening silence is cut
    /// first, keeping `OpeningSilence.margin` before the first sound. Silent, uncertain and
    /// too-short takes stay whole. The note carries the measured lead for the suggestion count.
    ///
    /// - Parameter skippingOpeningPause: Whether Skip pause at the start is on.
    public func encode(skippingOpeningPause: Bool = false) throws(OpusVoiceCodec.CodecError) -> VoiceNoteDraft {
        let analysis = OpeningSilence.analyze(samples, sampleRate: sampleRate)
        let cut = skippingOpeningPause && analysis.trimSamples > 0
        let kept = cut ? analysis.trimmed(samples) : samples
        let data = try OpusVoiceCodec.encode(samples: kept)
        return VoiceNoteDraft(
            mode: LXMFAudioMode.opusOgg, data: data, duration: Double(kept.count) / sampleRate,
            trimmedLead: cut ? analysis.trim : nil, openingSilence: analysis.lead, takeID: id
        )
    }
}
