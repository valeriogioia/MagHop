// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerUI
import Testing

@Suite("Offline licenses")
struct LicenseDocumentTests {
    /// Condition 2 of `LICENSE-EXCEPTION`: the store listing does not name them, so the app must.
    @Test("Licenses says that MagHop is under the GPL, version 3 or later")
    func statement() {
        #expect(LicensesView.statement == "MagHop is free software under the GNU General Public License, version 3 or later.")
    }

    #if os(macOS)
    /// Simulates the app's resource bundle using the source checkout available to SwiftPM on macOS.
    @Test("The reader keeps every word of all three documents in order")
    func completeDocuments() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let folder = URL.temporaryDirectory.appendingPathComponent("\(UUID()).bundle")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let documents: [(LicenseDocument, String)] = [
            (.gpl, "LICENSE"), (.appStore, "LICENSE-EXCEPTION"), (.notice, "NOTICE"),
        ]
        for (_, name) in documents {
            try FileManager.default.copyItem(at: root.appendingPathComponent(name), to: folder.appendingPathComponent(name))
        }
        let bundle = try #require(Bundle(url: folder))
        for (document, name) in documents {
            let original = try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)
            let paragraphs = await document.paragraphs(in: bundle)
            #expect(paragraphs.count > 1)
            let displayed = paragraphs.joined(separator: " ").split(whereSeparator: \.isWhitespace)
            #expect(displayed == original.split(whereSeparator: \.isWhitespace))
        }
    }
    #endif

    /// A broken installation should show the unavailable state without crashing or substituting another document.
    @Test("Missing, empty and invalid UTF-8 resources are unavailable")
    func unavailableDocuments() async throws {
        let folder = URL.temporaryDirectory.appendingPathComponent("\(UUID()).bundle")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data(" \n\n".utf8).write(to: folder.appendingPathComponent("LICENSE"))
        try Data([0xff]).write(to: folder.appendingPathComponent("NOTICE"))
        let bundle = try #require(Bundle(url: folder))
        for document in [LicenseDocument.gpl, .appStore, .notice] {
            let paragraphs = await document.paragraphs(in: bundle)
            #expect(paragraphs.isEmpty)
        }
    }
}
