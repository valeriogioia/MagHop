// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import Photos
import RNSKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// Photos, files and voice notes inside conversations (`mvp-attachment-bubbles-*`,
// `mvp-attachment-send-*`, `mvp-attachment-receive-*`, `mvp-attachment-storage-*` and
// `mvp-attachment-voice-*` boards).

/// A file that can be exported with `.fileExporter`.
struct AttachmentDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    /// The bytes.
    let data: Data

    /// Creates a document.
    init(data: Data) {
        self.data = data
    }

    /// Reads a document (unused: export only).
    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    /// Writes the bytes.
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// What a bubble asks the conversation to do with an attachment.
enum AttachmentRequest: Equatable {
    /// Open the photo full screen.
    case viewPhoto(StoredAttachment)
    /// Open a video in the player.
    case viewVideo(StoredAttachment)
    /// Ask where to save a copy of a video.
    case chooseVideoExport(StoredAttachment)
    /// Save a copy of a video with the Files exporter.
    case saveVideo(StoredAttachment)
    /// Share a copy of a video with the share sheet.
    case shareVideo(StoredAttachment)
    /// Open File details of a file.
    case preview(StoredAttachment)
    /// Save a copy with the Files exporter.
    case saveToFiles(StoredAttachment)
    /// Share a copy of a file with the share sheet.
    case share(StoredAttachment)
    /// List the files of the message, to choose one (Files…).
    case chooseFile
    /// Save or share the original audio of a voice note (RM-085).
    case exportVoiceNote(StoredAttachment, VoiceNoteExport.Action)
}

/// The attachments at the top of a bubble: the photo, the file rows, the voice note, or the
/// "Attachments removed" placeholder.
struct AttachmentBubbleContent: View {
    @Bindable var model: MessengerModel
    let message: StoredMessage
    /// Whether the bubble is ours (white text on blue).
    let outgoing: Bool
    /// Handles a request of the bubble.
    let request: (AttachmentRequest) -> Void
    @Environment(\.conversationColors) private var colors
    @Environment(\.attachmentBubbleKind) private var kind

    var body: some View {
        let attachments = message.attachments ?? []
        BubbleColumn(spacing: kind == .bundle ? 0 : 6) {
            if !attachments.isEmpty, message.video == nil, attachments.allSatisfy(\.isRemoved) {
                Label("Attachments removed", systemImage: "paperclip")
                    .font(.subheadline)
                    .magHopSupportingText(
                        otherwise: outgoing ? (colors.isPop ? colors.outgoingSecondary : Color.white.opacity(0.85)) : Color.secondary,
                        isTinted: outgoing
                    )
                    .padding(.horizontal, 10)
                    .padding(.top, 8)
            } else {
                ForEach(attachments) { attachment in
                    if kind == .bundle, attachment.id != attachments.first?.id {
                        // A rule between the parts of a bundle (`.part+.part`).
                        Rectangle()
                            .fill(outgoing ? colors.outgoingText : colors.incomingText)
                            .frame(height: 1)
                            .padding(.vertical, 10)
                            .accessibilityHidden(true)
                    }
                    switch attachment.kind {
                    case .image:
                        photo(attachment)
                    case .file where attachment.isUncheckedVideo:
                        // The check had no result yet: only the size is known.
                        CheckingAttachmentCard(size: attachment.size)
                            .padding(kind == .bundle ? 0 : 6)
                    case .file where attachment.isVideo:
                        VideoBubble(model: model, message: message, attachment: attachment, outgoing: outgoing, request: request)
                    case .file:
                        if AudioFileValidator.isCandidate(attachment) {
                            // Verified audio plays inline; anything else stays a file row.
                            AudioFileBubbleContent(
                                attachment: attachment, isOutgoing: outgoing, url: model.attachmentURL(attachment, of: message),
                                data: { model.attachmentData(attachment, of: message) },
                                saveToFiles: { request(.saveToFiles(attachment)) }
                            ) {
                                request(.preview(attachment))
                            }
                        } else {
                            FileAttachmentRow(attachment: attachment, outgoing: outgoing) {
                                // A picture that is still being prepared has nothing to open yet.
                                if attachment.size > 0 || !message.isAwaitingPreparation { request(.preview(attachment)) }
                            }
                        }
                    case .audio:
                        if let player = VoiceNoteSlots.player, !attachment.isRemoved {
                            player(attachment, outgoing, { model.attachmentData(attachment, of: message) }) {
                                request(.exportVoiceNote(attachment, .saveToFiles))
                            }
                            .environment(\.voiceTranscriptContext, VoiceTranscriptContext(controller: model.voiceTranscription, message: message))
                        } else {
                            FileAttachmentRow(
                                attachment: attachment, outgoing: outgoing,
                                note: attachment.isRemoved ? nil : (attachment.usability == .unsupportedAudio
                                    ? VoiceNotePlayability.unsupportedReason(mode: attachment.audioMode ?? LXMFAudioMode.custom) : "Voice note")
                            ) {
                                request(.exportVoiceNote(attachment, .saveToFiles))
                            }
                        }
                    }
                }
            }
        }
        .padding(kind?.contentInsets ?? EdgeInsets())
        // A photo stays centered when a caption makes its bubble wider.
        .layoutValue(key: BubbleColumnCentered.self, value: attachments.contains { ($0.kind == .image || $0.video == .playable) && !$0.isRemoved })
    }

    /// The upright size of a photo the bubble can show; nil when it is damaged, removed or
    /// missing, and drawn as a file row instead.
    static func photoGeometry(_ attachment: StoredAttachment, of message: StoredMessage, model: MessengerModel) -> PhotoGeometry? {
        guard attachment.usability == .ready, !attachment.isRemoved else { return nil }
        return PhotoThumbnailCache.geometry(attachment) { model.displayURL(attachment, of: message) }
    }

    /// The whole photo, aspect-fit at its own size (RM-084); a damaged or missing one offers
    /// Save to Files instead.
    @ViewBuilder
    private func photo(_ attachment: StoredAttachment) -> some View {
        let url = model.displayURL(attachment, of: message)
        if let url, let geometry = Self.photoGeometry(attachment, of: message, model: model) {
            ChatPhoto(attachment: attachment, geometry: geometry, outgoing: outgoing, url: url) {
                request(.viewPhoto(attachment))
            }
        } else {
            FileAttachmentRow(attachment: attachment, outgoing: outgoing, note: attachment.isRemoved ? nil : "This photo can’t be shown.") {
                request(.saveToFiles(attachment))
            }
        }
    }
}

/// One file of a bubble: the document symbol, the name and the size. A tap opens its details.
struct FileAttachmentRow: View {
    let attachment: StoredAttachment
    let outgoing: Bool
    /// A note below the size, for example why it cannot be shown.
    var note: String?
    let open: () -> Void
    @Environment(\.conversationColors) private var colors
    @Environment(\.attachmentBubbleKind) private var kind

    var body: some View {
        let detail = kind == nil ? Font.caption : .system(size: 12)
        Button(action: open) {
            HStack(alignment: .center, spacing: 10) {
                if kind == nil {
                    Image(systemName: Self.symbol(for: attachment.name))
                        .font(.system(size: 18))
                        .foregroundStyle(outgoing ? colors.outgoingText : colors.accent)
                        .frame(width: 40, height: 40)
                        .background(outgoing ? colors.outgoingTile(glassOpacity: 0.18) : colors.accentTile,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else {
                    // The Mac boards draw the plain symbol beside a regular name (`.doc`).
                    Image(systemName: Self.symbol(for: attachment.name))
                        .font(.system(size: 21))
                        .frame(width: 25)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(FileNameText.isolated(attachment.name))
                        .font(kind == nil ? .body.weight(.semibold) : ConversationType.body)
                        .fixedSize(horizontal: false, vertical: true)
                    // A picture that is still being prepared has no size yet.
                    if attachment.size > 0 {
                        Text(AttachmentSizeText.item(attachment.size))
                            .font(detail)
                            .opacity(0.8)
                    }
                    if let note {
                        Text(note)
                            .font(detail)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                // A file of its own on the Mac is as wide as its name.
                if kind != .file {
                    Spacer(minLength: 0)
                }
            }
            .foregroundStyle(outgoing ? colors.outgoingText : colors.incomingText)
            .padding(kind?.fileInsets ?? EdgeInsets(top: 10, leading: 10, bottom: 0, trailing: 10))
            .frame(minHeight: MagHopStyle.minimumTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("File \(FileNameText.isolated(attachment.name))"
            + (attachment.size > 0 ? ", \(AttachmentSizeText.item(attachment.size))" : "") + (note.map { ". \($0)" } ?? ""))
        .accessibilityHint(note == nil ? "Opens the file details" : AttachmentSaveText.savesCopyHint)
        .accessibilityAddTraits(.isButton)
    }

    /// A symbol for a file name: a route for GPS tracks, a document otherwise.
    static func symbol(for name: String) -> String {
        switch (name as NSString).pathExtension.lowercased() {
        case "gpx", "kml", "geojson": return "point.topleft.down.to.point.bottomright.curvepath"
        case "jpg", "jpeg", "png", "heic", "webp", "gif": return "photo"
        case "ogg", "opus", "m4a", "mp3", "wav", "c2": return "waveform"
        case "pdf": return "doc.richtext"
        default: return "doc.text"
        }
    }
}

/// The progress or interruption line under one of our messages with attachments: a bar with
/// "Sending 340 KB of 1.2 MB", or "Transfer interrupted." with what happens next.
struct OutgoingTransferLine: View {
    let state: OutboundTransferState
    /// The text of an interrupted transfer (`DeliveryReceipt.interruptionText`).
    let interruptionText: String?
    /// The sentence that ends it (`DeliveryReceipt.nextStep`).
    var nextStep: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        switch state {
        case .progress(let progress):
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: reduceMotion ? (progress.fraction * 4).rounded(.down) / 4 : progress.fraction)
                    .tint(MagHopThemedStyle.accent)
                Text("Sending \(AttachmentSizeText.item(progress.completed)) of \(AttachmentSizeText.item(progress.total))")
                    .font(.footnote)
                    .magHopSupportingText()
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 290, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Sending \(AttachmentSizeText.item(progress.completed)) of \(AttachmentSizeText.item(progress.total))")
        case .interrupted:
            RetryNoteText(text: interruptionText ?? "Transfer interrupted.", nextStep: nextStep)
                .font(.footnote)
                .magHopSupportingText()
        }
    }
}

/// The note under one of our messages: on one line when it fits, else with the whole sentence
/// about what happens next on a line of its own (`mvp-retryWait`). Each sentence wraps when it is
/// wider than the line by itself, as at accessibility sizes.
struct RetryNoteText: View {
    /// The whole note.
    let text: String
    /// The sentence that ends it (`DeliveryReceipt.nextStep`); nil keeps the note one paragraph.
    let nextStep: String?

    /// The note, aligned with the trailing edge of the message.
    var body: some View {
        Group {
            if let lines = RetryNoteLines(text, nextStep: nextStep) {
                ViewThatFits(in: .horizontal) {
                    Text(text)
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(lines.reason)
                        Text(lines.next)
                    }
                }
            } else {
                Text(text)
            }
        }
        .multilineTextAlignment(.trailing)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// A message arriving from a contact (`mvp-attachment-receive-*`): "Incoming attachment" with
/// its size and progress, or why it did not arrive, with Ask to resend.
struct InboundTransferCard: View {
    let transfer: InboundTransfer
    let askToResend: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.down.to.line")
                        .font(.system(size: 18))
                        .foregroundStyle(MagHopThemedStyle.accent)
                        .frame(width: 40, height: 40)
                        .background(MagHopThemedStyle.infoFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Incoming attachment")
                            .font(.body.weight(.semibold))
                        Text(AttachmentSizeText.amount(total))
                            .font(.caption)
                            .magHopSupportingText()
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .frame(maxWidth: 290, alignment: .leading)
                .background(MagHopSurface.group, in: RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous)
                        .strokeBorder(ConversationStyle.hairline, lineWidth: 1)
                }
                detail
            }
            .accessibilityElement(children: .contain)
            Spacer(minLength: 48)
        }
    }

    /// The total size of the transfer.
    private var total: Int {
        switch transfer.state {
        case .receiving(let progress): return progress.total
        case .refused(let size, _): return size
        case .interrupted, .cancelled, .completed: return 0
        }
    }

    /// The progress, or the failure with Ask to resend.
    @ViewBuilder
    private var detail: some View {
        switch transfer.state {
        case .receiving(let progress):
            ProgressView(value: reduceMotion ? (progress.fraction * 4).rounded(.down) / 4 : progress.fraction)
                .tint(MagHopThemedStyle.accent)
                .frame(maxWidth: 290)
            Text("Downloading \(AttachmentSizeText.item(progress.completed)) of \(AttachmentSizeText.amount(progress.total))")
                .font(.footnote)
                .magHopSupportingText()
        case .refused(_, let limit):
            failure(title: "Attachment too large", text: "This device accepts messages up to \(AttachmentSizeText.item(limit)).")
        case .interrupted:
            failure(title: "Download interrupted", text: "The transfer ended before the file arrived.")
        case .cancelled, .completed:
            EmptyView()
        }
    }

    /// A failure line, its explanation and Ask to resend.
    private func failure(title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(MagHopTone.badText)
            Text(text)
                .font(.subheadline)
                .magHopSupportingText()
                .fixedSize(horizontal: false, vertical: true)
            Button("Ask to resend", action: askToResend)
                .font(.body.weight(.semibold))
                .foregroundStyle(MagHopThemedStyle.accent)
                .buttonStyle(.plain)
                .frame(minHeight: MagHopStyle.minimumTarget)
                .accessibilityHint("Prepares a message asking to send it again")
        }
    }
}

/// The Attachments section of Message info (`mvp-attachment-storage-*`): every item with its
/// size, the encoded total, where the copies are, and Remove attachments… with its
/// confirmation.
struct AttachmentInfoSection: View {
    @Bindable var model: MessengerModel
    let message: StoredMessage
    @State private var confirmsRemoval = false
    @State private var voiceExport: VoiceNoteExportRequest?
    @State private var videoExport: VideoExportRequest?
    @State private var confirmsVideoRemoval = false
    @State private var poster: Image?
    @Environment(\.conversationColors) private var colors

    var body: some View {
        if message.isCheckingAttachment {
            checking
        } else {
            items
        }
    }

    /// What is known before the check of an attachment ends: its size.
    private var checking: some View {
        VStack(alignment: .leading, spacing: 7) {
            SectionTitle(text: "Attachments")
            RowGroup {
                CardRow(
                    systemImage: "paperclip", title: VideoText.checking,
                    subtitle: AttachmentSizeText.item((message.attachments ?? []).reduce(0) { $0 + $1.size })
                )
            }
        }
    }

    /// Every item, where the copies are, and what can be done with them.
    private var items: some View {
        let attachments = message.attachments ?? []
        // Nothing can be saved or removed before the message left.
        let isPending = message.isAwaitingPreparation
        let video = isPending ? nil : message.video.flatMap { model.hasLocalCopy($0, of: message) ? $0 : nil }
        let total = message.encodedSize.map { " · \(AttachmentSizeText.amount($0)) total" } ?? ""
        return VStack(alignment: .leading, spacing: 7) {
            SectionTitle(text: "Attachments\(total)")
            RowGroup {
                ForEach(Array(attachments.enumerated()), id: \.element.id) { index, attachment in
                    if index > 0 {
                        Divider().padding(.leading, 56)
                    }
                    if attachment.isVideo, attachment.id == video?.id || isPending {
                        videoRow(attachment)
                    } else if attachment.isUncheckedVideo {
                        CardRow(systemImage: "paperclip", title: VideoText.checking, subtitle: AttachmentSizeText.item(attachment.size))
                    } else {
                        CardRow(
                            systemImage: symbol(attachment),
                            title: attachment.kind == .audio ? "Voice note" : PhotoCaption.displayName(of: attachment, in: message),
                            subtitle: attachment.isRemoved
                                ? "\(AttachmentSizeText.item(attachment.size)) · Removed from this device"
                                : detail(attachment)
                        )
                    }
                    // Transcribed on this device and the actual language, also when hidden (RM-088).
                    if attachment.kind == .audio, !attachment.isRemoved,
                       let transcript = model.voiceTranscription.transcript(messageID: message.id, attachmentID: attachment.id) {
                        Divider().padding(.leading, 16)
                        HStack {
                            Text(VoiceTranscriptText.infoRow)
                            Spacer(minLength: 8)
                            Text(transcript.languageName)
                                .foregroundStyle(.secondary)
                        }
                        .font(.subheadline)
                        .padding(.horizontal, 16)
                        .frame(minHeight: MagHopStyle.minimumTarget)
                        .accessibilityElement(children: .combine)
                    }
                    if attachment.kind == .audio, model.canExportVoiceNote(attachment, of: message) {
                        ForEach(VoiceNoteExport.Action.allCases, id: \.self) { action in
                            Divider().padding(.leading, 56)
                            exportButton(action, attachment: attachment)
                        }
                    }
                }
            }
            Text(video != nil ? "Saved in MagHop on this device." : voiceTrimNotice ?? "Saved privately in MagHop on this device. Exported copies are stored separately.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
            if let video {
                MagHopPrimaryButton(title: LocalizedStringKey(VideoText.saveAction)) {
                    videoExport = VideoExportRequest(message: message, attachment: video, action: .choose)
                }
                .padding(.top, 8)
                Button("Remove video…") { confirmsVideoRemoval = true }
                    .font(.body.weight(.semibold))
                    .foregroundStyle(MagHopTone.badText)
                    .frame(maxWidth: .infinity, minHeight: MagHopStyle.minimumTarget)
                    .buttonStyle(.plain)
            }
            // A message whose only copy is the video has Remove video… alone.
            if message.hasLocalAttachments, !isPending, video == nil || attachments.contains(where: { !$0.isVideo && !$0.isRemoved }) {
                Button("Remove attachments…") { confirmsRemoval = true }
                    .font(.body.weight(.semibold))
                    .foregroundStyle(MagHopTone.badText)
                    .frame(maxWidth: .infinity, minHeight: MagHopStyle.minimumTarget)
                    .buttonStyle(.plain)
                    .padding(.top, 8)
            }
        }
        .modifier(VoiceNoteExporter(model: model, request: $voiceExport))
        .modifier(VideoExporter(model: model, request: $videoExport))
        .alert(VideoText.removeTitle, isPresented: $confirmsVideoRemoval, presenting: video) { video in
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) {
                VideoPlaybackController.shared.stop(video.id)
                PhotoThumbnailCache.purge([video.id])
                model.removeVideo(video, of: message)
            }
        } message: { video in
            Text(VideoText.removeMessage(size: video.size))
        }
        .task {
            guard let video = message.video, let url = model.posterURL(video, of: message),
                  let decoded = await PhotoDecoder.decode(url, maxPixelSize: 240) else { return }
            poster = Image(decorative: decoded.image, scale: 1)
        }
        .task {
            // The opening silence of a received note is measured from its decoded audio.
            guard message.direction == .inbound, let audio = voiceNote else { return }
            VoiceNotePlayer.shared.prepareLevels(key: audio.id.uuidString) { model.attachmentData(audio, of: message) }
        }
        .alert("Remove attachments?", isPresented: $confirmsRemoval) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) {
                PhotoThumbnailCache.purge((message.attachments ?? []).map(\.id))
                model.removeAttachments(messageID: message.id, peer: message.peer)
            }
        } message: {
            Text("Free up \(AttachmentSizeText.amount(model.localAttachmentBytes(of: message))) on this device."
                + " The message and any exported copies will stay.")
        }
    }

    /// The video with its still picture, name, length and size.
    private func videoRow(_ video: StoredAttachment) -> some View {
        HStack(spacing: 12) {
            VideoTile(poster: poster)
            VStack(alignment: .leading, spacing: 2) {
                Text(FileNameText.isolated(video.name))
                    .font(.body.weight(.semibold))
                Text(VideoText.detail(duration: video.duration, size: video.size > 0 ? video.size : nil))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(video.name), \(VideoText.spokenSummary(duration: video.duration))"
            + (video.size > 0 ? ", \(AttachmentSizeText.item(video.size))" : ""))
    }

    /// The playable voice note of the message, if any.
    private var voiceNote: StoredAttachment? {
        (message.attachments ?? []).first {
            $0.kind == .audio && !$0.isRemoved && $0.usability == .ready && $0.audioMode == LXMFAudioMode.opusOgg
        }
    }

    /// The local note about an opening pause (RM-086): what was cut from our note before it
    /// was sent, or what playback skips in a received one while the setting is on. The
    /// details above keep the original duration and size.
    private var voiceTrimNotice: String? {
        guard let audio = voiceNote else { return nil }
        if message.direction == .outbound {
            return audio.trimmedLead.flatMap { $0 > 0 ? VoiceNoteText.sentTrimNotice($0) : nil }
        }
        guard VoiceNotePreferences.shared.skipsOpeningPause,
              let lead = VoiceNotePlayer.shared.leads[audio.id.uuidString], lead > 0 else { return nil }
        return VoiceNoteText.playbackSkipNotice(lead)
    }

    /// Save to Files or Share… under a voice note (`mvp-voice-availability-*`, Message info).
    private func exportButton(_ action: VoiceNoteExport.Action, attachment: StoredAttachment) -> some View {
        Button {
            voiceExport = VoiceNoteExportRequest(message: message, attachment: attachment, action: action)
        } label: {
            CardRow(systemImage: action.systemImage, title: action.title, titleTint: colors.accent)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(action.accessibilityTitle)
    }

    /// The size of an item; a voice note adds its length and extension: "12 KB · 0:06 · .ogg".
    private func detail(_ attachment: StoredAttachment) -> String? {
        // Not before a photo is prepared.
        guard attachment.size > 0 || !message.isAwaitingPreparation else { return nil }
        let size = AttachmentSizeText.item(attachment.size)
        guard attachment.kind == .audio else { return size }
        let length = attachment.duration.map { " · " + VoiceNoteText.clock($0) } ?? ""
        let fileExtension = VoiceNoteExport.fileExtension(mode: attachment.audioMode ?? LXMFAudioMode.custom)
        return "\(size)\(length) · .\(fileExtension)"
    }

    /// The symbol of an item.
    private func symbol(_ attachment: StoredAttachment) -> String {
        switch attachment.kind {
        case .image: return "photo"
        case .audio: return "mic"
        case .file: return FileAttachmentRow.symbol(for: attachment.name)
        }
    }
}

/// Presents what bubbles ask for: the photo viewer, File details, the Files list, Save and
/// Share….
struct AttachmentPresenter: ViewModifier {
    @Bindable var model: MessengerModel
    let messages: [StoredMessage]
    @Binding var request: (message: UUID, request: AttachmentRequest)?
    /// Returns VoiceOver focus to a message after a voice note export or File details.
    var restoreFocus: ((UUID) -> Void)?

    @State private var files: FilesPresentation?
    @State private var voiceExport: VoiceNoteExportRequest?
    @State private var export: AttachmentExportRequest?
    @State private var viewing: (message: StoredMessage, attachment: StoredAttachment)?
    @State private var playing: VideoPlayback?
    @State private var videoExport: VideoExportRequest?

    func body(content: Content) -> some View {
        content
            .videoPlayer($playing, model: model)
            .modifier(VideoExporter(model: model, request: $videoExport))
            // Photos are fitted to the whole window, measured once here (RM-084).
            .modifier(PhotoFitBoundsReader())
            .onChange(of: request?.message) { _, _ in handle() }
            #if DEBUG
            .task(id: messages.count) { await openFilesForScreenshot() }
            .task { await openVideoForScreenshot() }
            #endif
            .onAppear { openViewerForScreenshot() }
            .onChange(of: messages) { _, _ in openViewerForScreenshot() }
            .onChange(of: request?.request) { _, _ in handle() }
            .modifier(VoiceNoteExporter(model: model, request: $voiceExport, restoreFocus: restoreFocus))
            .modifier(AttachmentExporter(model: model, request: $export))
            .sheet(item: $files) { [files] in
                // VoiceOver returns to the message whose file was open.
                if let files { restoreFocus?(files.message.id) }
            } content: { files in
                FilesSheet(model: model, presentation: files)
            }
            #if os(iOS)
            .fullScreenCover(isPresented: Binding(get: { viewing != nil }, set: { if !$0 { viewing = nil } })) {
                if let viewing {
                    PhotoViewer(model: model, message: viewing.message, attachment: viewing.attachment)
                }
            }
            #else
            .sheet(isPresented: Binding(get: { viewing != nil }, set: { if !$0 { viewing = nil } })) {
                if let viewing {
                    PhotoViewer(model: model, message: viewing.message, attachment: viewing.attachment)
                }
            }
            #endif
    }

    /// Opens what was asked.
    private func handle() {
        guard let pending = request,
              let message = messages.first(where: { $0.id == pending.message }) else { return }
        request = nil
        switch pending.request {
        case .viewPhoto(let attachment):
            viewing = (message, attachment)
        case .viewVideo(let attachment):
            playing = VideoPlayback(attachment, of: message, model: model)
        case .chooseVideoExport(let attachment):
            videoExport = VideoExportRequest(message: message, attachment: attachment, action: .choose)
        case .saveVideo(let attachment):
            videoExport = VideoExportRequest(message: message, attachment: attachment, action: .files)
        case .shareVideo(let attachment):
            videoExport = VideoExportRequest(message: message, attachment: attachment, action: .share)
        case .preview(let attachment):
            files = FilesPresentation(message: message, attachment: attachment)
        case .chooseFile:
            files = FilesPresentation(message: message, attachment: nil)
        case .saveToFiles(let attachment):
            export = AttachmentExportRequest(message: message, attachment: attachment, action: .save)
        case .share(let attachment):
            export = AttachmentExportRequest(message: message, attachment: attachment, action: .share)
        case .exportVoiceNote(let attachment, let action):
            voiceExport = VoiceNoteExportRequest(message: message, attachment: attachment, action: action)
        }
    }

    #if DEBUG
    /// Plays the video, or opens the player or the ways to save it, once, for `--screen video-*`.
    private func openVideoForScreenshot() async {
        guard let screen = VideoScreenshot.requested, [.inline, .player, .save].contains(screen),
              let (message, video) = await VideoScreenshot.video(in: model) else { return }
        try? await Task.sleep(for: .seconds(1))
        guard !Task.isCancelled, VideoScreenshot.requested == screen else { return }
        VideoScreenshot.requested = nil
        switch screen {
        case .player: playing = VideoPlayback(video, of: message, model: model)
        case .save: videoExport = VideoExportRequest(message: message, attachment: video, action: .choose)
        default:
            guard let playback = VideoPlayback(video, of: message, model: model) else { return }
            VideoPlaybackController.shared.load(playback, on: .inline)
            VideoPlaybackController.shared.play()
        }
    }

    /// Opens File details or the Files list once, for `--screen file-*` and `files-*`: only from
    /// a conversation that is still on screen after a second.
    private func openFilesForScreenshot() async {
        guard FileScreenshot.requested != nil else { return }
        try? await Task.sleep(for: .seconds(1))
        guard !Task.isCancelled, let sheet = FileScreenshot.takeSheet(messages) else { return }
        files = sheet
    }
    #endif

    /// Opens the viewer over the latest photo once, for `--screen photo-viewer`.
    private func openViewerForScreenshot() {
        guard PhotoViewerScreenshot.isRequested else { return }
        for message in messages.reversed() {
            guard let photo = message.attachments?.first(where: { $0.kind == .image && !$0.isRemoved && $0.usability == .ready }) else {
                continue
            }
            PhotoViewerScreenshot.isRequested = false
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                viewing = (message, photo)
            }
            return
        }
    }
}

/// Whether the photo viewer opens over the latest photo of the open chat at launch
/// (`--screen photo-viewer`, mock engine, debug screenshots).
@MainActor
enum PhotoViewerScreenshot {
    /// Set at launch; cleared once the viewer opened.
    static var isRequested = false
}

#if os(iOS)
/// Saves a photo or a video to the library with add-only access. The Mac saves to files.
enum PhotoLibrarySaver {
    /// How saving a video ended.
    enum VideoResult {
        /// It is in the library.
        case saved
        /// The person does not allow adding to the library.
        case denied
        /// The library did not take it.
        case failed
    }

    /// Asks for add-only access when needed and saves the file unchanged, with its name.
    static func saveVideo(_ url: URL, name: String) async -> VideoResult {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return .denied }
        // The library tells the format from the extension, which the stored file does not have.
        let safeName = AttachmentExport.fileName(name)
        guard let copy = try? PickedVideo(copying: url, name: safeName) else { return .failed }
        defer { copy.discard() }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = safeName
                PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: copy.url, options: options)
            }
            return .saved
        } catch {
            return .failed
        }
    }

    /// Asks for add-only access when needed and saves. Returns whether it was saved.
    static func save(_ data: Data) async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return false }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
            }
            return true
        } catch {
            return false
        }
    }
}
#endif
