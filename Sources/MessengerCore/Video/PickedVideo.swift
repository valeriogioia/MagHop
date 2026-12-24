// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// A file handed over by Photos, the camera, Files, a drop or the pasteboard: a private temporary
/// copy, as the original is only readable for a moment. `discard()` removes it.
public struct PickedVideo: Equatable, Sendable {
    /// The temporary copy.
    public let url: URL
    /// The original file name.
    public let name: String

    /// The folder of the temporary copies.
    static let directory = FileManager.default.temporaryDirectory.appendingPathComponent("PickedVideos", isDirectory: true)

    /// Copies a file. On one volume the copy takes no extra space.
    ///
    /// - Parameters:
    ///   - file: The file to copy, readable until this returns.
    ///   - name: Its name when its path does not tell it; nil takes the path's.
    public init(copying file: URL, name: String? = nil) throws {
        let folder = Self.directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        #if os(iOS)
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.completeUnlessOpen]
        )
        #else
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #endif
        self.name = name ?? file.lastPathComponent
        let ext = (self.name as NSString).pathExtension
        url = folder.appendingPathComponent(ext.isEmpty ? "video" : "video." + ext, isDirectory: false)
        do {
            try FileManager.default.copyItem(at: file, to: url)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    /// Removes the temporary copy.
    public func discard() {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    /// Removes the copies an earlier launch left behind.
    static func removeLeftovers() {
        try? FileManager.default.removeItem(at: directory)
    }
}
