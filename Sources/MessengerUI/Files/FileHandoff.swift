// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import RNSKit
#if os(macOS)
import AppKit
import CoreServices
import QuickLookUI
#endif

/// A temporary copy of an attachment for the share sheet, Save to Files, Quick Look or the
/// default app. The private copy never leaves the app; the temporary one is released when it is
/// no longer needed, and at the latest when the app starts again.
enum AttachmentExport {
    /// The folder of temporary copies.
    static var folder: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("AttachmentExports", isDirectory: true)
    }

    /// The name of a copy outside the app: the sender's, on one line and without what could name
    /// another folder.
    static func fileName(_ name: String) -> String {
        LXMFAttachmentFields.safeFileName(FileNameText.plain(name))
    }

    /// Writes a temporary copy named `name` and returns its URL.
    static func temporaryCopy(_ data: Data, name: String) -> URL? {
        try? writeCopy(data, name: name, permissions: 0o600)
    }

    /// The copy of the last Share….
    @MainActor private static var sharedCopy: URL?

    /// Writes the copy for Share… and returns its URL. It stays as `keepShared` says.
    @MainActor
    static func sharingCopy(_ data: Data, name: String) -> URL? {
        keepShared(nil)
        let copy = temporaryCopy(data, name: name)
        keepShared(copy)
        return copy
    }

    /// Keeps the copy at `url`, alone in its folder, for the app it was shared with, and removes
    /// the one shared before, of whatever kind. It stays until the next Share… or the next start
    /// of the app, not only until the screen closes: AirDrop or Mail may read it later, and
    /// nothing tells when they are done.
    @MainActor
    static func keepShared(_ url: URL?) {
        if url != sharedCopy { release(sharedCopy) }
        sharedCopy = url
    }

    /// Writes the copy that Quick Look or another app opens and returns its URL. It can only be
    /// read: it is never executable, and changes made in another app are saved elsewhere rather
    /// than lost with it. On the Mac it carries the quarantine mark, or is not written at all.
    static func openingCopy(_ data: Data, name: String) throws -> URL {
        try writeCopy(data, name: name, permissions: 0o400)
    }

    /// Writes `data` as `name` in a folder of its own.
    private static func writeCopy(_ data: Data, name: String, permissions: Int) throws -> URL {
        let directory = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let url = directory.appendingPathComponent(fileName(name), isDirectory: false)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            #if os(macOS)
            try FileQuarantine.mark(url)
            #endif
            try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
            return url
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    /// Removes one temporary copy and its folder.
    static func release(_ url: URL?) {
        guard let url else { return }
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    /// Removes every temporary copy, at launch. Tests pass a folder of their own.
    static func releaseAll(in folder: URL = AttachmentExport.folder) {
        try? FileManager.default.removeItem(at: folder)
    }
}

#if os(macOS)
/// The quarantine mark, with which macOS (Gatekeeper) checks a file that came from someone else
/// before it lets it run. MagHop puts it on every attachment it writes for the user or for
/// another app, and never removes one.
enum FileQuarantine {
    /// Marks the file at `url` as received in a message. The sandbox marks the files of the app
    /// by itself and may refuse another value: what counts is that the mark is there afterwards.
    static func mark(_ url: URL) throws {
        var values = URLResourceValues()
        values.quarantineProperties = [
            kLSQuarantineTypeKey as String: kLSQuarantineTypeInstantMessageAttachment as String,
            kLSQuarantineAgentNameKey as String: "MagHop",
        ]
        var file = url
        try? file.setResourceValues(values)
        guard isMarked(url) else { throw CocoaError(.fileWriteUnknown) }
    }

    /// Whether the file at `url` has the mark.
    static func isMarked(_ url: URL) -> Bool {
        getxattr(url.path, "com.apple.quarantine", nil, 0, 0, 0) > 0
    }
}

/// The Quick Look panel of the Mac, a window of its own above the app's.
@MainActor
enum MacQuickLook {
    /// Closes the panel, so that no file shows while the app is locked or covered.
    static func close() {
        guard QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(), panel.isVisible else { return }
        panel.orderOut(nil)
    }
}
#endif
