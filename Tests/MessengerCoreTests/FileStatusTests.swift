// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import Testing
@testable import MessengerCore

/// The size and the type of a file, which rows read while a conversation scrolls.
@Suite struct FileStatusTests {
    /// The size and the type agree with what `FileManager` says of a file, an empty file, a
    /// folder and a symbolic link, and nothing is found where there is no file.
    @Test func agreesWithFileManager() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FileStatus è \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("note"), empty = folder.appendingPathComponent("empty"), link = folder.appendingPathComponent("link")
        try Data(count: 12_345).write(to: file)
        try Data().write(to: empty)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        for url in [file, empty, link, folder] {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            let status = try #require(FileStatus(at: url))
            #expect(status.size == (attributes[.size] as? NSNumber)?.intValue)
            #expect(status.isRegularFile == (attributes[.type] as? FileAttributeType == .typeRegular))
        }
        #expect(FileStatus(at: folder.appendingPathComponent("missing")) == nil)
        #expect(FileStatus(at: URL(string: "https://example.org/note")!) == nil)
    }
}
