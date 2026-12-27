// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// The texts of videos (`design/Video-0.3.0.md`), shared by iPhone, iPad and Mac.
public enum VideoText {
    /// "0:18", "12:05" or "1:02:03".
    public static func clock(_ seconds: Double) -> String {
        let total = whole(seconds)
        let (hours, minutes, rest) = (total / 3600, total / 60 % 60, total % 60)
        let end = String(format: "%02d", rest)
        return hours > 0 ? "\(hours):" + String(format: "%02d", minutes) + ":\(end)" : "\(minutes):\(end)"
    }

    /// "18 seconds", "1 minute 5 seconds", for VoiceOver.
    public static func spoken(_ seconds: Double) -> String {
        VoiceNoteText.spokenDuration(Double(whole(seconds)))
    }

    /// The place in a video, for VoiceOver: "7 of 18 seconds", or "1 minute 5 seconds of 2 minutes"
    /// from a minute on.
    public static func spokenPosition(_ position: Double, of duration: Double) -> String {
        let length = spoken(duration)
        return whole(duration) < 60 ? "\(whole(position)) of \(length)" : "\(spoken(position)) of \(length)"
    }

    /// The seconds as a whole number that is safe to show, whatever the file said.
    private static func whole(_ seconds: Double) -> Int {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        return Int(min(seconds, 359_999).rounded())
    }

    /// The label of a video without a caption, in Chats, quotes and notifications: "Video · 0:18",
    /// or "Video" when the length is unknown.
    public static func summary(duration: Double?) -> String {
        duration.map { "Video · \(clock($0))" } ?? "Video"
    }

    /// The same for VoiceOver: "Video, 18 seconds".
    public static func spokenSummary(duration: Double?) -> String {
        duration.map { "Video, \(spoken($0))" } ?? "Video"
    }

    /// "0:18 · 3.8 MB", with what is known.
    public static func detail(duration: Double?, size: Int?) -> String {
        [duration.map(clock), size.map(AttachmentSizeText.item)].compactMap { $0 }.joined(separator: " · ")
    }

    /// "Play video with sound, 18 seconds", for the Play control of a bubble.
    public static func play(duration: Double?, muted: Bool = false) -> String {
        let action = muted ? "Play video muted" : "Play video with sound"
        return duration.map { "\(action), \(spoken($0))" } ?? action
    }

    /// "Preparing video · 42%", or without the share while it is unknown.
    public static func preparing(_ share: Double?) -> String {
        share.map { "Preparing video · \(percent($0))%" } ?? "Preparing video"
    }

    /// "Preparing video, 42 percent", for VoiceOver.
    public static func spokenPreparing(_ share: Double?) -> String {
        share.map { "Preparing video, \(percent($0)) percent" } ?? "Preparing video"
    }

    /// A share from 0 to 1 as a whole percentage.
    private static func percent(_ share: Double) -> Int {
        guard share.isFinite else { return 0 }
        return Int((min(max(share, 0), 1) * 100).rounded(.down))
    }

    /// What the file carries along, in the tray.
    public static func metadataNote(_ draft: VideoDraft) -> String {
        if draft.isFromFiles { return "Added from Files. This video keeps its original metadata." }
        return draft.removesMetadata ? "Date, location and camera details will be removed."
            : "This video keeps its metadata, including date and location."
    }

    /// The same for the copy that Shorten makes.
    public static func trimNote(removesMetadata: Bool) -> String {
        removesMetadata ? "The trimmed copy won’t include the date, location or camera details. Your original stays unchanged."
            : "The trimmed copy keeps its metadata. Your original stays unchanged."
    }

    /// Shown when the details of the video called `name` cannot be removed.
    public static func metadataNotRemoved(_ name: String) -> String {
        "The details could not be removed from “\(FileNameText.shortened(FileNameText.plain(name)))”. Remove it or choose another video."
    }

    /// The same before an export.
    public static let exportMetadata = "The file keeps its metadata, including the date and location if recorded."
    /// Shown after Cancel.
    public static let cancelled = "Preparation cancelled."
    /// Its action.
    public static let prepare = "Prepare video"
    /// Shown after a failure.
    public static let failed = "Couldn’t prepare video. Your draft is safe."
    /// Shown for a chosen video that cannot be read.
    public static let unreadable = "This video could not be read."
    /// The note of a checked video this device cannot play.
    public static let unsupported = "Can’t play this format"
    /// Shown while a complete attachment is checked.
    public static let checking = "Checking attachment…"
    /// Shown after Remove.
    public static let removed = "Video removed from this device"
    /// Shown when the local copy was already missing.
    public static let missing = "Video no longer on this device"
    /// Opens the ways to save a video: the sheet on iPhone and iPad, the panel on the Mac.
    public static var saveAction: String {
        #if os(macOS)
        "Save…"
        #else
        "Save video"
        #endif
    }

    /// The question before Remove.
    public static let removeTitle = "Remove video from this device?"

    /// What Remove does.
    public static func removeMessage(size: Int) -> String {
        "This frees up \(AttachmentSizeText.amount(size)). The message, other attachments and exported copies will stay."
    }

    /// "Replace photo?", before an item takes the place of another.
    public static func replaceTitle(_ current: AttachmentDraft.Replacement) -> String {
        "Replace \(name(current))?"
    }

    /// What Replace does when a video comes in.
    public static func replaceMessage(byVideo current: AttachmentDraft.Replacement) -> String {
        "This video will replace the \(name(current)). Your text and files will stay."
    }

    /// What Replace does when a photo or a voice note takes the place of the video.
    public static func replaceMessage(videoBy added: AttachmentDraft.Replacement) -> String {
        "The selected \(name(added)) will replace this video. Your text and files will stay."
    }

    /// An item inside a sentence.
    private static func name(_ item: AttachmentDraft.Replacement) -> String {
        switch item {
        case .none: return "attachment"
        case .photo: return "photo"
        case .voiceNote: return "voice note"
        case .video: return "video"
        }
    }
}
