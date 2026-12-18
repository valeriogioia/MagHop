// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// Where the voice note module plugs into conversations. The composer and the bubbles call
/// these; the voice note module sets them once at launch (`VoiceNoteSlots.recorder = ...`).
/// While a slot is nil the composer hides **Voice note** and bubbles show a voice note as a
/// file row with **Save to Files**.
@MainActor
enum VoiceNoteSlots {
    /// Builds the recorder shown in place of the composer bar (`mvp-attachment-voice-*`,
    /// second and third screens): recording, Cancel (drops only the current take), Stop and
    /// review. It calls `finish` once: with the voice note the user keeps, or nil when the
    /// user cancels. The composer puts the note in the draft, confirming a replacement first;
    /// Send stays a separate tap. Microphone permission is the recorder's.
    typealias Recorder = @MainActor (_ peer: Data, _ finish: @escaping @MainActor (VoiceNoteDraft?) -> Void) -> AnyView

    /// Builds the voice note inside a bubble: the one player with pause and seek, or, for
    /// audio this device cannot play, the reason and **Save to Files** (`saveToFiles`).
    /// `data` reads the private copy (nil once removed).
    typealias Player = @MainActor (
        _ attachment: StoredAttachment, _ outgoing: Bool, _ data: @escaping @MainActor () -> Data?,
        _ saveToFiles: @escaping @MainActor () -> Void
    ) -> AnyView

    /// The recorder, set by the voice note module.
    static var recorder: Recorder?
    /// The bubble player, set by the voice note module.
    static var player: Player?
    /// Plays or pauses a stored voice note, for the message's VoiceOver action, as its bubble
    /// would (`outgoing` decides whether a received note's opening pause is skipped). Set by
    /// the voice note module.
    static var togglePlayback: (@MainActor (
        _ attachment: StoredAttachment, _ outgoing: Bool, _ data: @escaping @MainActor () -> Data?
    ) -> Void)?
}
