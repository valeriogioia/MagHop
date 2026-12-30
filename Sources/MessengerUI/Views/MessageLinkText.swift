// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// The text of a message bubble with its web addresses, email addresses and phone numbers
/// tappable (`MessageLinks`). Links keep the bubble's text style, underlined, in a color that
/// reads on the bubble: the bubble's own text color in our bubbles, the accent in received
/// ones, in Pop and Glass, Light and Dark. A tap opens Safari or the system handler; a long
/// press keeps the message menu (Copy, Report message, …), as SwiftUI text links have no
/// preview of their own. A received message whose signature is invalid gets no links. Complete LXMF
/// addresses have monospaced digits and break as `ProseWithAddresses` says.
struct MessageLinkText: View {
    let message: StoredMessage

    @Environment(\.conversationColors) private var colors
    /// The message opened from Chats search, whose matching words are highlighted.
    @Environment(\.searchMatchHighlight) private var searchMatch

    /// The text, with links where it has any, and the matching words of a search result on
    /// the search highlight.
    var body: some View {
        let outgoing = message.direction == .outbound
        words
            .tint(outgoing ? colors.outgoingText : colors.accent)
            .environment(\.openURL, OpenURLAction { url in
                // Checked again at the tap: only http, https, mailto and tel ever open.
                MessageLinks.isAllowed(url) ? .systemAction : .discarded
            })
    }

    /// The content, with the words of the search result highlighted when this message is it.
    @ViewBuilder
    private var words: some View {
        let content = Self.prepared(for: message)
        let isMatch = searchMatch?.messageID == message.id
        if let lines = content.lines {
            AddressLinesText(lines: isMatch ? AddressLines(marked: marking(lines.whole)) : lines)
        } else {
            Text(isMatch ? marking(content.value) : content.value)
        }
    }

    /// `content` with the words searched highlighted.
    private func marking(_ content: AttributedString) -> AttributedString {
        searchMatch.map { SearchHighlight.marking($0.query, in: content) } ?? content
    }

    /// The attributed text of `message`, with underlined links and monospaced addresses. The
    /// characters are those of the message.
    static func content(for message: StoredMessage) -> AttributedString {
        let content = prepared(for: message)
        return content.lines?.whole ?? content.value
    }

    /// The text of `message` ready to show, from a small cache so a scrolling chat doesn't scan the
    /// same text again. A received photo shows its text without an automatic file name label
    /// (`PhotoCaption`).
    private static func prepared(for message: StoredMessage) -> Box {
        let text = PhotoCaption.visibleBody(of: message)
        if message.direction != .outbound && message.signature == .invalid {
            return Box(AttributedString(text))
        }
        let key = text as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        var attributed = MessageLinks.attributed(text)
        for run in attributed.runs where run.link != nil {
            attributed[run.range].underlineStyle = .single
        }
        let box = Box(attributed)
        cache.setObject(box, forKey: key)
        return box
    }

    /// A cached attributed text.
    private final class Box {
        let value: AttributedString
        /// The text with its addresses; nil without any.
        let lines: AddressLines?

        /// Prepares `value` for the cache.
        init(_ value: AttributedString) {
            self.value = value
            lines = AddressLines(value)
        }
    }

    /// The attributed texts of recently shown messages, keyed by the text.
    nonisolated(unsafe) private static let cache: NSCache<NSString, Box> = {
        let cache = NSCache<NSString, Box>()
        cache.countLimit = 500
        return cache
    }()
}

/// The message opened from a Chats search result and the words searched, so its bubble
/// highlights them.
struct SearchMatchHighlight: Equatable {
    let messageID: UUID
    let query: String
}

extension EnvironmentValues {
    /// The message opened from Chats search, if any (`MessageLinkText` highlights its words).
    @Entry var searchMatchHighlight: SearchMatchHighlight? = nil
}
