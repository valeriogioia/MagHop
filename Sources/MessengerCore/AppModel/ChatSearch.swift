// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// One result of Search in chat (RM-088, `mvp-voice-transcript-search`): a message whose text
/// or saved voice transcript contains the words.
public struct ChatSearchMatch: Equatable, Identifiable, Sendable {
    /// Where the words were found.
    public enum Source: Equatable, Sendable {
        /// The visible text of the message.
        case text
        /// The saved transcript of its voice note, hidden or not.
        case transcript
    }

    /// The message.
    public let messageID: UUID
    /// Whether the message is ours.
    public let isOutgoing: Bool
    /// The message's time.
    public let date: Date
    /// Where the words were found.
    public let source: Source
    /// A few words around the match, with "…" where the text goes on.
    public let excerpt: String
    /// The matched words within `excerpt`, for the highlight.
    public let highlight: Range<String.Index>

    /// One result per message and source.
    public var id: String {
        "\(messageID.uuidString)-\(source == .text ? "text" : "transcript")"
    }
}

/// Search in chat: local, case- and diacritic-insensitive matching over one conversation's
/// visible message text and its saved voice transcripts. It reads only this identity's store
/// and never feeds Chats search, previews or notifications.
public enum ChatSearch {
    /// Words kept before the match in an excerpt.
    static let wordsBefore = 6
    /// Words kept after the match in an excerpt.
    static let wordsAfter = 7

    /// The matches of `query` in `messages`, newest first.
    ///
    /// - Parameters:
    ///   - query: The words typed; blank finds nothing.
    ///   - messages: The conversation, in any order.
    ///   - transcripts: The saved transcript of a message, hidden ones included.
    public static func matches(
        _ query: String, in messages: [StoredMessage], transcripts: (StoredMessage) -> VoiceTranscript?
    ) -> [ChatSearchMatch] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }
        var found: [ChatSearchMatch] = []
        for message in messages.sorted(by: { $0.orderingTime > $1.orderingTime }) {
            // An invalidly signed body is never searched, as in the chat list.
            if SignatureNotice(message) != .invalid, let excerpt = excerpt(of: message.visibleText, matching: needle) {
                found.append(ChatSearchMatch(
                    messageID: message.id, isOutgoing: message.direction == .outbound, date: message.date, source: .text,
                    excerpt: excerpt.text, highlight: excerpt.highlight
                ))
            }
            if let transcript = transcripts(message), let excerpt = excerpt(of: transcript.text, matching: needle) {
                found.append(ChatSearchMatch(
                    messageID: message.id, isOutgoing: message.direction == .outbound, date: message.date, source: .transcript,
                    excerpt: excerpt.text, highlight: excerpt.highlight
                ))
            }
        }
        return found
    }

    /// A short excerpt of `text` around the first match of `needle`: six words before and
    /// seven after, "…" where the text goes on, and the range of the match in it.
    public static func excerpt(of text: String, matching needle: String) -> (text: String, highlight: Range<String.Index>)? {
        guard !needle.isEmpty, let range = text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) else {
            return nil
        }
        let before = text[..<range.lowerBound]
        let after = text[range.upperBound...]
        let beforeWords = before.split(separator: " ", omittingEmptySubsequences: false)
        let afterWords = after.split(separator: " ", omittingEmptySubsequences: false)
        // The match may start inside a word: its first part stays with it.
        let keptBefore = beforeWords.suffix(wordsBefore + 1).joined(separator: " ")
        let keptAfter = afterWords.prefix(wordsAfter + 1).joined(separator: " ")
        let leading = keptBefore.count < before.count ? "…" : ""
        let trailing = keptAfter.count < after.count ? "…" : ""
        let prefix = leading + keptBefore
        let excerpt = prefix + String(text[range]) + keptAfter + trailing
        let start = excerpt.index(excerpt.startIndex, offsetBy: prefix.count)
        let end = excerpt.index(start, offsetBy: text[range].count)
        return (excerpt, start ..< end)
    }

    /// The ranges of every match of `needle` in `text`, for highlighting a revealed result.
    public static func ranges(of needle: String, in text: String) -> [Range<String.Index>] {
        let trimmed = needle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var result: [Range<String.Index>] = []
        var start = text.startIndex
        while start < text.endIndex,
              let range = text.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive], range: start ..< text.endIndex) {
            result.append(range)
            start = range.upperBound
        }
        return result
    }
}
