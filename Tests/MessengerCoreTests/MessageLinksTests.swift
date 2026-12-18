// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import Testing

/// The shown text and the URL of each link in `text`.
private func links(_ text: String) -> [(String, String)] {
    MessageLinks.detect(in: text).map { (String(text[$0.range]), $0.url.absoluteString) }
}

@Suite("Message links")
struct MessageLinksTests {
    @Test("Web addresses, www hosts, email addresses and phone numbers become links")
    func detection() {
        let found = links("See https://example.com/a?b=1 or www.example.org, mail bob@example.net, call +39 333 123 4567")
        #expect(found.count == 4)
        #expect(found[0] == ("https://example.com/a?b=1", "https://example.com/a?b=1"))
        #expect(found[1].0 == "www.example.org")
        // The detector picks the scheme (http or https); the host is the one shown.
        let www = URL(string: found[1].1)
        #expect(www?.host == "www.example.org")
        #expect(["http", "https"].contains(www?.scheme ?? ""))
        #expect(found[2] == ("bob@example.net", "mailto:bob@example.net"))
        #expect(found[3].0 == "+39 333 123 4567")
        #expect(found[3].1 == "tel:+393331234567")
    }

    @Test("Punctuation after a URL stays outside the link")
    func trailingPunctuation() {
        #expect(links("Go to https://example.com.").map(\.0) == ["https://example.com"])
        #expect(links("Really? https://example.com/path!").map(\.0) == ["https://example.com/path"])
        #expect(links("(see https://example.com/x)").map(\.0) == ["https://example.com/x"])
        #expect(links("\"https://example.com\",").map(\.0) == ["https://example.com"])
    }

    @Test("Only http, https, mailto and tel: script, file and app schemes stay text")
    func refusedSchemes() {
        #expect(links("javascript:alert(1)").isEmpty)
        #expect(links("click javascript://example.com/%0Aalert(1)").isEmpty)
        #expect(links("file:///etc/passwd").isEmpty)
        #expect(links("open myapp://do/thing now").isEmpty)
        #expect(links("ftp://example.com/file").isEmpty)
        #expect(links("data:text/html,<script>x</script>").isEmpty)
        #expect(MessageLinks.isAllowed(URL(string: "https://example.com")!))
        #expect(MessageLinks.isAllowed(URL(string: "HTTP://example.com")!))
        #expect(MessageLinks.isAllowed(URL(string: "mailto:a@b.c")!))
        #expect(MessageLinks.isAllowed(URL(string: "tel:+123456789")!))
        #expect(!MessageLinks.isAllowed(URL(string: "javascript:alert(1)")!))
        #expect(!MessageLinks.isAllowed(URL(string: "sms:+123456789")!))
        #expect(!MessageLinks.isAllowed(URL(string: "https://user:pw@example.com")!))
        #expect(!MessageLinks.isAllowed(URL(string: "mailto:")!))
        #expect(!MessageLinks.isAllowed(URL(string: "http:///path")!))
    }

    @Test("Unicode around links keeps the ranges right; nothing in the text changes")
    func unicode() {
        let text = "Ciao 👋🏽 è qui: https://example.com/ü — grazie 🙏"
        let found = MessageLinks.detect(in: text)
        #expect(found.count == 1)
        if let link = found.first {
            #expect(text[link.range].hasPrefix("https://example.com/"))
            #expect(link.url.host == "example.com")
        }
        let attributed = MessageLinks.attributed(text)
        #expect(String(attributed.characters) == text)
        let linked = attributed.runs.filter { $0.link != nil }
        #expect(linked.count == 1)
        #expect(MessageLinks.detect(in: "🎉🎉🎉").isEmpty)
        #expect(MessageLinks.detect(in: "").isEmpty)
    }

    @Test("Plain text, short numbers and addresses stay text; huge texts are not scanned")
    func plainText() {
        #expect(links("Meet at 10:30, room 42, code 1234").isEmpty)
        #expect(links("Address 4f2a9c1e0b7d3a5f8e6c2b1a9d0e7f3c").isEmpty)
        #expect(links("version 1.2.3").isEmpty)
        let huge = String(repeating: "a", count: MessageLinks.maxScannedLength) + " https://example.com"
        #expect(MessageLinks.detect(in: huge).isEmpty)
        let many = Array(repeating: "https://example.com", count: MessageLinks.maxLinks + 20).joined(separator: " ")
        #expect(MessageLinks.detect(in: many).count == MessageLinks.maxLinks)
    }
}
