// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// A category of Shared in chat (`mvp-shared-chat-*` boards).
public enum SharedCategory: String, CaseIterable, Hashable, Sendable {
    /// Photos (`FIELD_IMAGE`) and checked videos.
    case media
    /// Named files, audio documents included.
    case files
    /// Voice notes (`FIELD_AUDIO`).
    case voiceNotes
    /// Web links in the visible text.
    case links

    /// The label of the category: "Media", "Files", "Voice notes", "Links".
    public var title: String {
        switch self {
        case .media: return "Media"
        case .files: return "Files"
        case .voiceNotes: return "Voice notes"
        case .links: return "Links"
        }
    }

    /// The lowercase name used in sentences: "media", "voice notes".
    public var noun: String {
        title.lowercased()
    }

    /// The placeholder of the search field: "Search media".
    public var searchPrompt: String {
        "Search " + noun
    }

    /// The title of an empty category: "No media yet".
    public var emptyTitle: String {
        "No " + noun + " yet"
    }

    /// The explanation of an empty category: "Media you and Maya Chen share in this chat will
    /// appear here."
    public func emptyMessage(name: String) -> String {
        title + " you and " + name + " share in this chat will appear here."
    }

    /// The explanation of a search without matches: "Try another search in links."
    public var noMatchesMessage: String {
        "Try another search in " + noun + "."
    }
}

/// What Media lists: everything, or only its photos or its videos.
public enum SharedMediaFilter: String, CaseIterable, Hashable, Sendable {
    /// Photos and videos.
    case all
    /// Photos only.
    case photos
    /// Videos only.
    case videos

    /// The label of the filter: "All", "Photos", "Videos".
    public var title: String {
        switch self {
        case .all: return "All"
        case .photos: return "Photos"
        case .videos: return "Videos"
        }
    }

    /// The word for what it lists, in sentences.
    private var noun: String {
        self == .all ? SharedCategory.media.noun : title.lowercased()
    }

    /// The title when it lists nothing: "No videos yet".
    public var emptyTitle: String {
        "No " + noun + " yet"
    }

    /// The explanation when it lists nothing: "Videos you and Maya Chen share in this chat will
    /// appear here."
    public func emptyMessage(name: String) -> String {
        self == .all ? SharedCategory.media.emptyMessage(name: name)
            : title + " you and " + name + " share in this chat will appear here."
    }

    /// The explanation of a search without matches: "Try another search in videos."
    public var noMatchesMessage: String {
        "Try another search in " + noun + "."
    }

    /// Whether it lists `item`.
    public func includes(_ item: SharedItem) -> Bool {
        switch self {
        case .all: return true
        case .photos: return !item.isVideo
        case .videos: return item.isVideo
        }
    }
}

/// Where a shared item sits: the stable id of its message and its index among the message's
/// shared items (the attachments in field order, then the links in text order). Show in chat
/// resolves an item by this pair.
public struct SharedItemID: Hashable, Sendable {
    /// The message.
    public let messageID: UUID
    /// The item's index within the message.
    public let index: Int

    /// Creates an id.
    public init(messageID: UUID, index: Int) {
        self.messageID = messageID
        self.index = index
    }
}

/// One item of Shared in chat: an attachment or a link occurrence of one message.
public struct SharedItem: Identifiable, Equatable, Sendable {
    /// What the item is.
    public enum Content: Equatable, Sendable {
        /// A photo, video, file or voice note record.
        case attachment(StoredAttachment)
        /// A validated web link.
        case link(URL)
    }

    /// The message and index.
    public let id: SharedItemID
    /// The category it is listed under.
    public let category: SharedCategory
    /// The attachment or the link.
    public let content: Content
    /// Whether the message is ours.
    public let isOutgoing: Bool
    /// The message's time, as its bubble shows it.
    public let date: Date
    /// Where the message sits in the conversation (arrival order).
    public let orderingTime: Date
    /// The visible text of the message on one line, without the links themselves, for the
    /// excerpt of a link and for search. Never a quote, a transcript or an automatic label.
    public let caption: String
    /// Whether the bytes are on this device. Always true for links.
    public let isAvailable: Bool

    /// Creates an item.
    public init(
        id: SharedItemID, category: SharedCategory, content: Content, isOutgoing: Bool, date: Date, orderingTime: Date,
        caption: String, isAvailable: Bool
    ) {
        self.id = id
        self.category = category
        self.content = content
        self.isOutgoing = isOutgoing
        self.date = date
        self.orderingTime = orderingTime
        self.caption = caption
        self.isAvailable = isAvailable
    }

    /// The attachment record, for photos, videos, files and voice notes.
    public var attachment: StoredAttachment? {
        if case .attachment(let attachment) = content { return attachment }
        return nil
    }

    /// Whether it is a checked video.
    public var isVideo: Bool {
        attachment?.isVideo == true
    }

    /// The destination, for links.
    public var url: URL? {
        if case .link(let url) = content { return url }
        return nil
    }

    /// The name shown for the item: the file name, the link's host, "Photo" or "Voice note".
    /// Automatic photo file names are never shown.
    public var title: String {
        switch content {
        case .link(let url):
            return url.host ?? url.absoluteString
        case .attachment(let attachment):
            switch attachment.kind {
            case .image: return PhotoCaption.summary
            case .audio: return "Voice note"
            case .file: return attachment.name.isEmpty ? "File" : attachment.name
            }
        }
    }
}

/// The items of one month, newest first.
public struct SharedMonth: Identifiable, Equatable, Sendable {
    /// The first moment of the month in the local calendar.
    public let start: Date
    /// The items, newest first.
    public let items: [SharedItem]

    /// The month's start, which identifies it.
    public var id: Date { start }
}

/// What Shared in chat lists for one conversation: the media, files, voice notes and links of
/// sent and received messages, newest first in the conversation's arrival order.
///
/// Built from local data only: it never fetches a link preview and never downloads a missing
/// attachment. Messages hidden behind an invalid signature are left out, and so are quotes
/// (a reply stores only a reference to its original, never a copy of its attachments) and
/// automatic labels (`PhotoCaption`). Audio documents stay under Files; a video is listed under
/// Media only, and a message whose attachment is still to be checked, or to be prepared before it is sent, not at all.
public struct SharedCollection: Equatable, Sendable {
    /// Every item, newest first.
    public let items: [SharedItem]

    /// Creates a collection from items already in order.
    public init(items: [SharedItem]) {
        self.items = items
    }

    /// The collection without items.
    public static let empty = SharedCollection(items: [])

    /// The number of items, all categories together.
    public var totalCount: Int {
        items.count
    }

    /// The items of `category`, newest first.
    public func items(in category: SharedCategory) -> [SharedItem] {
        items.filter { $0.category == category }
    }

    /// The number of items of `category`.
    public func count(of category: SharedCategory) -> Int {
        items.reduce(0) { $0 + ($1.category == category ? 1 : 0) }
    }

    /// Up to `limit` locally available photos, newest first, for the stack of the contact row.
    public func previewPhotos(limit: Int = 3) -> [SharedItem] {
        Array(items.lazy.filter { $0.category == .media && !$0.isVideo && $0.isAvailable && $0.attachment?.usability == .ready }.prefix(max(0, limit)))
    }

    /// The item with `id`, if it is still listed.
    public func item(_ id: SharedItemID) -> SharedItem? {
        items.first { $0.id == id }
    }

    /// The items of `category` that match `query`, newest first: case- and
    /// diacritic-insensitive over the name, the link's destination, the visible caption, the
    /// sender, the date as shown and the length of a video. A blank query matches every item.
    ///
    /// - Parameters:
    ///   - category: The selected category.
    ///   - filter: The selected filter of Media; ignored for the other categories.
    ///   - query: The words typed, as one phrase.
    ///   - sender: The sender label of an item ("You" or the contact's name).
    ///   - dateText: The date of an item as the list shows it.
    public func search(
        _ category: SharedCategory, filter: SharedMediaFilter = .all, query: String, sender: (SharedItem) -> String,
        dateText: (Date) -> String
    ) -> [SharedItem] {
        let listed = items(in: category).filter { category != .media || filter.includes($0) }
        let needle = MessageSearchIndex.fold(query.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !needle.isEmpty else { return listed }
        return listed.filter { item in
            var fields = [item.title, item.caption, sender(item), dateText(item.date)]
            if let url = item.url { fields.append(url.absoluteString) }
            if item.isVideo {
                // "video", "0:18" and "video 0:18".
                fields.append((["Video"] + [item.attachment?.duration.map(VideoText.clock)].compactMap { $0 }).joined(separator: " "))
            }
            return fields.contains { MessageSearchIndex.fold($0).contains(needle) }
        }
    }

    /// `items` grouped by local month of their arrival, keeping their order.
    public static func months(_ items: [SharedItem], calendar: Calendar = .current) -> [SharedMonth] {
        var result: [SharedMonth] = []
        var current: (start: Date, items: [SharedItem])?
        for item in items {
            let start = calendar.dateInterval(of: .month, for: item.orderingTime)?.start ?? item.orderingTime
            if let open = current, open.start == start {
                current?.items.append(item)
            } else {
                if let open = current { result.append(SharedMonth(start: open.start, items: open.items)) }
                current = (start, [item])
            }
        }
        if let open = current { result.append(SharedMonth(start: open.start, items: open.items)) }
        return result
    }

    /// Builds the collection of one conversation.
    ///
    /// - Parameters:
    ///   - messages: The conversation, oldest first, as the chat orders it.
    ///   - isAvailable: Whether an attachment's bytes are on this device; checked locally only.
    public static func build(
        _ messages: [StoredMessage], isAvailable: (StoredMessage, StoredAttachment) -> Bool
    ) -> SharedCollection {
        var items: [SharedItem] = []
        // Newest first, in the chat's own order (which keeps a batch's tie-break).
        for message in messages.reversed() {
            items.append(contentsOf: Self.items(of: message, isAvailable: isAvailable))
        }
        return SharedCollection(items: items)
    }

    /// The shared items of one message, in index order; none for a message hidden behind an
    /// invalid signature or while its attachment is still to be checked.
    static func items(of message: StoredMessage, isAvailable: (StoredMessage, StoredAttachment) -> Bool) -> [SharedItem] {
        guard SignatureNotice(message) != .invalid, !message.isCheckingAttachment, !message.isAwaitingPreparation else { return [] }
        // The name on a contact card is no link, whatever it looks like.
        let visible = message.sharedContact == nil ? PhotoCaption.visibleText(of: message) : message.sharedContactNote ?? ""
        let links = webLinks(in: visible)
        let caption = excerpt(of: visible, without: links.map(\.range))
        let attachments = message.attachments ?? []
        var result: [SharedItem] = []
        for (index, attachment) in attachments.enumerated() where !attachment.isUncheckedVideo {
            let category: SharedCategory
            switch attachment.kind {
            case .image: category = .media
            case .file: category = attachment.isVideo ? .media : .files
            case .audio: category = .voiceNotes
            }
            result.append(SharedItem(
                id: SharedItemID(messageID: message.id, index: index), category: category, content: .attachment(attachment),
                isOutgoing: message.direction == .outbound, date: message.date, orderingTime: message.orderingTime,
                caption: caption, isAvailable: !attachment.isRemoved && isAvailable(message, attachment)
            ))
        }
        for (offset, link) in links.enumerated() {
            result.append(SharedItem(
                id: SharedItemID(messageID: message.id, index: attachments.count + offset), category: .links,
                content: .link(link.url), isOutgoing: message.direction == .outbound, date: message.date,
                orderingTime: message.orderingTime, caption: caption, isAvailable: true
            ))
        }
        return result
    }

    /// The web links of `text`: `http` and `https` only, with a host (`MessageLinks`).
    static func webLinks(in text: String) -> [MessageLinks.Link] {
        MessageLinks.detect(in: text).filter { link in
            let scheme = link.url.scheme?.lowercased()
            return scheme == "http" || scheme == "https"
        }
    }

    /// Most characters of a caption excerpt.
    static let excerptLength = 160

    /// `text` on one line without the link runs, trimmed and shortened to `excerptLength`.
    static func excerpt(of text: String, without ranges: [Range<String.Index>]) -> String {
        var remaining = ""
        var cursor = text.startIndex
        for range in ranges where range.lowerBound >= cursor {
            remaining += text[cursor ..< range.lowerBound]
            remaining += " "
            cursor = range.upperBound
        }
        remaining += text[cursor...]
        let line = remaining.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
        guard line.count > excerptLength else { return line }
        return String(line.prefix(excerptLength - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }
}

/// How a row of the Files category shows (`mvp-shared-chat-*`, Files): an audio file that
/// passed the structural check (`AudioFileValidator`) plays inline like a voice note, under
/// its file row; every other file, a missing one, or audio that failed the check is the plain
/// row that opens its details.
public enum SharedFileRowStyle: Equatable, Sendable {
    /// The file row only.
    case details
    /// An audio candidate being checked: the row with the player waiting for the verdict.
    case checking
    /// Verified audio: the row with the inline player.
    case player(AudioFileFacts)

    /// Decides the row of a Files item.
    ///
    /// - Parameters:
    ///   - item: The listed item.
    ///   - verdict: The verdict of the structural check for its attachment, nil before it ran.
    public static func decide(_ item: SharedItem, verdict: AudioFileVerdict?) -> SharedFileRowStyle {
        guard item.category == .files, item.isAvailable, let attachment = item.attachment else { return .details }
        switch AudioFileBubbleState.decide(attachment, verdict: verdict) {
        case .fileRow: return .details
        case .checking: return .checking
        case .player(let facts): return .player(facts)
        }
    }
}

/// How a named file attachment may be previewed, decided from its complete local copy
/// (`mvp-shared-files-*` boards). A file name or a general system preview capability is never
/// enough: the bytes must match the type before anything renders them.
public enum SharedFilePreview: Equatable, Sendable {
    /// A text file, shown as plain text.
    case text(String)
    /// A PDF whose header and trailer were found, to show locally. The viewer must still open
    /// it; a document that does not open falls back to `details`.
    case pdf(Data)
    /// A file with an allowlisted audio extension and matching container, offered for
    /// playback after the structural check (`AudioFileValidator`) and an explicit tap.
    case audio
    /// Metadata only: the name, type, size, sender and time.
    case details
    /// The local copy is missing.
    case unavailable

    /// The largest file rendered as text or PDF.
    public static let maximumSize = AttachmentLimitDecision.maximumMessageSize

    /// Decides the preview of a file attachment.
    ///
    /// - Parameters:
    ///   - attachment: The stored record.
    ///   - data: The complete local copy; nil when it is missing.
    public static func decide(_ attachment: StoredAttachment, data: Data?) -> SharedFilePreview {
        guard !attachment.isRemoved, let data else { return .unavailable }
        guard attachment.kind == .file else { return .details }
        // A copy that differs from the record's size is not the complete file.
        guard data.count == attachment.size, !data.isEmpty, data.count <= maximumSize else { return .details }
        switch (attachment.name as NSString).pathExtension.lowercased() {
        case "txt":
            return plainText(data).map { .text($0) } ?? .details
        case "pdf":
            return looksLikePDF(data) ? .pdf(data) : .details
        default:
            if AudioFileValidator.isCandidate(attachment), AudioFileSniffer.candidate(name: attachment.name, data: data) != nil {
                return .audio
            }
            return .details
        }
    }

    /// The text of `data` when it is strict UTF-8 (an optional byte order mark is dropped)
    /// without control characters other than tab, line feed, form feed and carriage return.
    static func plainText(_ data: Data) -> String? {
        var bytes = data[...]
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes = bytes.dropFirst(3) }
        guard let text = String(bytes: bytes, encoding: .utf8) else { return nil }
        let allowed: Set<Unicode.Scalar> = ["\t", "\n", "\r", "\u{0C}"]
        for scalar in text.unicodeScalars {
            let value = scalar.value
            if (value < 0x20 || value == 0x7F || (0x80 ... 0x9F).contains(value)) && !allowed.contains(scalar) {
                return nil
            }
        }
        return text
    }

    /// Whether `data` starts with a PDF header within its first kilobyte and ends with the
    /// end-of-file marker within its last kilobyte.
    static func looksLikePDF(_ data: Data) -> Bool {
        let header = Data("%PDF-".utf8)
        let trailer = Data("%%EOF".utf8)
        let head = data.prefix(1024)
        let tail = data.suffix(1024)
        return head.range(of: header) != nil && tail.range(of: trailer) != nil
    }
}

extension MessengerModel {
    /// The Shared in chat collection of the conversation with `destination`, built off the
    /// main actor from the stored messages and the presence of their local files. Empty for a
    /// blocked contact. Nothing is fetched or downloaded.
    public func sharedCollection(with destination: Data) async -> SharedCollection {
        guard !isBlocked(destination) else { return .empty }
        let messages = messages(with: destination)
        let files = store.attachmentFiles
        return await Task.detached(priority: .userInitiated) {
            SharedCollection.build(messages) { message, attachment in
                FileManager.default.fileExists(atPath: files.url(messageID: message.id, attachmentID: attachment.id).path)
            }
        }.value
    }

    /// A cheap fingerprint of what Shared in chat shows for `destination`: it changes when a
    /// message is added, removed or edited, when attachments are removed, and when a signature
    /// verdict arrives, so views refresh the collection only then.
    public func sharedFingerprint(with destination: Data) -> Int {
        var hasher = Hasher()
        hasher.combine(isBlocked(destination))
        for message in messages(with: destination) {
            hasher.combine(message.id)
            hasher.combine(message.signature)
            hasher.combine(message.text.count)
            hasher.combine(message.title.count)
            for attachment in message.attachments ?? [] {
                hasher.combine(attachment.isRemoved)
                hasher.combine(attachment.video)
            }
        }
        return hasher.finalize()
    }
}
