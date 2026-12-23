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

/// A temporary copy of an attachment for the share sheet or Save to Files. The
/// private copy never leaves the app; the temporary one is released on completion or
/// cancellation.
enum AttachmentExport {
    /// The folder of temporary copies.
    static var folder: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("AttachmentExports", isDirectory: true)
    }

    /// Writes a temporary copy named `name` and returns its URL.
    static func temporaryCopy(_ data: Data, name: String) -> URL? {
        let directory = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let url = directory.appendingPathComponent(LXMFAttachmentFields.safeFileName(name))
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    /// Removes one temporary copy and its folder.
    static func release(_ url: URL?) {
        guard let url else { return }
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    /// Removes every temporary copy (at launch and after a share).
    static func releaseAll() {
        try? FileManager.default.removeItem(at: folder)
    }
}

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
    /// Preview a file with the file preview rule (TXT, PDF, playable audio, else details).
    case preview(StoredAttachment)
    /// Save a copy with the Files exporter.
    case saveToFiles(StoredAttachment)
    /// Share a copy of a file with the share sheet.
    case share(StoredAttachment)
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
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.attachmentBubbleKind) private var kind

    var body: some View {
        let attachments = message.attachments ?? []
        let colors = ConversationColors(theme: theme, scheme: colorScheme)
        BubbleColumn(spacing: kind == .bundle ? 0 : 6) {
            if !attachments.isEmpty, attachments.allSatisfy(\.isRemoved) {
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
                                request(attachment.isRemoved ? .saveToFiles(attachment) : .preview(attachment))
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
        .layoutValue(key: BubbleColumnCentered.self, value: attachments.contains { $0.kind == .image && !$0.isRemoved })
    }

    /// The upright size of a photo the bubble can show; nil when it is damaged, removed or
    /// missing, and drawn as a file row instead.
    static func photoGeometry(_ attachment: StoredAttachment, of message: StoredMessage, model: MessengerModel) -> PhotoGeometry? {
        guard attachment.usability == .ready, !attachment.isRemoved else { return nil }
        return PhotoThumbnailCache.geometry(attachment) { model.attachmentURL(attachment, of: message) }
    }

    /// The whole photo, aspect-fit at its own size (RM-084); a damaged or missing one offers
    /// Save to Files instead.
    @ViewBuilder
    private func photo(_ attachment: StoredAttachment) -> some View {
        let url = model.attachmentURL(attachment, of: message)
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

/// One file of a bubble: the document symbol, the name and the size. A tap previews it.
struct FileAttachmentRow: View {
    let attachment: StoredAttachment
    let outgoing: Bool
    /// A note below the size, for example why it cannot be shown.
    var note: String?
    let open: () -> Void
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.attachmentBubbleKind) private var kind

    var body: some View {
        let colors = ConversationColors(theme: theme, scheme: colorScheme)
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
                    Text(attachment.name)
                        .font(kind == nil ? .body.weight(.semibold) : ConversationType.body)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(AttachmentSizeText.item(attachment.size))
                        .font(detail)
                        .opacity(0.8)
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
        .accessibilityLabel("File \(attachment.name), \(AttachmentSizeText.item(attachment.size))\(note.map { ". \($0)" } ?? "")")
        .accessibilityHint(note == nil ? "Opens a preview" : AttachmentSaveText.savesCopyHint)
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
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let attachments = message.attachments ?? []
        let total = message.encodedSize.map { " · \(AttachmentSizeText.amount($0)) total" } ?? ""
        VStack(alignment: .leading, spacing: 7) {
            SectionTitle(text: "Attachments\(total)")
            RowGroup {
                ForEach(Array(attachments.enumerated()), id: \.element.id) { index, attachment in
                    if index > 0 {
                        Divider().padding(.leading, 56)
                    }
                    CardRow(
                        systemImage: symbol(attachment),
                        title: attachment.kind == .audio ? "Voice note" : PhotoCaption.displayName(of: attachment, in: message),
                        subtitle: attachment.isRemoved
                            ? "\(AttachmentSizeText.item(attachment.size)) · Removed from this device"
                            : detail(attachment)
                    )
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
            Text(voiceTrimNotice ?? "Saved privately in MagHop on this device. Exported copies are stored separately.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
            if message.hasLocalAttachments {
                Button("Remove attachments…") { confirmsRemoval = true }
                    .font(.body.weight(.semibold))
                    .foregroundStyle(MagHopTone.badText)
                    .frame(maxWidth: .infinity, minHeight: MagHopStyle.minimumTarget)
                    .buttonStyle(.plain)
                    .padding(.top, 8)
            }
        }
        .modifier(VoiceNoteExporter(model: model, request: $voiceExport))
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
            CardRow(systemImage: action.systemImage, title: action.title, titleTint: ConversationColors(theme: theme, scheme: colorScheme).accent)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(action.accessibilityTitle)
    }

    /// The size of an item; a voice note adds its length and extension: "12 KB · 0:06 · .ogg".
    private func detail(_ attachment: StoredAttachment) -> String {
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

/// Presents what bubbles ask for: the photo viewer, the file preview, Save to Files, and Save to
/// Photos with add-only access. Confirms a save only when it succeeded.
struct AttachmentPresenter: ViewModifier {
    @Bindable var model: MessengerModel
    let messages: [StoredMessage]
    @Binding var request: (message: UUID, request: AttachmentRequest)?
    /// Returns VoiceOver focus to a message after a voice note export.
    var restoreFocus: ((UUID) -> Void)?

    @State private var filePreview: (message: StoredMessage, attachment: StoredAttachment)?
    @State private var shareURL: URL?
    @State private var voiceExport: VoiceNoteExportRequest?
    @State private var exportDocument: AttachmentDocument?
    @State private var exportName = ""
    @State private var viewing: (message: StoredMessage, attachment: StoredAttachment)?
    @State private var notice: String?

    func body(content: Content) -> some View {
        content
            // Photos are fitted to the whole window, measured once here (RM-084).
            .modifier(PhotoFitBoundsReader())
            .onChange(of: request?.message) { _, _ in handle() }
            .onAppear { openViewerForScreenshot() }
            .onChange(of: messages) { _, _ in openViewerForScreenshot() }
            .onChange(of: request?.request) { _, _ in handle() }
            .modifier(VoiceNoteExporter(model: model, request: $voiceExport, restoreFocus: restoreFocus))
            .sheet(isPresented: Binding(get: { filePreview != nil }, set: { if !$0 { filePreview = nil } })) {
                if let filePreview {
                    ChatFilePreviewSheet(model: model, message: filePreview.message, attachment: filePreview.attachment)
                }
            }
            #if os(iOS)
            .sheet(isPresented: Binding(get: { shareURL != nil }, set: { if !$0 { shareURL = nil } })) {
                if let shareURL {
                    ActivityShareSheet(file: shareURL) { _ in self.shareURL = nil }
                        .ignoresSafeArea()
                        .presentationDetents([.medium, .large])
                }
            }
            .onChange(of: shareURL) { old, new in
                if new == nil { AttachmentExport.release(old) }
            }
            #else
            .onDisappear { AttachmentExport.release(shareURL) }
            #endif
            .fileExporter(
                isPresented: Binding(get: { exportDocument != nil }, set: { if !$0 { exportDocument = nil } }),
                document: exportDocument,
                contentType: .data,
                defaultFilename: exportName
            ) { result in
                if case .success = result {
                    show(AttachmentSaveText.saved)
                }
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
            .overlay(alignment: .bottom) {
                if let notice {
                    Label(notice, systemImage: "checkmark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                        .background(Color.black.opacity(0.85), in: Capsule())
                        .padding(.bottom, 90)
                        .transition(.opacity)
                }
            }
    }

    /// Opens what was asked.
    private func handle() {
        guard let pending = request,
              let message = messages.first(where: { $0.id == pending.message }) else { return }
        request = nil
        switch pending.request {
        case .viewPhoto(let attachment):
            viewing = (message, attachment)
        case .preview(let attachment):
            // The complete local copy decides what renders; a missing one shows File unavailable.
            filePreview = (message, attachment)
        case .saveToFiles(let attachment):
            guard let data = model.attachmentData(attachment, of: message) else {
                show("This file isn’t available.")
                return
            }
            #if os(macOS)
            // Save…: the save panel, original bytes and name (audit 07).
            Task { @MainActor in
                let name = MacFileSaver.suggestedName(attachment.name, fallback: "File", fileExtension: attachment.format, date: message.date)
                switch await MacFileSaver.save(data, suggestedName: name) {
                case .saved: show(AttachmentSaveText.saved)
                case .failed: show("Couldn’t save the file.")
                case .cancelled: break
                }
            }
            #else
            exportName = attachment.name
            exportDocument = AttachmentDocument(data: data)
            #endif
        case .share(let attachment):
            guard let data = model.attachmentData(attachment, of: message) else {
                show("This file isn’t available.")
                return
            }
            #if os(macOS)
            // The share menu reads the copy after it closes; the previous one goes now.
            AttachmentExport.release(shareURL)
            shareURL = AttachmentExport.temporaryCopy(data, name: attachment.name)
            if let shareURL { MacFileSaver.share(shareURL) }
            #else
            shareURL = AttachmentExport.temporaryCopy(data, name: attachment.name)
            #endif
        case .exportVoiceNote(let attachment, let action):
            voiceExport = VoiceNoteExportRequest(message: message, attachment: attachment, action: action)
        }
    }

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

    /// Shows a short confirmation and announces it once.
    private func show(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
        withAnimation { notice = text }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            withAnimation { notice = nil }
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

/// Saves a photo to the library with add-only access.
enum PhotoLibrarySaver {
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
