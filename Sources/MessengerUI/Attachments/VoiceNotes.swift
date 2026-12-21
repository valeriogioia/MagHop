// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI

/// The voice note module: plugs the recorder and the bubble player into `VoiceNoteSlots`.
@MainActor
enum VoiceNotes {
    /// Sets the slots. Called once at launch. Without `recording` (the Mac, until it has a
    /// capture path) only playback is installed and the composer shows no mic (audit 06).
    static func install(recording: Bool = true) {
        // A temporary export copy left by a relaunch during Save to Files or Share… (RM-085).
        VoiceNoteExportStaging().releaseAll()
        #if DEBUG && targetEnvironment(simulator)
        // The simulator has no on-device speech model: Debug runs transcribe with a mock that
        // shows a measured preparation, then a fixed sentence (RM-088).
        MessengerModel.makeTranscriptionEngine = { MockVoiceTranscriptionEngine(delay: 1) }
        #endif
        if recording {
            VoiceNoteSlots.recorder = { _, finish in
                AnyView(VoiceRecorderView(finish: finish))
            }
        }
        VoiceNoteSlots.player = { attachment, outgoing, data, saveToFiles in
            AnyView(VoiceNoteBubbleContent(attachment: attachment, isOutgoing: outgoing, data: data, saveToFiles: saveToFiles))
        }
        VoiceNoteSlots.togglePlayback = { attachment, outgoing, data in
            let detail = VoiceNotePlayer.detail(mode: attachment.audioMode ?? LXMFAudioMode.custom, size: attachment.size)
            VoiceNotePlayer.shared.toggle(
                key: attachment.id.uuidString, detail: detail, received: !outgoing, followsSpeed: true, data: data
            )
        }
    }
}
