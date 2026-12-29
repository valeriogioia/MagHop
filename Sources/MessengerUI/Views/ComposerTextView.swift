// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(iOS)
import MessengerCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The composer's "Message" field on iOS: a text view that looks and behaves like the vertical
/// `TextField` it replaces (body text with Dynamic Type, the "Message" placeholder, growing up
/// to `maximumLines` lines and scrolling beyond, Return for a new line), and that also accepts
/// a pasted image. Paste is offered when the pasteboard holds an image (checked without reading
/// it); only an explicit Paste, from the edit menu or Command-V, reads the image and hands its
/// bytes to `pasteImage`. Text on the pasteboard next to an image stays there.
struct ComposerTextView: View {
    @Binding var text: String
    @Binding var isFocused: Bool
    /// The most lines shown before the field scrolls.
    let maximumLines: Int
    /// Receives the bytes of a pasted image; nil leaves Paste to text only.
    var pasteImage: ((Data) -> Void)?
    /// Receives a copy of a pasted video; nil leaves Paste to text and images.
    var pasteVideo: ComposerVideoPaste?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The text view with the placeholder behind it while the draft is empty.
    var body: some View {
        ComposerTextViewRepresentable(
            text: $text,
            isFocused: $isFocused,
            maximumLines: maximumLines,
            sizeCategory: UIContentSizeCategory(dynamicTypeSize),
            pasteImage: pasteImage,
            pasteVideo: pasteVideo
        )
        .background(alignment: .topLeading) {
            if text.isEmpty {
                Text("Message")
                    .font(.body)
                    .magHopSupportingText(otherwise: Color(uiColor: .placeholderText))
                    .lineLimit(1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// The UIKit text view behind `ComposerTextView`.
private struct ComposerTextViewRepresentable: UIViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    let maximumLines: Int
    /// The text size of the SwiftUI environment, so previews and launch overrides apply.
    let sizeCategory: UIContentSizeCategory
    var pasteImage: ((Data) -> Void)?
    var pasteVideo: ComposerVideoPaste?

    /// Creates the text view with the field's look: clear, no insets, body text.
    func makeUIView(context: Context) -> PasteAwareTextView {
        let view = PasteAwareTextView()
        view.delegate = context.coordinator
        view.backgroundColor = .clear
        view.textColor = .label
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.isScrollEnabled = false
        view.showsHorizontalScrollIndicator = false
        view.adjustsFontForContentSizeCategory = false
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.accessibilityLabel = "Message"
        return view
    }

    /// Brings the text, font, paste handler and focus in line with SwiftUI.
    func updateUIView(_ view: PasteAwareTextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        // The font changes only with the text size: no new font per keystroke.
        if coordinator.sizeCategory != sizeCategory || view.font == nil {
            coordinator.sizeCategory = sizeCategory
            view.font = UIFont.preferredFont(
                forTextStyle: .body,
                compatibleWith: UITraitCollection(preferredContentSizeCategory: sizeCategory)
            )
        }
        // An edit in the field already reached the binding: `lastText` matches and the text
        // view is left alone, so typing never writes the text back.
        if coordinator.lastText != text, view.text != text {
            // Only outside changes (send, Edit message, a restored draft) reach here, so the
            // caret moves to the end like in a text field.
            view.text = text
        }
        coordinator.lastText = text
        view.pasteImage = pasteImage
        view.pasteVideo = pasteVideo
        if isFocused, !view.isFirstResponder, view.window != nil {
            DispatchQueue.main.async { view.becomeFirstResponder() }
        } else if !isFocused, view.isFirstResponder {
            DispatchQueue.main.async { view.resignFirstResponder() }
        }
    }

    /// The height of the text at the proposed width: one line at least, `maximumLines` at
    /// most; beyond that the text view scrolls.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: PasteAwareTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let font = view.font ?? UIFont.preferredFont(forTextStyle: .body)
        let natural = view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        let maximum = context.coordinator.height(ofLines: maximumLines, font: font)
        let scrolls = natural > maximum + 0.5
        if view.isScrollEnabled != scrolls {
            view.isScrollEnabled = scrolls
        }
        return CGSize(width: width, height: min(max(natural, ceil(font.lineHeight)), maximum))
    }

    /// The delegate that reports edits and focus.
    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    /// Reports edits and focus changes of the text view to SwiftUI.
    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: ComposerTextViewRepresentable
        /// The text size of the font the text view has.
        var sizeCategory: UIContentSizeCategory?
        /// The text the field and the binding last agreed on.
        var lastText: String?
        /// The last result of `height(ofLines:font:)`.
        private var measured: (lines: Int, font: UIFont, height: CGFloat)?

        /// Creates the delegate.
        init(parent: ComposerTextViewRepresentable) {
            self.parent = parent
        }

        /// The height a text view gives `lines` lines of text. This is not `font.lineHeight` times
        /// `lines`: a text style has its own distance between lines, 22 pt for body text at the
        /// standard size, where the font's line height is 20.3 pt. Measured again only for another
        /// font or number of lines.
        func height(ofLines lines: Int, font: UIFont) -> CGFloat {
            if let measured, measured.lines == lines, measured.font == font { return measured.height }
            let sample = UITextView()
            sample.textContainerInset = .zero
            sample.textContainer.lineFragmentPadding = 0
            sample.isScrollEnabled = false
            sample.font = font
            sample.text = Array(repeating: "M", count: max(lines, 1)).joined(separator: "\n")
            let height = ceil(sample.sizeThatFits(CGSize(width: 1_000, height: CGFloat.greatestFiniteMagnitude)).height)
            measured = (lines, font, height)
            return height
        }

        /// The draft changed in the field.
        func textViewDidChange(_ textView: UITextView) {
            let text = textView.text ?? ""
            lastText = text
            if parent.text != text {
                parent.text = text
            }
            textView.invalidateIntrinsicContentSize()
        }

        /// The field became focused.
        func textViewDidBeginEditing(_ textView: UITextView) {
            if !parent.isFocused { parent.isFocused = true }
        }

        /// The field lost focus.
        func textViewDidEndEditing(_ textView: UITextView) {
            if parent.isFocused { parent.isFocused = false }
        }
    }
}

/// Receives a private copy of a pasted video, or nil when it could not be read.
typealias ComposerVideoPaste = @MainActor (PickedVideo?) -> Void

/// A text view whose Paste also accepts an image or a video.
final class PasteAwareTextView: UITextView {
    /// Receives the bytes of a pasted image; nil leaves Paste to text only.
    var pasteImage: ((Data) -> Void)?

    /// Receives a copy of a pasted video; nil leaves Paste to text and images.
    var pasteVideo: ComposerVideoPaste?

    /// The video types Paste accepts.
    private static let videoTypes = [UTType.mpeg4Movie, .quickTimeMovie, .appleProtectedMPEG4Video, .movie].map(\.identifier)

    /// Whether the pasteboard holds a video, from its types only.
    private var pasteboardHasVideo: Bool {
        pasteVideo != nil && UIPasteboard.general.contains(pasteboardTypes: Self.videoTypes)
    }

    /// Offers Paste when the pasteboard holds an image or a video. This only looks at the types,
    /// so this does not read the pasteboard or ask for access.
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(paste(_:)), isEditable, pasteboardHasVideo || (pasteImage != nil && UIPasteboard.general.hasImages) {
            return true
        }
        return super.canPerformAction(action, withSender: sender)
    }

    /// An explicit Paste: an image goes to `pasteImage` (any text beside it stays on the
    /// pasteboard); anything else is pasted as text.
    override func paste(_ sender: Any?) {
        if let pasteVideo, pasteboardHasVideo, let provider = UIPasteboard.general.itemProviders.first(where: {
            $0.hasItemConformingToTypeIdentifier(UTType.movie.identifier)
        }) {
            // As a file, never as bytes in memory. It is only readable inside this closure.
            _ = provider.loadFileRepresentation(forTypeIdentifier: UTType.movie.identifier) { url, _ in
                let picked = url.flatMap { try? PickedVideo(copying: $0) }
                Task { @MainActor in pasteVideo(picked) }
            }
            return
        }
        if let pasteImage, UIPasteboard.general.hasImages, let data = Self.imageData(in: .general) {
            pasteImage(data)
            return
        }
        super.paste(sender)
    }

    /// The bytes of the first image on `pasteboard`, in the preferred representation of its
    /// item, or a PNG of the pasteboard's image when no item offers image bytes.
    static func imageData(in pasteboard: UIPasteboard) -> Data? {
        for index in 0..<pasteboard.numberOfItems {
            let item = IndexSet(integer: index)
            guard let types = pasteboard.types(forItemSet: item)?.first,
                  let type = PastedImage.preferredType(among: types),
                  let data = pasteboard.data(forPasteboardType: type, inItemSet: item)?.first,
                  !data.isEmpty else { continue }
            return data
        }
        return pasteboard.image?.pngData()
    }
}
#endif
