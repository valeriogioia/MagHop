// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// One message found by Chats search in message text: a message of any conversation whose
/// visible title or body contains the words.
public struct MessageSearchHit: Equatable, Identifiable, Sendable {
    /// The message.
    public let messageID: UUID
    /// The conversation's peer.
    public let peer: Data
    /// Whether the message is ours.
    public let isOutgoing: Bool
    /// The message's time, as its bubble shows it.
    public let date: Date
    /// Where the message sits in its conversation, for the newest-first order.
    public let orderingTime: Date
    /// The visible text that was searched: title and body without photo file name labels.
    public let text: String

    /// One result per message.
    public var id: UUID { messageID }

    /// A short excerpt of the text around the first match of `query`, on one line, with the
    /// range of the matched words; the start of the text without a highlight when the match
    /// cannot be placed (`ChatSearch.excerpt`).
    public func excerpt(for query: String) -> (text: String, highlight: Range<String.Index>?) {
        let line = text.replacingOccurrences(of: "\n", with: " ")
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if let found = ChatSearch.excerpt(of: line, matching: needle) {
            return (found.text, found.highlight)
        }
        return (line, nil)
    }
}

/// The in-memory index of Chats search in message text, for one identity.
///
/// The model hands it each conversation whenever it reloads one (receive, send, edit, delete,
/// Delete chat); a hand-over only keeps the messages, so it costs nothing on the main thread.
/// The next search folds the changed conversations (case and diacritics), reusing the folded
/// text of messages that did not change, then scans the folded bytes of every message. It may
/// run off the main thread: all state is behind a lock, and a conversation changed or removed
/// while a search folds it keeps the newer state.
///
/// Matching rules: case- and diacritic-insensitive, over the text the bubble shows
/// (`PhotoCaption`: automatic photo file name labels are ignored). Messages hidden behind an
/// invalid signature are never matched, and voice transcripts are never indexed: only Search
/// in chat reveals them.
public final class MessageSearchIndex: @unchecked Sendable {
    /// One indexed message.
    struct Entry: Sendable {
        /// What the result shows.
        var hit: MessageSearchHit
        /// The stored fields the folded text comes from; the entry is folded again only when
        /// they change.
        let source: Source
        /// The folded visible text in UTF-8; empty when the message is never matched.
        let folded: [UInt8]
    }

    /// The stored fields that decide the searchable text of a message.
    struct Source: Equatable, Sendable {
        let title: String
        let text: String
        let imageName: String?
        let sharedContact: SharedContact?
        let isInbound: Bool
        let isInvalid: Bool
        /// Whether a contact card says nothing yet (see `StoredMessage.withheldContactReason`).
        let isWithheld: Bool
        /// The text of a message shows only once its attachment was checked.
        let isChecking: Bool

        /// The fields of `message`.
        init(_ message: StoredMessage) {
            title = message.title
            text = message.text
            imageName = PhotoCaption.applies(to: message) ? PhotoCaption.knownName(of: message) : nil
            sharedContact = message.sharedContact
            isInbound = message.direction == .inbound
            isInvalid = SignatureNotice(message) == .invalid
            isWithheld = message.withheldContactReason != nil
            isChecking = message.isCheckingAttachment
        }
    }

    /// The folded entries of one conversation, oldest first, and their folded texts joined in
    /// one buffer, each followed by a zero byte, so a search scans a conversation in one pass.
    struct Conversation: Sendable {
        /// The entries, oldest first.
        let entries: [Entry]
        /// The folded texts, each followed by a zero byte.
        let buffer: [UInt8]
        /// Where each entry's text starts in `buffer`.
        let starts: [Int]

        /// Joins the folded texts of `entries`.
        init(_ entries: [Entry]) {
            self.entries = entries
            var buffer: [UInt8] = []
            buffer.reserveCapacity(entries.reduce(0) { $0 + $1.folded.count + 1 })
            var starts: [Int] = []
            starts.reserveCapacity(entries.count)
            for entry in entries {
                starts.append(buffer.count)
                buffer.append(contentsOf: entry.folded)
                buffer.append(0)
            }
            self.buffer = buffer
            self.starts = starts
        }

        /// The entries whose folded text contains `needle`, which holds no zero byte.
        func matches(_ needle: UnsafeRawBufferPointer, into hits: inout [MessageSearchHit]) {
            guard let needleBase = needle.baseAddress, buffer.count > needle.count else { return }
            buffer.withUnsafeBytes { bytes in
                guard let base = bytes.baseAddress else { return }
                var offset = 0
                while offset < bytes.count,
                      let found = memmem(base + offset, bytes.count - offset, needleBase, needle.count) {
                    let position = base.distance(to: UnsafeRawPointer(found))
                    // The entry holding the match: the last one starting at or before it.
                    var low = 0
                    var high = starts.count - 1
                    while low < high {
                        let middle = (low + high + 1) / 2
                        if starts[middle] <= position { low = middle } else { high = middle - 1 }
                    }
                    hits.append(entries[low].hit)
                    // Go on after this entry's zero byte: one result per message.
                    offset = low + 1 < starts.count ? starts[low + 1] : bytes.count
                }
            }
        }
    }

    private let lock = NSLock()
    /// The folded entries of each conversation.
    private var entries: [Data: Conversation] = [:]
    /// Conversations handed over since they were last folded.
    private var pending: [Data: [StoredMessage]] = [:]
    /// Counts the changes of each conversation, so a fold that raced a change is dropped.
    private var generations: [Data: Int] = [:]

    /// Creates an empty index.
    public init() {}

    /// Replaces the messages of the conversation with `destination`; an empty list removes it.
    public func update(_ destination: Data, messages: [StoredMessage]) {
        lock.withLock {
            generations[destination, default: 0] &+= 1
            if messages.isEmpty {
                pending[destination] = nil
                entries[destination] = nil
            } else {
                pending[destination] = messages
            }
        }
    }

    /// Forgets every conversation except those in `destinations`.
    public func retain(only destinations: Set<Data>) {
        lock.withLock {
            for destination in Set(entries.keys).union(pending.keys) where !destinations.contains(destination) {
                generations[destination, default: 0] &+= 1
                pending[destination] = nil
                entries[destination] = nil
            }
        }
    }

    /// Forgets every conversation (identity erased).
    public func removeAll() {
        lock.withLock {
            for destination in Set(entries.keys).union(pending.keys) {
                generations[destination, default: 0] &+= 1
            }
            pending = [:]
            entries = [:]
        }
    }

    /// Whether the conversation with `destination` was handed over and is still indexed.
    public func contains(_ destination: Data) -> Bool {
        lock.withLock { pending[destination] != nil || entries[destination] != nil }
    }

    /// The number of indexed messages, folded or not.
    public var count: Int {
        lock.withLock {
            var total = 0
            for (destination, conversation) in entries where pending[destination] == nil {
                total += conversation.entries.count
            }
            for list in pending.values {
                total += list.count
            }
            return total
        }
    }

    /// The messages whose visible text contains `query`, newest first.
    ///
    /// - Parameters:
    ///   - query: The words typed, as one phrase; blank finds nothing.
    ///   - excluded: Conversations left out, such as blocked contacts.
    public func search(_ query: String, excluding excluded: Set<Data> = []) -> [MessageSearchHit] {
        let needle = Array(Self.fold(query.trimmingCharacters(in: .whitespacesAndNewlines)).utf8)
        guard !needle.isEmpty else { return [] }
        guard !needle.contains(0) else { return [] }
        let snapshot = refreshedEntries()
        var hits: [MessageSearchHit] = []
        needle.withUnsafeBytes { needleBytes in
            for (destination, conversation) in snapshot where !excluded.contains(destination) {
                conversation.matches(needleBytes, into: &hits)
            }
        }
        hits.sort(by: Self.isNewer)
        return hits
    }

    /// Folds the conversations handed over since the last search, so the next search only
    /// scans. Called off the main thread after launch.
    public func prepare() {
        _ = refreshedEntries()
    }

    /// Newest first: the later place in the conversation, then the later time, then the id
    /// for a stable order.
    static func isNewer(_ lhs: MessageSearchHit, _ rhs: MessageSearchHit) -> Bool {
        if lhs.orderingTime != rhs.orderingTime { return lhs.orderingTime > rhs.orderingTime }
        if lhs.date != rhs.date { return lhs.date > rhs.date }
        return lhs.messageID.uuidString < rhs.messageID.uuidString
    }

    /// Folds the pending conversations outside the lock, stores them unless they changed
    /// meanwhile, and returns every conversation's entries.
    private func refreshedEntries() -> [Data: Conversation] {
        let (work, current, versions) = lock.withLock { (pending, entries, generations) }
        guard !work.isEmpty else { return current }
        var result = current
        var folded: [Data: Conversation] = [:]
        for (destination, messages) in work {
            let list = Conversation(Self.entries(for: messages, reusing: current[destination]?.entries ?? []))
            folded[destination] = list
            result[destination] = list
        }
        lock.withLock {
            for (destination, list) in folded where generations[destination] == versions[destination] {
                entries[destination] = list
                pending[destination] = nil
            }
        }
        return result
    }

    /// The entries of `messages`, reusing the folded text of unchanged ones from `previous`.
    static func entries(for messages: [StoredMessage], reusing previous: [Entry]) -> [Entry] {
        var known: [UUID: Entry] = [:]
        known.reserveCapacity(previous.count)
        for entry in previous {
            known[entry.hit.messageID] = entry
        }
        return messages.map { message in
            let source = Source(message)
            if let old = known[message.id], old.source == source {
                var entry = old
                entry.hit = MessageSearchHit(
                    messageID: message.id, peer: message.peer, isOutgoing: message.direction == .outbound,
                    date: message.date, orderingTime: message.orderingTime, text: old.hit.text
                )
                return entry
            }
            return entry(for: message, source: source)
        }
    }

    /// A freshly folded entry.
    static func entry(for message: StoredMessage, source: Source) -> Entry {
        let text = searchableText(of: message)
        let folded = source.isInvalid ? [] : Array(fold(text).utf8)
        return Entry(
            hit: MessageSearchHit(
                messageID: message.id, peer: message.peer, isOutgoing: message.direction == .outbound,
                date: message.date, orderingTime: message.orderingTime, text: text
            ),
            source: source, folded: folded
        )
    }

    /// The text Chats search reads for `message`: the visible title and body, without photo
    /// file name labels, joined by a line break when both have text. A contact card is found by its
    /// public name, its complete address and what the sender added, and by nothing before it is verified.
    public static func searchableText(of message: StoredMessage) -> String {
        guard message.sharedContact == nil else { return message.searchText }
        return [PhotoCaption.visibleTitle(of: message), PhotoCaption.visibleBody(of: message)]
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n")
    }

    /// `text` without case and diacritics, in a canonical form, so equal words have equal bytes.
    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).precomposedStringWithCanonicalMapping
    }
}
