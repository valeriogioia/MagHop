// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
@testable import MessengerUI
import SwiftUI
import Testing

/// The heights of the touch message menu, which must hold at the largest text sizes.
@Suite("Message menu layout")
@MainActor
struct MessageMenuLayoutTests {
    /// Menu items with the given titles; the second one starts a group when `grouped`.
    private func items(_ titles: [String], grouped: Bool = false) -> [MessageMenuItem] {
        titles.enumerated().map { MessageMenuItem(title: $1, systemImage: "flag", startsGroup: grouped && $0 == 1) {} }
    }

    /// The size `view` takes when `proposal` is offered.
    private func size(_ view: some View, proposal: ProposedViewSize = .unspecified) -> CGSize {
        let renderer = ImageRenderer(content: view)
        renderer.proposedSize = proposal
        var result = CGSize.zero
        renderer.render { size, _ in result = size }
        return result
    }

    /// The menu with `titles` in a large font, as at the accessibility sizes.
    private func menu(_ titles: [String], width: CGFloat?, grouped: Bool = false) -> some View {
        MessageMenuActions(items: items(titles, grouped: grouped), width: width, dismiss: {}).font(.system(size: 53))
    }

    @Test("A wrapped label makes its own row taller, with 8 pt above and below")
    func wrappedRows() {
        let one = size(menu(["Reply"], width: 340)).height
        let label = size(Text("Message info").font(.system(size: 53)).fixedSize(horizontal: false, vertical: true)
            .frame(width: 240)).height
        let wrapped = size(menu(["Message info"], width: 340)).height
        #expect(one > MessageMenuFit.minimumRow)
        #expect(wrapped > one * 1.6)
        #expect(abs(wrapped - label - 16) < 1)
    }

    @Test("The stack is as tall as its rows and separators together")
    func wholeStack() {
        let titles = ["Reply", "Message info", "Report message"]
        let rows = titles.reduce(0) { $0 + size(menu([$1], width: 340)).height }
        let stack = size(menu(titles, width: 340)).height
        #expect(stack > rows && stack <= rows + 4)
        // A wide gap between groups counts too.
        let grouped = size(menu(titles, width: 340, grouped: true)).height
        #expect(grouped > stack + 4)
    }

    @Test("A smaller offer never compresses the rows, and a short label keeps 46 pt")
    func neverCompressed() {
        let titles = ["Reply", "Message info", "Report message"]
        let natural = size(menu(titles, width: 340))
        #expect(size(menu(titles, width: 340), proposal: ProposedViewSize(width: 200, height: 100)) == natural)
        let small = size(MessageMenuActions(items: items(["Reply"]), dismiss: {}))
        #expect(small == CGSize(width: 230, height: 46))
        // Labels wider than 300 pt wrap there, at any text size.
        let long = size(MessageMenuActions(items: items([String(repeating: "Very long action ", count: 5)]), dismiss: {}))
        #expect(long.width == 300 && long.height > 46)
    }

    @Test("Only the actions scroll, in the height the bar and the preview leave")
    func fit() {
        let tall = MessageMenuFit(height: 780, bar: 124, preview: 115, actions: 640)
        #expect(tall.showsPreview)
        #expect(tall.scrollHeight == 509)
        #expect(MessageMenuFit(height: 780, bar: 56, preview: 90, actions: 240) == MessageMenuFit(height: 780, bar: 56, preview: 90, actions: 241))
        #expect(MessageMenuFit(height: 780, bar: 56, preview: 90, actions: 240).scrollHeight == nil)
        // Without a bar its gap is free too.
        #expect(MessageMenuFit(height: 400, bar: 0, preview: 100, actions: 600).scrollHeight == 276)
    }

    @Test("The preview makes room when fewer than two rows of actions would be left")
    func fitOnItsSide() {
        let side = MessageMenuFit(height: 340, bar: 124, preview: 115, actions: 640)
        #expect(!side.showsPreview && side.scrollHeight == 192)
        // One action that fits keeps the preview.
        #expect(MessageMenuFit(height: 330, bar: 124, preview: 115, actions: 46).showsPreview)
        // Never a negative height.
        #expect(MessageMenuFit(height: 0, bar: 124, preview: 115, actions: 640).scrollHeight == 46)
    }

    @Test("The quick bar has rows of four over the whole width")
    func quickBarRows() {
        let cells = GridRows(columns: 4, spacing: 4) {
            ForEach(0 ..< 7, id: \.self) { _ in Color.clear.frame(width: 44, height: 56) }
        }
        #expect(size(cells) == CGSize(width: 4 * 44 + 12, height: 116))
        #expect(size(cells, proposal: ProposedViewSize(width: 340, height: nil)) == CGSize(width: 340, height: 116))
        // Never narrower than its targets.
        #expect(size(cells, proposal: ProposedViewSize(width: 100, height: nil)).width == 188)
    }

    @Test("The menu stands at the side of its bubble, and inside the window")
    func side() {
        let pad = CGRect(x: 0, y: 24, width: 1376, height: 980)
        /// The offset for a bubble from `minX` to `maxX`.
        func offset(
            _ minX: CGFloat, _ maxX: CGFloat, in window: CGRect, width: CGFloat = 330, isTrailing: Bool = false,
            direction: LayoutDirection = .leftToRight
        ) -> CGFloat {
            MessageMenuSide.offset(
                bubble: CGRect(x: minX, y: 300, width: maxX - minX, height: 60), window: window, width: width,
                isTrailing: isTrailing, direction: direction
            )
        }
        // iPhone: the bubble is at the margin already, on both sides.
        let phone = CGRect(x: 0, y: 59, width: 402, height: 780)
        #expect(offset(16, 200, in: phone) == 0 && offset(250, 386, in: phone, isTrailing: true) == 0)
        // iPad: the chat is a column beside the list of chats.
        #expect(offset(489.5, 729.5, in: pad) == 473.5, "the left sides are the same")
        #expect(offset(969.5, 1209.5, in: pad, isTrailing: true) == -150.5, "the right sides are the same")
        // The first layout does not know the width yet: the place is the same, so the menu does not move as it appears.
        #expect(offset(489.5, 729.5, in: pad, width: 0) == 473.5 && offset(969.5, 1209.5, in: pad, width: 0, isTrailing: true) == -150.5)
        // Right to left: ours are at the left side, and an offset goes from right to left.
        #expect(offset(166.5, 414, in: pad, isTrailing: true, direction: .rightToLeft) == -150.5)
        #expect(offset(646.5, 886.5, in: pad, direction: .rightToLeft) == 473.5)
        // A window that does not start at the edge of the screen.
        #expect(offset(620, 800, in: pad.offsetBy(dx: 130, dy: 0)) == 474)
        // A menu wider than the room beside its bubble stays inside the window.
        let narrow = CGRect(x: 0, y: 0, width: 400, height: 800)
        #expect(offset(100, 180, in: narrow) == 38 && offset(220, 300, in: narrow, isTrailing: true) == -38)
        #expect(offset(100, 180, in: narrow, width: 390) == 0)
        // Not measured.
        #expect(MessageMenuSide.offset(bubble: .zero, window: pad, width: 330, isTrailing: true, direction: .leftToRight) == 0)
    }

    @Test("The lifted preview draws a message of files only, and never a player or a removed file")
    func liftedFiles() {
        func attachment(_ name: String, kind: AttachmentKind = .file, isRemoved: Bool = false) -> StoredAttachment {
            StoredAttachment(id: UUID(), kind: kind, name: name, size: 1_000, isRemoved: isRemoved)
        }
        func files(_ attachments: [StoredAttachment]) -> [String] {
            LiftedFilesPreview.files(of: attachments).map(\.name)
        }
        #expect(files([attachment("a.pdf"), attachment("b.gpx")]) == ["a.pdf", "b.gpx"])
        #expect(files([attachment("a.pdf"), attachment("p.jpg", kind: .image)]).isEmpty)
        #expect(files([attachment("a.pdf", isRemoved: true)]).isEmpty)
        #expect(files([attachment("song.mp3")]).isEmpty)
        #expect(files([]).isEmpty)
        // A video has its own screens, and one that is still to be checked hides its name.
        for state in [StoredVideoState.unchecked, .playable, .unsupported] {
            #expect(files([StoredAttachment(kind: .file, name: "clip.mov", size: 1_000, video: state)]).isEmpty)
        }
        #expect(LiftedFilesPreview.size(of: [attachment("a.pdf"), attachment("b.gpx")]) == AttachmentSizeText.item(2_000))
    }
}
