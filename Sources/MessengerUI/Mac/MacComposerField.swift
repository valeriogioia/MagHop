// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import AppKit
import MessengerCore
import SwiftUI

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

    /// The line height of the 15 pt body text.
    private static let font = NSFont.systemFont(ofSize: 15)

    /// Makes the scroll view with the text view inside.
    func makeNSView(context: Context) -> NSScrollView {
        let textView = ComposerNSTextView()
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
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.placeholder = placeholder
        textView.setAccessibilityLabel("Message")
        let scrollView = NSScrollView()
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
        if textView.string != text, !textView.hasMarkedText() {
            textView.string = text
            textView.needsDisplay = true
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
    func sizeThatFits(_ proposal: ProposedViewSize, nsView scrollView: NSScrollView, context: Context) -> CGSize? {
        guard let textView = scrollView.documentView as? NSTextView,
              let layout = textView.layoutManager, let container = textView.textContainer else { return nil }
        let width = proposal.width ?? 300
        container.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        let lineHeight = layout.defaultLineHeight(for: Self.font)
        let used = max(layout.usedRect(for: container).height, lineHeight)
        let inset = textView.textContainerInset.height * 2
        let height = min(used, lineHeight * CGFloat(maximumLines)) + inset
        return CGSize(width: width, height: ceil(height))
    }

    /// Makes the delegate.
    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    /// Copies the text back to the draft and follows the focus.
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MacComposerField
        /// The focus state of the last update, to request the keyboard only on a change.
        var wasFocused = false

        /// Creates the delegate of `parent`.
        init(parent: MacComposerField) {
            self.parent = parent
        }

        /// Copies the edited text to the draft.
        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
            textView.invalidateIntrinsicContentSize()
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

/// The text view of the composer: a placeholder, and image paste into the attachment review.
final class ComposerNSTextView: NSTextView {
    /// Sends the draft.
    var onSend: (() -> Void)?
    /// Receives a pasted image.
    var onPasteImage: ((Data) -> Void)?
    /// The text drawn while empty.
    var placeholder = ""

    /// Pastes an image as an attachment when the pasteboard holds one and no text; else text.
    override func paste(_ sender: Any?) {
        let pasteboard = NSPasteboard.general
        if let onPasteImage, pasteboard.string(forType: .string) == nil, let data = Self.imageData(in: pasteboard) {
            onPasteImage(data)
            return
        }
        pasteAsPlainText(sender)
    }

    /// The bytes of the image on the pasteboard in its preferred representation, as it is, so
    /// that a photo keeps its metadata; else a PNG of it.
    static func imageData(in pasteboard: NSPasteboard) -> Data? {
        if let type = PastedImage.preferredType(among: pasteboard.types?.map(\.rawValue) ?? []),
           let data = pasteboard.data(forType: NSPasteboard.PasteboardType(type)), !data.isEmpty {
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
