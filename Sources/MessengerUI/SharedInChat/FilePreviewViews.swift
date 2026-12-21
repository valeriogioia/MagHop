// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import PDFKit
import SwiftUI

// The file preview rule (`mvp-shared-files-*` boards, design/README.md "Shared in chat"), the
// same in Shared in chat and in the conversation: TXT as plain text, PDF locally, playable audio
// on an explicit tap, and metadata only for every other file.

/// The file type mark of a named file (`sc-doc`): a page with the extension on a colored label.
struct FileTypeBadge: View {
    let name: String

    /// The page and its label.
    var body: some View {
        let label = Self.label(for: name)
        ZStack(alignment: .bottomLeading) {
            Image(systemName: "doc.fill")
                .font(.system(size: 34))
                .foregroundStyle(Self.tint(for: label).opacity(0.16))
                .frame(width: 40, height: 44)
            Text(verbatim: label)
                .font(.system(size: 9, weight: .heavy))
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, 3)
                .padding(.vertical, 1.5)
                .background(Self.tint(for: label), in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                .offset(y: -6)
        }
        .frame(width: 40, height: 44)
        .accessibilityHidden(true)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    /// The extension in capitals, up to four letters; "FILE" without one.
    static func label(for name: String) -> String {
        let ext = (name as NSString).pathExtension.uppercased()
        guard !ext.isEmpty, ext.count <= 4, ext.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return "FILE" }
        return ext
    }

    /// The label's color by kind of file.
    static func tint(for label: String) -> Color {
        switch label {
        case "PDF": return Color(red: 0.82, green: 0.20, blue: 0.20)
        case "TXT", "MD", "RTF": return Color(red: 0.13, green: 0.36, blue: 0.80)
        case "GPX", "KML", "GEOJ": return Color(red: 0.05, green: 0.52, blue: 0.36)
        case "M4A", "MP3", "WAV", "AAC", "AIFF", "AIF", "CAF", "OGG", "OPUS", "FLAC": return Color(red: 0.49, green: 0.29, blue: 0.80)
        case "ZIP", "GZ", "TAR", "7Z": return Color(red: 0.55, green: 0.38, blue: 0.13)
        default: return Color.gray
        }
    }
}

/// The name and size of a file under its type mark (`sc-doc-head`).
struct FileHeader: View {
    let attachment: StoredAttachment

    /// The mark, the name and the size.
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            FileTypeBadge(name: attachment.name)
            VStack(alignment: .leading, spacing: 2) {
                Text(attachment.name)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                Text(AttachmentSizeText.item(attachment.size))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The preview of one named file, decided from its complete local copy
/// (`SharedFilePreview.decide`) off the main actor: plain text, a local PDF, the audio player
/// after the structural check, the metadata only, or File unavailable for a missing copy.
/// Leaving the preview stops its audio.
struct FilePreviewContent: View {
    let model: MessengerModel
    let message: StoredMessage
    let attachment: StoredAttachment

    @State private var preview: SharedFilePreview?
    @State private var document: PDFDocument?
    @State private var pdfFailed = false
    private var verdicts: AudioFileVerdicts { .shared }

    /// The decided preview.
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Short content sits in the middle of the stage, as on the boards.
            Spacer(minLength: 0)
            switch preview {
            case nil:
                ProgressView()
                    .frame(maxWidth: .infinity)
            case .text(let text)?:
                FileHeader(attachment: attachment)
                PlainTextCard(text: text)
                    .layoutPriority(1)
            case .pdf?:
                if let document, !pdfFailed {
                    FileHeader(attachment: attachment)
                    PDFDocumentView(document: document)
                        .frame(maxHeight: .infinity)
                        .layoutPriority(1)
                        .clipShape(RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous)
                                .strokeBorder(MagHopThemedStyle.groupStroke, lineWidth: 1)
                        }
                        .accessibilityLabel("PDF, \(attachment.name), \(document.pageCount) \(document.pageCount == 1 ? "page" : "pages")")
                } else {
                    detailsCard
                }
            case .audio?:
                audio
            case .details?:
                detailsCard
            case .unavailable?:
                FileHeader(attachment: attachment)
                EmptyStateView(
                    systemImage: "exclamationmark.triangle", title: "File unavailable",
                    message: "This file is no longer on this device. Ask the sender to share it again."
                )
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 17)
        .padding(.top, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .task(id: attachment.id) { await decide() }
        .onDisappear {
            VoiceNotePlayer.shared.stop(key: AudioFileBubbleContent.key(for: attachment))
        }
    }

    /// Reads the complete local copy off the main actor and decides the preview.
    private func decide() async {
        let url = model.attachmentURL(attachment, of: message)
        let record = attachment
        let decided = await Task.detached(priority: .userInitiated) {
            SharedFilePreview.decide(record, data: url.flatMap { try? Data(contentsOf: $0, options: .mappedIfSafe) })
        }.value
        guard !Task.isCancelled else { return }
        if case .pdf(let data) = decided {
            // PDFKit must open it, unlocked and with pages, before it is shown.
            if let opened = PDFDocument(data: data), !opened.isLocked, opened.pageCount > 0 {
                document = opened
            } else {
                pdfFailed = true
            }
        }
        if case .audio = decided {
            verdicts.check(attachment, url: url)
        }
        preview = decided
    }

    /// The audio player once the structural check passed; metadata when it failed.
    @ViewBuilder
    private var audio: some View {
        switch verdicts.verdicts[attachment.id] {
        case .playable?:
            RowGroup {
                AudioFileBubbleContent(
                    attachment: attachment, isOutgoing: false, url: model.attachmentURL(attachment, of: message),
                    data: { model.attachmentData(attachment, of: message) }, saveToFiles: { AttachmentSaving.save(attachment, of: message, model: model) }, openFile: {}
                )
                .padding(6)
            }
        case .rejected?:
            detailsCard
        case nil:
            FileHeader(attachment: attachment)
            ProgressView()
                .frame(maxWidth: .infinity)
        }
    }

    /// The name, the size and "No preview for this file type." (GPX, ZIP and any other file).
    private var detailsCard: some View {
        RowGroup {
            VStack(alignment: .leading, spacing: 12) {
                FileHeader(attachment: attachment)
                Divider()
                Text("No preview for this file type.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
        }
    }
}

/// A text file as plain text on a card, in chunks so a long file scrolls smoothly. Nothing in
/// it is interpreted: no links, no formatting.
struct PlainTextCard: View {
    let text: String

    /// The scrolling card.
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(Self.chunks(of: text).enumerated()), id: \.offset) { _, chunk in
                    Text(verbatim: chunk)
                        .font(.body)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .textSelection(.enabled)
            .padding(20)
        }
        .background(MagHopSurface.group, in: RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous)
                .strokeBorder(MagHopThemedStyle.groupStroke, lineWidth: 1)
        }
        .fixedSize(horizontal: false, vertical: text.count < 2000)
    }

    /// `text` in pieces of about 4,000 characters, cut after a line break where possible.
    static func chunks(of text: String, size: Int = 4000) -> [String] {
        guard text.count > size else { return [text] }
        var result: [String] = []
        var rest = Substring(text)
        while !rest.isEmpty {
            var end = rest.index(rest.startIndex, offsetBy: size, limitedBy: rest.endIndex) ?? rest.endIndex
            if end != rest.endIndex, let newline = rest[..<end].lastIndex(of: "\n") {
                end = rest.index(after: newline)
            }
            result.append(String(rest[..<end]))
            rest = rest[end...]
        }
        return result
    }
}

#if canImport(UIKit)
/// A PDF shown locally with PDFKit. Links inside it never open.
struct PDFDocumentView: UIViewRepresentable {
    let document: PDFDocument

    /// The coordinator that swallows link taps.
    func makeCoordinator() -> PDFLinkBlocker {
        PDFLinkBlocker()
    }

    /// A continuous, auto-scaled page view.
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.backgroundColor = .clear
        view.delegate = context.coordinator
        view.document = document
        return view
    }

    /// Shows a new document.
    func updateUIView(_ view: PDFView, context: Context) {
        if view.document !== document { view.document = document }
    }
}
#else
/// A PDF shown locally with PDFKit. Links inside it never open.
struct PDFDocumentView: NSViewRepresentable {
    let document: PDFDocument

    /// The coordinator that swallows link clicks.
    func makeCoordinator() -> PDFLinkBlocker {
        PDFLinkBlocker()
    }

    /// A continuous, auto-scaled page view.
    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.delegate = context.coordinator
        view.document = document
        return view
    }

    /// Shows a new document.
    func updateNSView(_ view: PDFView, context: Context) {
        if view.document !== document { view.document = document }
    }
}
#endif

/// Keeps links inside a received PDF from opening anything.
final class PDFLinkBlocker: NSObject, PDFViewDelegate {
    /// Ignores the click on a link.
    func pdfViewWillClick(onLink sender: PDFView, with url: URL) {}
}

/// File details over the conversation, for a file tapped in a bubble: the same preview rule as
/// Shared in chat, with Done. The bubble's save and share actions stay where they were.
struct ChatFilePreviewSheet: View {
    let model: MessengerModel
    let message: StoredMessage
    let attachment: StoredAttachment
    @Environment(\.dismiss) private var dismiss

    /// The preview in its own navigation bar.
    var body: some View {
        NavigationStack {
            FilePreviewContent(model: model, message: message, attachment: attachment)
                .background(MagHopSurface.background.ignoresSafeArea())
                .navigationTitle("File details")
                .navigationSubtitle(subtitle)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }

    /// "You · Dec 17 · 08:56" or the contact's name.
    private var subtitle: String {
        let sender = message.direction == .outbound ? "You" : model.titleName(message.peer)
        return sender + " · " + SharedText.day(message.date) + " · " + SharedText.time(message.date)
    }
}
