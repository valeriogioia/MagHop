// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import CoreGraphics
@testable import MessengerUI
import Testing

/// The Mac conversation's column: up to 820 pt, with side margins of 4% of the width between
/// 18 and 38 pt (desktop.css `.mac-flow` and `.mac-compose`).
struct MacConversationColumnTests {
    /// The margins grow with the conversation and stop at both ends.
    @Test func margins() {
        let expected: [CGFloat: CGFloat] = [400: 18, 482: 19, 760: 30, 930: 37, 1_300: 38]
        for (width, margin) in expected {
            #expect(MacConversationColumn.margin(in: width) == margin, "\(width)")
        }
    }

    /// The content is centered, and stops growing with the column.
    @Test func contentIsCentered() {
        let expected: [(CGFloat, CGFloat, CGFloat)] = [(482, 19, 444), (760, 30, 700), (930, 92, 746), (1_300, 278, 744)]
        for (width, x, content) in expected {
            let result = MacConversationColumn.content(in: width)
            #expect(result.x == x, "\(width)")
            #expect(result.width == content, "\(width)")
            #expect(result.x * 2 + result.width == width, "\(width)")
        }
    }

    /// What stands above the message field starts at the field and ends with the column, but
    /// takes the whole column in a narrow conversation.
    @Test func insetAboveTheField() {
        let wide = MacConversationColumn.content(in: 760, leadingInset: 49)
        #expect(wide.x == 79)
        #expect(wide.x + wide.width == 730)
        #expect(MacConversationColumn.content(in: 490, leadingInset: 49).x == MacConversationColumn.content(in: 490).x)
    }

    /// No width makes the content negative.
    @Test func noRoom() {
        #expect(MacConversationColumn.content(in: 0).width == 0)
        #expect(MacConversationColumn.content(in: 20, leadingInset: 49).width == 0)
    }
}
#endif
