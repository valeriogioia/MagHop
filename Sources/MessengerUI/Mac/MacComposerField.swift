// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import AppKit
import MessengerCore
import SwiftUI
import UniformTypeIdentifiers

/// Receives the files of a paste that holds a video.
typealias ComposerVideoPaste = @MainActor ([URL]) -> Void

/// The Mac message editor (design/macos/README.md, Composer): an AppKit text view, so input
/// methods, the responder chain, undo and precise selection behave natively.
///
/// Return sends and Shift-Return inserts a line break; while an input method has marked text,
/// Return confirms it first and never sends. The editor grows upward to about five lines, then
/// scrolls inside. Pasting an image hands its bytes to the attachment review instead of the
/// text; the pasteboard is read only on an explicit paste, never to draw the composer.
struct MacComposerField: NSViewRepresentable {
    @Binding var text: String
    /// Whether the editor has keyboard focus.
    var focused: FocusState<Bool>.Binding
    /// The most lines before the editor scrolls.
    var maximumLines: Int
    /// The placeholder shown while empty.
    var placeholder = "Message"
    /// Sends the draft (Return).
    let send: () -> Void
    /// Receives the bytes of a pasted image; nil pastes text only.
    var pasteImage: ((Data) -> Void)?
    /// Receives the files of a paste that holds a video.
    var pasteVideo: ComposerVideoPaste?

    /// The line height of the 15 pt body text.
    private static let font = NSFont.systemFont(ofSize: 15)

    /// Makes the scroll view with the text view inside.
    func makeNSView(context: Context) -> NSScrollView {
        // The same text layout as `ComposerTextMeasurement`, so both agree on the height.
        let textView = ComposerNSTextView(usingTextLayoutManager: false)
        textView.delegate = context.coordinator
        textView.font = Self.font
        textView.isRichText = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.textContainerInset = NSSize(width: 0, height: 4)
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        // The text view is as tall as its text, however long, so that all of it can be scrolled to.
        textView.textContainer?.size.height = .greatestFiniteMagnitude
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.placeholder = placeholder
        textView.setAccessibilityLabel("Message")
        let scrollView = ComposerScrollView()
        scrollView.needsScroller = { [coordinator = context.coordinator, weak textView] width in
            // The window may lay out the scroll view once more while it is taken down.
            guard let textView else { return false }
            let measurement = coordinator.measurement
            return measurement.height(of: textView.string, font: Self.font, width: width)
                > measurement.lineHeight(of: Self.font) * CGFloat(coordinator.parent.maximumLines)
        }
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.documentView = textView
        return scrollView
    }

    /// Applies a changed draft (a send that cleared it, Edit message) and the focus request.
    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? ComposerNSTextView else { return }
        textView.onSend = send
        textView.onPasteImage = pasteImage
        textView.onPasteVideo = pasteVideo
        if textView.string != text, !textView.hasMarkedText() {
            textView.string = text
            textView.needsDisplay = true
            scrollView.tile()
        }
        // Focus is requested once, on the change to focused (audit 09): a later update must not
        // pull the keyboard back from Find or another field.
        let wantsFocus = focused.wrappedValue
        defer { context.coordinator.wasFocused = wantsFocus }
        if wantsFocus, !context.coordinator.wasFocused, let window = scrollView.window, window.firstResponder !== textView {
            DispatchQueue.main.async { window.makeFirstResponder(textView) }
        }
    }

    /// The height of the text, from one line up to `maximumLines`, at the proposed width.
    ///
    /// SwiftUI asks at several widths in one layout pass, so the text is measured apart from the
    /// text view. Laying out the text view itself here resizes it, which asks SwiftUI for another
    /// layout pass; AppKit stops the app when that repeats too often before a window is drawn.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView scrollView: NSScrollView, context: Context) -> CGSize? {
        guard let textView = scrollView.documentView as? NSTextView else { return nil }
        let width = proposal.width ?? 300
        let measurement = context.coordinator.measurement
        let height = min(
            measurement.height(of: textView.string, font: Self.font, width: width), measurement.lineHeight(of: Self.font) * CGFloat(maximumLines)
        )
        return CGSize(width: width, height: ceil(height + textView.textContainerInset.height * 2))
    }

    /// Makes the delegate.
    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    /// Copies the text back to the draft and follows the focus.
    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MacComposerField
        /// The focus state of the last update, to request the keyboard only on a change.
        var wasFocused = false
        /// Measures the text without touching the text view.
        let measurement = ComposerTextMeasurement()

        /// Creates the delegate of `parent`.
        init(parent: MacComposerField) {
            self.parent = parent
        }

        /// Copies the edited text to the draft.
        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
            textView.invalidateIntrinsicContentSize()
            textView.enclosingScrollView?.tile()
        }

        /// The editor gained focus.
        func textDidBeginEditing(_ notification: Notification) {
            wasFocused = true
            parent.focused.wrappedValue = true
        }

        /// The editor lost focus (Find, another field): the focus state follows, so it is not
        /// taken back.
        func textDidEndEditing(_ notification: Notification) {
            wasFocused = false
            if parent.focused.wrappedValue { parent.focused.wrappedValue = false }
        }

        /// Return sends unless Shift is held, which inserts a line break.
        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                textView.insertNewlineIgnoringFieldEditor(nil)
                return true
            }
            (textView as? ComposerNSTextView)?.onSend?()
            return true
        }
    }
}

/// Measures the composer's text with a layout of its own, never with the one on screen.
@MainActor
final class ComposerTextMeasurement {
    private let storage = NSTextStorage()
    private let layout = NSLayoutManager()
    private let container = NSTextContainer()

    /// Connects the text, its layout and the container, set up like the text view's.
    init() {
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
    }

    /// The height of a line of `font`.
    func lineHeight(of font: NSFont) -> CGFloat {
        layout.defaultLineHeight(for: font)
    }

    /// The height of the whole `text` at `width`, at least one line, without insets.
    func height(of text: String, font: NSFont, width: CGFloat) -> CGFloat {
        if storage.string != text {
            storage.setAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        }
        if container.size.width != width {
            container.size = NSSize(width: width, height: .greatestFiniteMagnitude)
        }
        layout.ensureLayout(for: container)
        return max(layout.usedRect(for: container).height, lineHeight(of: font))
    }
}

/// The scroll view of the composer: it has a scroller only for a text longer than the editor.
///
/// An always-visible scroller narrows the text. Deciding by the text's height at the full width
/// keeps a short text from staying narrow, and too tall, because of the scroller it no longer needs.
final class ComposerScrollView: NSScrollView {
    /// Whether the text needs a scroller in an editor of this full width.
    var needsScroller: ((CGFloat) -> Bool)?

    /// Shows or removes the scroller, then lays out the text beside it.
    override func tile() {
        if let needsScroller, bounds.width > 0 {
            let needed = needsScroller(bounds.width)
            if hasVerticalScroller != needed { hasVerticalScroller = needed }
        }
        super.tile()
    }
}

/// The text view of the composer: a placeholder, and image paste into the attachment review.
final class ComposerNSTextView: NSTextView {
    /// Sends the draft.
    var onSend: (() -> Void)?
    /// Receives a pasted image.
    var onPasteImage: ((Data) -> Void)?
    /// Receives the files of a paste that holds a video.
    var onPasteVideo: ComposerVideoPaste?
    /// The text drawn while empty.
    var placeholder = ""

    /// Pastes an image as an attachment when the pasteboard holds one and no text; else text.
    override func paste(_ sender: Any?) {
        let pasteboard = NSPasteboard.general
        if let onPasteVideo,
           let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           files.contains(where: { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .movie) == true }) {
            onPasteVideo(files)
            return
        }
        if let onPasteImage, pasteboard.string(forType: .string) == nil, let data = Self.imageData(in: pasteboard) {
            onPasteImage(data)
            return
        }
        pasteAsPlainText(sender)
    }

    /// The bytes of the image on the pasteboard as they are, so that a photo keeps its metadata:
    /// a copied image file first, whose other representations may be its icon, then the
    /// preferred representation; else a PNG of the image, for formats ImageIO does not read.
    static func imageData(in pasteboard: NSPasteboard) -> Data? {
        let imageFiles: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: [UTType.image.identifier],
        ]
        if let file = pasteboard.readObjects(forClasses: [NSURL.self], options: imageFiles)?.first as? URL,
           let data = try? Data(contentsOf: file), PastedImage.isReadable(data) {
            return data
        }
        if let type = PastedImage.preferredType(among: pasteboard.types?.map(\.rawValue) ?? []),
           let data = pasteboard.data(forType: NSPasteboard.PasteboardType(type)), PastedImage.isReadable(data) {
            return data
        }
        guard let image = NSImage(pasteboard: pasteboard), let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        return bitmap.representation(using: .png, properties: [:])
    }

    /// Draws the placeholder while the editor is empty.
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !placeholder.isEmpty else { return }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font ?? NSFont.systemFont(ofSize: 15),
            .foregroundColor: NSColor.placeholderTextColor,
        ]
        let origin = NSPoint(x: textContainerInset.width + (textContainer?.lineFragmentPadding ?? 0), y: textContainerInset.height)
        (placeholder as NSString).draw(at: origin, withAttributes: attributes)
    }

    /// Redraws the placeholder when the text changes.
    override func didChangeText() {
        super.didChangeText()
        needsDisplay = true
    }
}
#endif
