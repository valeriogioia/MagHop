// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// A recorded voice note ready for the draft: what the voice note recorder hands to the
/// composer, and what the draft and the message keep in its one `FIELD_AUDIO` slot.
public struct VoiceNoteDraft: Equatable, Sendable {
    /// The LXMF audio mode, a raw `AM_*` value from `LXMFAudioMode` (for example
    /// `LXMFAudioMode.opusOgg`, 0x10, or a Codec2 mode 0x01–0x09).
    public var mode: UInt8
    /// The encoded audio, sent unchanged as the bytes of `FIELD_AUDIO`.
    public var data: Data
    /// The duration in seconds, when the recorder knows it.
    public var duration: TimeInterval?
    /// Seconds of opening silence removed before encoding (RM-086), kept only in local
    /// message metadata; nil when nothing was removed. Never sent.
    public var trimmedLead: TimeInterval?
    /// The opening silence measured on a fresh recording, before the safety margin; nil for a
    /// note that is not a fresh recording (restored by Edit message) or whose start was
    /// silent or uncertain. It decides whether the send counts toward the suggestion.
    public var openingSilence: TimeInterval?
    /// The take this note was recorded in, so that one recording counts once.
    public var takeID: UUID?

    /// Creates a voice note.
    ///
    /// - Parameters:
    ///   - mode: The LXMF audio mode (`LXMFAudioMode`), Ogg Opus by default.
    ///   - data: The encoded audio.
    ///   - duration: The duration in seconds, if known.
    ///   - trimmedLead: Seconds removed from the start before encoding, if any.
    ///   - openingSilence: The measured opening silence of a fresh recording.
    ///   - takeID: The take it was recorded in.
    public init(
        mode: UInt8 = LXMFAudioMode.opusOgg, data: Data, duration: TimeInterval? = nil, trimmedLead: TimeInterval? = nil,
        openingSilence: TimeInterval? = nil, takeID: UUID? = nil
    ) {
        self.mode = mode
        self.data = data
        self.duration = duration
        self.trimmedLead = trimmedLead
        self.openingSilence = openingSilence
        self.takeID = takeID
    }
}
