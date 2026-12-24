// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// The designed bubble of a message with attachments on the Mac (desktop.css): its width and
/// insets. Nil for a photo of its own, which keeps the picture frame, and always nil on iPhone
/// and iPad and outside conversations, which keep their own measures.
enum AttachmentBubbleKind: Equatable {
    /// One file: as wide as its name, up to the width of a bundle (`.doc`).
    case file
    /// One voice note or audio file with its player (`.bubble.audio`).
    case audio
    /// More than one attachment, for example a photo with a file (`.bundle`).
    case bundle

    /// The kind of a message's bubble.
    ///
    /// - Parameters:
    ///   - message: The message.
    ///   - showsPhoto: Whether a photo can be drawn; one that cannot is a file row.
    ///   - verdict: The verdict of the audio file check; nil before it ran.
    @MainActor
    static func of(
        _ message: StoredMessage, showsPhoto: (StoredAttachment) -> Bool, verdict: (UUID) -> AudioFileVerdict?
    ) -> AttachmentBubbleKind? {
        #if os(macOS)
        guard let attachments = message.attachments, let first = attachments.first, !attachments.allSatisfy(\.isRemoved) else { return nil }
        guard attachments.count == 1 else { return .bundle }
        switch first.kind {
        case .image: return showsPhoto(first) ? nil : .file
        case .audio: return VoiceNoteSlots.player == nil ? .file : .audio
        // A video keeps the picture frame; one that does not play is a file row.
        case .file where first.isVideo: return showsPhoto(first) ? nil : .file
        case .file where first.isUncheckedVideo: return .file
        case .file: return AudioFileBubbleState.decide(first, verdict: verdict(first.id)) == .fileRow ? .file : .audio
        }
        #else
        return nil
        #endif
    }

    /// The width of the bubble where the conversation has room for it.
    var maximumWidth: CGFloat {
        self == .audio ? 320 : 330
    }

    /// Whether the bubble takes that width whatever its content.
    var fillsWidth: Bool {
        self != .file
    }

    /// The insets around the parts of a bundle; below them comes the caption or `bottomInset`.
    var contentInsets: EdgeInsets {
        self == .bundle ? EdgeInsets(top: 9, leading: 9, bottom: 0, trailing: 9) : EdgeInsets()
    }

    /// The insets of a player: those of its own bubble, none in a bundle.
    var playerInsets: EdgeInsets {
        self == .bundle ? EdgeInsets() : EdgeInsets(top: 10, leading: 12, bottom: 8, trailing: 12)
    }

    /// The insets of a file row.
    var fileInsets: EdgeInsets {
        self == .bundle ? EdgeInsets(top: 5, leading: 5, bottom: 5, trailing: 5) : EdgeInsets(top: 9, leading: 14, bottom: 0, trailing: 14)
    }

    /// The insets of the caption under the attachments.
    var captionInsets: EdgeInsets {
        switch self {
        case .file: EdgeInsets(top: 8, leading: 14, bottom: 9, trailing: 14)
        case .audio: EdgeInsets(top: 0, leading: 12, bottom: 9, trailing: 12)
        case .bundle: EdgeInsets(top: 8, leading: 12, bottom: 10, trailing: 12)
        }
    }

    /// The space below the last attachment without a caption; a player brings its own.
    var bottomInset: CGFloat {
        self == .audio ? 0 : 9
    }
}

extension EnvironmentValues {
    /// The bubble the attachments here are drawn in; nil keeps their default measures.
    @Entry var attachmentBubbleKind: AttachmentBubbleKind?
}
