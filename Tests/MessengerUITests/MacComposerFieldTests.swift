// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import AppKit
@testable import MessengerUI
import SwiftUI
import Testing

/// The size of the Mac message field: finding it must not resize the text view on screen, which
/// asked SwiftUI for one more layout pass each time, until AppKit stopped the app.
@MainActor
@Suite(.serialized)
struct MacComposerFieldTests {
    /// The height of the composer on screen.
    @MainActor
    private final class Measure {
        var height: CGFloat = 0
    }

    /// The composer at the bottom of a conversation.
    private struct Host: View {
        let draft: ComposerDraft
        let measure: Measure
        @FocusState private var focused: Bool

        /// The conversation's space above the composer.
        var body: some View {
            VStack(spacing: 0) {
                Color.white
                ComposerBar(composerDraft: draft, limit: 2_000, focused: $focused, send: {}, attach: {}, record: {})
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { measure.height = $0 }
            }
            .environment(\.colorScheme, .light)
        }
    }

    /// The composer in a window, counting how often its text view is resized.
    @MainActor
    private final class Composer {
        let draft = ComposerDraft(text: "") { _ in }
        let measure = Measure()
        let host: NSHostingView<Host>
        let textView: ComposerNSTextView
        let scrollView: NSScrollView
        private(set) var resizes = 0
        private let window: NSWindow
        private var observer: (any NSObjectProtocol)?

        /// Opens an empty composer in a conversation of `width` points.
        init(width: CGFloat, scrollers: NSScroller.Style) async throws {
            host = NSHostingView(rootView: Host(draft: draft, measure: measure))
            window = NSWindow(
                contentRect: CGRect(x: 0, y: 0, width: width, height: 600), styleMask: .borderless, backing: .buffered, defer: false
            )
            window.isReleasedWhenClosed = false
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            textView = try #require(Self.textView(in: host))
            scrollView = try #require(textView.enclosingScrollView)
            scrollView.scrollerStyle = scrollers
            textView.postsFrameChangedNotifications = true
            observer = NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification, object: textView, queue: nil
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.resizes += 1 }
            }
        }

        /// Replaces the text as typing and pasting do, then lays the window out and draws the editor.
        /// Returns how often the text view was resized meanwhile.
        func replaceText(with text: String) -> Int {
            textView.selectAll(nil)
            return insert(text)
        }

        /// Inserts `text` at the insertion point, then lays out and draws as `replaceText(with:)`.
        func insert(_ text: String) -> Int {
            resizes = 0
            textView.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
            settle()
            return resizes
        }

        /// Lays the window out and draws the editor, twice: the second time nothing is left to do.
        func settle() {
            for _ in 1...2 {
                host.updateConstraintsForSubtreeIfNeeded()
                host.layoutSubtreeIfNeeded()
                if let bitmap = textView.bitmapImageRepForCachingDisplay(in: textView.visibleRect) {
                    textView.cacheDisplay(in: textView.visibleRect, to: bitmap)
                }
            }
        }

        /// Expects the insertion point at the end of the text, inside the visible part of the editor.
        func expectEndShows() throws {
            let layout = try #require(textView.layoutManager)
            let container = try #require(textView.textContainer)
            let end = (textView.string as NSString).length
            #expect(textView.selectedRange() == NSRange(location: end, length: 0))
            let glyphs = layout.glyphRange(forCharacterRange: NSRange(location: end - 1, length: 1), actualCharacterRange: nil)
            let last = layout.boundingRect(forGlyphRange: glyphs, in: container).offsetBy(dx: 0, dy: textView.textContainerInset.height)
            let visible = textView.visibleRect
            #expect(visible.height > 0 && visible.minY <= last.minY + 1 && visible.maxY >= last.maxY - 1, "\(last) in \(visible)")
        }

        /// Takes the composer down.
        func close() {
            if let observer { NotificationCenter.default.removeObserver(observer) }
            window.contentView = nil
        }

        /// The composer's text view under `view`.
        private static func textView(in view: NSView) -> ComposerNSTextView? {
            (view as? ComposerNSTextView) ?? view.subviews.lazy.compactMap { textView(in: $0) }.first
        }
    }

    private static let words = String(repeating: "lorem ipsum dolor sit amet ", count: 400)
    private nonisolated static let styles = [NSScroller.Style.overlay, .legacy]
    private nonisolated static let widths: [CGFloat] = [482, 540, 930, 1_051]

    /// Long, short and broken texts one after the other: few resizes, a field as tall as the text
    /// up to five lines, and a text as wide as the room beside the scroller.
    @Test(arguments: styles, widths)
    func fieldFollowsTheText(scrollers: NSScroller.Style, width: CGFloat) async throws {
        let composer = try await Composer(width: width, scrollers: scrollers)
        defer { composer.close() }
        let line = NSLayoutManager().defaultLineHeight(for: .systemFont(ofSize: 15))
        let lines = String(String(repeating: "forty characters of text on this line..\n", count: 60).prefix(2_000))
        let texts = [300, 395, 490, 1_700, 2_000, 10_000, 40, 2_000, 5].map { String(Self.words.prefix($0)) }
            + (1...8).map { count in (1...count).map { "L\($0)" }.joined(separator: "\n") }
            + [lines, "short", String(repeating: "a", count: 2_000), ""]
        for text in texts {
            let resizes = composer.replaceText(with: text)
            let name = "\(text.prefix(12))… (\(text.count)) at \(width) pt"
            #expect(composer.draft.text == text)
            // At most 5 on macOS 27, for a text that starts to scroll beside an always-visible
            // scroller, with some room for other versions; measuring with the text view itself
            // took up to 39.
            #expect(resizes <= 12, "\(name): \(resizes) resizes")
            let document = composer.textView.frame.size
            #expect(document.width == composer.scrollView.contentSize.width, "\(name)")
            let expected = min(document.height, ceil(line * 5 + 8))
            #expect(abs(composer.scrollView.frame.height - expected) <= 1, "\(name): \(composer.scrollView.frame.height) for \(document.height)")
        }
    }

    /// A line break takes as much height as a line that wraps by itself: Send stays beside the text,
    /// without a row of its own below it.
    @Test(arguments: [2, 5, 8])
    func lineBreaksTakeNoExtraRow(lines: Int) async throws {
        let composer = try await Composer(width: 540, scrollers: .overlay)
        defer { composer.close() }
        let line = NSLayoutManager().defaultLineHeight(for: .systemFont(ofSize: 15))
        _ = composer.replaceText(with: "one line")
        let single = composer.measure.height
        #expect(single > 0)

        _ = composer.replaceText(with: (1...lines).map { "L\($0)" }.joined(separator: "\n"))
        let broken = composer.measure.height
        let document = composer.textView.frame.height
        // The same number of lines from words that wrap.
        _ = composer.replaceText(with: "")
        for word in Self.words.split(separator: " ") where composer.textView.frame.height < document - 1 {
            _ = composer.insert("\(word) ")
        }
        #expect(abs(composer.textView.frame.height - document) <= 1)
        #expect(!composer.textView.string.contains("\n"))
        #expect(abs(broken - composer.measure.height) <= 1, "\(broken) with line breaks, \(composer.measure.height) wrapped")
        // Five lines at most, then the text scrolls.
        #expect(broken <= single + line * CGFloat(min(lines, 5) - 1) + 1, "\(broken) for \(lines) lines, \(single) for one")

        // Without the line breaks the field is as low as before.
        _ = composer.replaceText(with: "one line")
        #expect(composer.measure.height == single)
    }

    /// The length ring puts the controls below the text, and the text view, its insertion point and
    /// the text stay as they are when it comes and goes.
    @Test
    func ringKeepsTheEditor() async throws {
        let composer = try await Composer(width: 540, scrollers: .overlay)
        defer { composer.close() }
        _ = composer.replaceText(with: "first\n" + String(Self.words.prefix(1_500)))
        let beside = composer.measure.height
        _ = composer.insert(String(repeating: "a", count: 200))
        #expect(composer.measure.height > beside + 20, "\(composer.measure.height) with the ring, \(beside) without")
        #expect(composer.textView.window != nil)
        try composer.expectEndShows()
        _ = composer.replaceText(with: "first\nsecond")
        #expect(composer.measure.height < beside)
        #expect(composer.textView.window != nil)
        try composer.expectEndShows()
    }

    /// A text of 10,000 characters can be scrolled to its last line, and the insertion point at its
    /// end shows after pasting and typing there.
    @Test(arguments: styles, widths)
    func endOfALongTextShows(scrollers: NSScroller.Style, width: CGFloat) async throws {
        let composer = try await Composer(width: width, scrollers: scrollers)
        defer { composer.close() }
        let text = String(Self.words.prefix(10_000))
        _ = composer.insert(text)
        try composer.expectEndShows()
        for character in "\nlast line" {
            _ = composer.insert(String(character))
        }
        try composer.expectEndShows()
        // As tall as the whole text, laid out on its own at the same width.
        let whole = ComposerTextMeasurement().height(
            of: composer.textView.string, font: .systemFont(ofSize: 15), width: composer.scrollView.contentSize.width
        )
        #expect(abs(composer.textView.frame.height - (whole + 8)) <= 1)
        #expect(whole > 1_000)
    }

    /// A composer with a long draft leaves its window and is released; its scroll view, kept a
    /// little longer, is laid out without the text view.
    @Test(arguments: styles)
    func releasedWithALongDraft(scrollers: NSScroller.Style) async throws {
        var composer: Composer? = try await Composer(width: 540, scrollers: scrollers)
        _ = composer?.insert(String(Self.words.prefix(2_000)))
        let scrollView = try #require(composer?.scrollView)
        weak let textView = composer?.textView
        #expect(scrollView.hasVerticalScroller)
        composer?.close()
        composer = nil
        scrollView.documentView = nil
        for _ in 1...100 where textView != nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(textView == nil, "the text view is released")
        scrollView.tile()
        #expect(!scrollView.hasVerticalScroller)
    }

    /// Typing from an empty field past five lines resizes the text view about once per line.
    @Test(arguments: styles, widths)
    func typingPastFiveLines(scrollers: NSScroller.Style, width: CGFloat) async throws {
        let composer = try await Composer(width: width, scrollers: scrollers)
        defer { composer.close() }
        var resizes = 0
        for character in Self.words.prefix(700) {
            resizes += composer.insert(String(character))
        }
        #expect(composer.textView.frame.height > composer.scrollView.frame.height)
        #expect(resizes < 80, "\(resizes) resizes for 700 characters")
    }

    /// Setting the text through accessibility, undoing it, and a draft set by the app (Edit
    /// message, a send that clears it) settle the same way.
    @Test(arguments: styles)
    func accessibilityUndoAndDraft(scrollers: NSScroller.Style) async throws {
        let composer = try await Composer(width: 1_051, scrollers: scrollers)
        defer { composer.close() }
        let long = String(Self.words.prefix(2_000))
        composer.textView.setAccessibilitySelectedText(long)
        composer.settle()
        #expect(composer.draft.text == long)
        let full = composer.scrollView.frame.height
        let undo = try #require(composer.textView.undoManager)
        undo.undo()
        composer.settle()
        #expect(composer.draft.text.isEmpty)
        undo.redo()
        composer.settle()
        #expect(composer.draft.text == long)
        #expect(composer.scrollView.frame.height == full)
        composer.draft.text = ""
        try await Task.sleep(for: .milliseconds(50))
        composer.settle()
        #expect(composer.textView.string.isEmpty)
        #expect(composer.scrollView.frame.height < full / 2)
        #expect(composer.textView.textLayoutManager == nil)
    }
}
#endif
