// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// Finds the web addresses, email addresses and phone numbers in a message's text, so the
/// bubble can make them tappable. Message text comes from the network and is untrusted: only
/// `http`, `https`, `mailto` and `tel` links are made, each from text shown as it is, so what
/// the reader sees is always where the link goes. The stored text never changes.
public enum MessageLinks {
    /// One tappable run of a message.
    public struct Link: Equatable, Sendable {
        /// The run in the message text, shown unchanged.
        public let range: Range<String.Index>
        /// Where a tap goes: an `http`, `https`, `mailto` or `tel` URL.
        public let url: URL

        /// Creates a link for `range` going to `url`.
        public init(range: Range<String.Index>, url: URL) {
            self.range = range
            self.url = url
        }
    }

    /// The schemes a link may open; anything else (`javascript:`, `file:`, app schemes) stays
    /// plain text.
    public static let allowedSchemes: Set<String> = ["http", "https", "mailto", "tel"]
    /// Longer texts are left without links, so a huge message never stalls the chat.
    public static let maxScannedLength = 32_768
    /// At most this many links per message; the rest stay plain text.
    public static let maxLinks = 100
    /// The fewest digits a phone number needs, so short numbers in a sentence stay text.
    static let minPhoneDigits = 7

    /// The detector, built once: matching with it is thread-safe.
    nonisolated(unsafe) private static let detector: NSDataDetector? = try? NSDataDetector(
        types: NSTextCheckingResult.CheckingType.link.rawValue | NSTextCheckingResult.CheckingType.phoneNumber.rawValue
    )

    /// Whether a tap on `url` may open it: an allowed scheme, with a host for web links and
    /// a recipient for email and phone links.
    public static func isAllowed(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), allowedSchemes.contains(scheme) else { return false }
        switch scheme {
        case "http", "https":
            guard let host = url.host, !host.isEmpty else { return false }
            return url.user == nil && url.password == nil
        default:
            let rest = url.absoluteString.dropFirst(scheme.count + 1)
            return !rest.isEmpty
        }
    }

    /// The links in `text`, in order, without overlaps.
    public static func detect(in text: String) -> [Link] {
        let length = text.utf16.count
        guard length > 0, length <= maxScannedLength, let detector else { return [] }
        var links: [Link] = []
        let matches = detector.matches(in: text, options: [], range: NSRange(location: 0, length: length))
        for match in matches {
            guard links.count < maxLinks, let range = Range(match.range, in: text) else { continue }
            if let last = links.last, range.lowerBound < last.range.upperBound { continue }
            guard let url = url(for: match, shown: text[range]), isAllowed(url) else { continue }
            links.append(Link(range: range, url: url))
        }
        return links
    }

    /// `text` with a `.link` attribute on each link; the characters are unchanged.
    public static func attributed(_ text: String) -> AttributedString {
        var attributed = AttributedString(text)
        let links = detect(in: text)
        guard !links.isEmpty else { return attributed }
        for link in links {
            let nsRange = NSRange(link.range, in: text)
            guard let range = Range(nsRange, in: attributed) else { continue }
            attributed[range].link = link.url
        }
        return attributed
    }

    // MARK: - Private

    /// The URL of one detector match, or nil when it should stay text.
    private static func url(for match: NSTextCheckingResult, shown: Substring) -> URL? {
        switch match.resultType {
        case .link:
            guard let url = match.url else { return nil }
            if url.scheme?.lowercased() == "mailto" {
                return url
            }
            // A web link must show its scheme or start with its host, so the visible text is
            // the destination: no link out of a bare word the detector guessed at.
            let lowered = shown.lowercased()
            guard let host = url.host?.lowercased(), !host.isEmpty else { return nil }
            let hasScheme = lowered.hasPrefix("http://") || lowered.hasPrefix("https://")
            guard hasScheme || lowered.hasPrefix(host) else { return nil }
            return url
        case .phoneNumber:
            guard let number = match.phoneNumber else { return nil }
            return phoneURL(number)
        default:
            return nil
        }
    }

    /// A `tel:` URL from a phone number as written: the digits, with a leading `+` kept.
    /// Numbers with letters or too few digits stay text.
    private static func phoneURL(_ number: String) -> URL? {
        let allowed = Set("0123456789+-(). \u{00A0}")
        guard number.allSatisfy({ allowed.contains($0) }) else { return nil }
        let digits = number.filter { $0.isASCII && $0.isNumber }
        guard digits.count >= minPhoneDigits, digits.count <= 15 else { return nil }
        let trimmed = number.trimmingCharacters(in: .whitespaces)
        let prefix = trimmed.hasPrefix("+") ? "+" : ""
        return URL(string: "tel:\(prefix)\(digits)")
    }
}
