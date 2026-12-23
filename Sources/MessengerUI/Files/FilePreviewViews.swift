// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import PDFKit
import SwiftUI

// The file preview rule (`mvp-shared-files-*` boards, design/README.md "Shared in chat"), the
// same in Shared in chat and in the conversation: TXT as plain text, PDF locally, playable audio
// on an explicit tap, and metadata only for every other file. HTML and SVG count as other files:
// they can hold scripts and links, so MagHop never renders them itself.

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

/// The name, the type and the size of a file beside its type mark (`sc-doc-head`).
struct FileHeader: View {
    let attachment: StoredAttachment
    /// The type found in the bytes; nil until they were read, and for a missing copy.
    let type: FileType?

    /// The mark, the name and "Plain text · 2 KB".
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            FileTypeBadge(name: attachment.name)
            VStack(alignment: .leading, spacing: 2) {
                Text(FileNameText.wrapping(attachment.name))
                    .accessibilityLabel(FileNameText.isolated(attachment.name))
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                Text(FileDetailsText.typeAndSize(type, size: attachment.size))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The checked inline preview of a file (`FileOpener.preview`): plain text, a local PDF or the
/// audio player after the structural check. Anything else, and a PDF or audio file that does not
/// open, shows `fallback`.
struct FileInlinePreview<Fallback: View>: View {
    let opener: FileOpener
    @ViewBuilder let fallback: () -> Fallback

    @ViewState private var document: PDFDocument?
    @ViewState private var pdfFailed = false
    private var verdicts: AudioFileVerdicts { .shared }

    /// The attachment.
    private var attachment: StoredAttachment { opener.attachment }

    /// The preview, or the fallback.
    var body: some View {
        content
            .task(id: opener.preview) { check() }
    }

    /// The preview by kind.
    @ViewBuilder
    private var content: some View {
        switch opener.preview {
        case .text(let text):
            PlainTextCard(text: text)
        case .pdf:
            if let document {
                PDFDocumentView(document: document)
                    .aspectRatio(Self.aspectRatio(of: document), contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous)
                            .strokeBorder(MagHopThemedStyle.groupStroke, lineWidth: 1)
                    }
                    .accessibilityLabel("PDF, \(FileNameText.isolated(attachment.name)), \(document.pageCount) \(document.pageCount == 1 ? "page" : "pages")")
            } else if pdfFailed {
                fallback()
            } else {
                progress
            }
        case .audio:
            switch verdicts.verdicts[attachment.id] {
            case .playable?:
                RowGroup {
                    AudioFileBubbleContent(
                        attachment: attachment, isOutgoing: false, url: opener.model.attachmentURL(attachment, of: opener.message),
                        data: { opener.model.attachmentData(attachment, of: opener.message) },
                        saveToFiles: { AttachmentSaving.save(attachment, of: opener.message, model: opener.model) },
                        showsNameLine: false, openFile: {}
                    )
                    .padding(6)
                }
            case .rejected?:
                fallback()
            case nil:
                progress
            }
        case .details, .unavailable:
            fallback()
        }
    }

    /// Shown while a PDF or an audio file is checked.
    private var progress: some View {
        ProgressView()
            .frame(maxWidth: .infinity)
    }

    /// Opens the PDF, or starts the structural check of the audio.
    private func check() {
        switch opener.preview {
        case .pdf(let data):
            // PDFKit must open it, unlocked and with pages, before it is shown.
            if let opened = PDFDocument(data: data), !opened.isLocked, opened.pageCount > 0 {
                document = opened
            } else {
                pdfFailed = true
            }
        case .audio:
            verdicts.check(attachment, url: opener.model.attachmentURL(attachment, of: opener.message))
        case .text, .details, .unavailable:
            break
        }
    }

    /// The width over the height of the first page, kept between a tall and a wide page: the
    /// page size comes from the file and can be anything.
    private static func aspectRatio(of document: PDFDocument) -> CGFloat {
        guard let page = document.page(at: 0) else { return 0.75 }
        let size = page.bounds(for: .cropBox).size
        let ratio = page.rotation % 180 == 0 ? size.width / size.height : size.height / size.width
        return ratio.isFinite ? min(max(ratio, 0.7), 1.6) : 0.75
    }
}

/// A text file as plain text on a card, in chunks so a long file scrolls smoothly with the
/// screen around it. Nothing in it is interpreted: no links, no formatting.
struct PlainTextCard: View {
    let text: String

    /// The card.
    var body: some View {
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
        .background(MagHopSurface.group, in: RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous)
                .strokeBorder(MagHopThemedStyle.groupStroke, lineWidth: 1)
        }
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
