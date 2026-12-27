// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if DEBUG
import Foundation
import MessengerCore

/// The states of videos that `--screen` opens with the mock engine, for screenshots of the
/// `mvp-video-*` boards. Each adds Maya Chen's conversation (`DemoVideos`) and opens it.
@MainActor
enum VideoScreenshot: String, CaseIterable {
    /// A received video with a caption.
    case chat = "video-chat"
    /// A sent one.
    case sent = "video-sent"
    /// One on its way, held at 50%.
    case sending = "video-sending"
    /// The attach menu.
    case attach = "video-attach"
    /// The draft with a file beside the video.
    case mixed = "video-mixed"
    /// An upright clip.
    case tall = "video-tall"
    /// A very wide clip, with its controls below.
    case panorama = "video-panorama"
    /// It plays in its bubble.
    case inline = "video-inline"
    /// The player.
    case player = "video-player"
    /// The ways to save it.
    case save = "video-save"
    /// Checking attachment…, held.
    case checking = "video-checking"
    /// Can’t play this format.
    case unsupported = "video-unsupported"
    /// Video removed from this device.
    case removed = "video-removed"
    /// The draft, ready to send.
    case draft = "video-draft"
    /// The draft with Remove metadata on.
    case draftPrivate = "video-draft-private"
    /// The draft with a video from Files, and a file.
    case files = "video-files"
    /// The details could not be removed.
    case metadataError = "video-metadata-error"
    /// Preparing video, held.
    case preparing = "video-preparing"
    /// Preparation cancelled.
    case cancelled = "video-cancelled"
    /// Couldn’t prepare video.
    case failed = "video-failed"
    /// Shorten video.
    case trim = "video-trim"
    /// Shorten video with Remove metadata on.
    case trimPrivate = "video-trim-private"
    /// Message info of a sent video.
    case info = "video-info"
    /// Media of Shared in chat.
    case media = "video-media"

    /// The state to open in the chat, until it was opened.
    static var requested: VideoScreenshot?

    /// The state named by a `--screen` value, if any.
    init?(screen: String?) {
        guard let screen, let value = VideoScreenshot(rawValue: screen) else { return nil }
        self = value
    }

    /// The screens to open at launch.
    var path: [MainRoute] {
        let maya = DemoVideos.maya
        switch self {
        case .info: return [.chat(maya), .messageInfo(maya, nil)]
        case .media: return [.chat(maya), .contact(maya), .sharedInChat(maya, .media)]
        default: return [.chat(maya)]
        }
    }

    /// Whether the video is ours, on its way or sent.
    private var isOutgoing: Bool {
        switch self {
        case .sent, .sending, .info, .draft, .mixed, .preparing, .cancelled, .failed, .trim, .draftPrivate, .files, .metadataError, .trimPrivate: true
        default: false
        }
    }

    /// Sets the tools and brings the video once the model runs.
    func prepare(_ model: MessengerModel) {
        ContactsModel.shared(for: model).save(DemoVideos.maya)
        model.videoTools = DemoVideos.tools(
            checks: self == .checking ? .hold : self == .unsupported ? .fail : .real,
            preparations: self == .failed ? .fail : self == .metadataError ? .keepDetails : self == .preparing || self == .cancelled ? .hold : .real
        )
        model.setRemovesMediaMetadata([.draftPrivate, .metadataError, .trimPrivate].contains(self))
        Self.requested = self
        // The composer reads the text as the chat opens.
        if [.draft, .draftPrivate, .files, .metadataError, .mixed, .preparing, .cancelled, .failed].contains(self) {
            model.setDraft("The bridge is open again.", for: DemoVideos.maya)
        }
        guard self != .attach else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            try? await bring(to: model)
        }
    }

    /// Receives, attaches or sends the clip.
    private func bring(to model: MessengerModel) async throws {
        let size: (width: Int, height: Int) = self == .tall ? (720, 1280) : self == .panorama ? (1280, 400) : (1280, 720)
        let url = try await DemoVideos.clip(width: size.width, height: size.height)
        guard isOutgoing else {
            let name = self == .unsupported ? "Trail.webm" : DemoVideos.name
            try DemoVideos.receive(url, name: name, caption: "The bridge is open again.", in: model)
            if self == .removed, let (message, video) = await Self.video(in: model) { model.removeVideo(video, of: message) }
            return
        }
        await DemoVideos.attach(url, isHeld: self == .sending, isFromFiles: self == .files, in: model)
        switch self {
        case .cancelled:
            model.cancelVideoPreparation(for: DemoVideos.maya)
        case .sent, .sending, .info:
            for _ in 0 ..< 300 where model.videoDraft(for: DemoVideos.maya)?.prepared == nil {
                try await Task.sleep(for: .milliseconds(100))
            }
            let draft = AttachmentDraft().with(video: model.videoDraft(for: DemoVideos.maya))
            _ = await model.send("The bridge is open again.", attachments: draft, sendDirectly: true, to: DemoVideos.maya)
            model.removeVideo(for: DemoVideos.maya)
            model.setDraft("", for: DemoVideos.maya)
        default:
            break
        }
    }

    /// The first checked video of the conversation, once there is one; nil after 30 seconds.
    static func video(in model: MessengerModel) async -> (StoredMessage, StoredAttachment)? {
        for _ in 0 ..< 300 {
            if let message = model.messages(with: DemoVideos.maya).last(where: { $0.video != nil }), let video = message.video {
                return (message, video)
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return nil
    }
}
#endif
