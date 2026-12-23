// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
#if os(macOS)
import AppKit
import CoreImage
import UniformTypeIdentifiers

/// Saving and sharing attachments on the Mac: the system save panel, where the user chooses
/// the folder and the name, and the system share menu. The sandbox allows writing where the
/// user chose (`files.user-selected.read-write`).
@MainActor
enum MacFileSaver {
    /// How a save ended.
    enum Result: Equatable {
        case saved, cancelled, failed
    }

    /// Asks where to save with the save panel, attached to the key window, then writes the
    /// original bytes there, unchanged.
    ///
    /// - Parameters:
    ///   - data: The original bytes of the attachment.
    ///   - suggestedName: The name the panel starts with; its extension sets the file type.
    static func save(_ data: Data, suggestedName: String) async -> Result {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedName
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        let ext = (suggestedName as NSString).pathExtension
        if !ext.isEmpty, let type = UTType(filenameExtension: ext) {
            panel.allowedContentTypes = [type]
            panel.allowsOtherFileTypes = true
        }
        let response: NSApplication.ModalResponse
        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            response = await withCheckedContinuation { continuation in
                panel.beginSheetModal(for: window) { continuation.resume(returning: $0) }
            }
        } else {
            response = panel.runModal()
        }
        guard response == .OK, let url = panel.url else { return .cancelled }
        do {
            try data.write(to: url, options: .atomic)
            // The user asked for this file: a mark that cannot be set, for example on a disk
            // without extended attributes, does not undo the save.
            try? FileQuarantine.mark(url)
            return .saved
        } catch {
            return .failed
        }
    }

    /// Saves a copy of the file at `url` (see `save(_:suggestedName:)`).
    static func save(contentsOf url: URL, suggestedName: String) async -> Result {
        guard let data = try? Data(contentsOf: url) else { return .failed }
        return await save(data, suggestedName: suggestedName)
    }

    /// The Mac's one attach panel (paperclip, File → Attach File…, ⇧⌘A): the open panel,
    /// attached to the key window, for any local files, photos and audio included. Returns
    /// the chosen files, or none when the user cancelled or a sheet is already open.
    static func chooseAttachments() async -> [URL] {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow, window.attachedSheet == nil else { return [] }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Attach"
        let response = await withCheckedContinuation { continuation in
            panel.beginSheetModal(for: window) { continuation.resume(returning: $0) }
        }
        return response == .OK ? panel.urls : []
    }

    /// The outcome of Open QR Image….
    enum QRImageResult: Equatable {
        /// The text of the first QR code in the picture (untrusted: check it before use).
        case payload(String)
        /// The picture has no readable QR code, or could not be read.
        case noCode
        /// The user closed the panel.
        case cancelled
    }

    /// Open QR Image…: the open panel for one picture, then the first QR code found in it, as
    /// the camera scanner would report it (audit 13).
    static func chooseQRImage() async -> QRImageResult {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow, window.attachedSheet == nil else { return .cancelled }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        panel.prompt = "Open"
        let response = await withCheckedContinuation { continuation in
            panel.beginSheetModal(for: window) { continuation.resume(returning: $0) }
        }
        guard response == .OK, let url = panel.url else { return .cancelled }
        return Self.qrPayload(in: url).map(QRImageResult.payload) ?? .noCode
    }

    /// The text of the first QR code in the picture at `url`, or nil.
    nonisolated static func qrPayload(in url: URL) -> String? {
        guard let image = CIImage(contentsOf: url),
              let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        else { return nil }
        return detector.features(in: image)
            .compactMap { ($0 as? CIQRCodeFeature)?.messageString }
            .first
    }

    /// Shows the share menu for a file at the pointer, in the key window.
    static func share(_ url: URL) {
        share(items: [url])
    }

    /// Shows the share menu for `items` (files and text) at the pointer, in the key window.
    static func share(items: [Any]) {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow, let view = window.contentView else { return }
        let point = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        let picker = NSSharingServicePicker(items: items)
        picker.show(relativeTo: NSRect(origin: point, size: CGSize(width: 1, height: 1)), of: view, preferredEdge: .minY)
    }

    /// The suggested name of a saved attachment: its own name, else "Photo" or "File" with
    /// the date, with the extension of its type.
    ///
    /// - Parameters:
    ///   - name: The attachment's name; untrusted, so only its last path component is used.
    ///   - fallback: The word of the dated default.
    ///   - fileExtension: The extension of the dated default, without the dot.
    ///   - date: The date of the dated default.
    static func suggestedName(_ name: String, fallback: String, fileExtension: String?, date: Date) -> String {
        let last = (name as NSString).lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        if !last.isEmpty, last != ".", last != ".." { return last }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let base = "\(fallback) \(formatter.string(from: date))"
        guard let fileExtension, !fileExtension.isEmpty else { return base }
        return "\(base).\(fileExtension)"
    }
}
#endif

/// Save… for an attachment shown outside its chat (Shared in chat): on the Mac the save panel
/// with the original bytes; elsewhere nothing, the screen offering its own export.
@MainActor
enum AttachmentSaving {
    /// Saves a copy of `attachment` where the user chooses (Mac only).
    static func save(_ attachment: StoredAttachment, of message: StoredMessage, model: MessengerModel) {
        #if os(macOS)
        guard let data = model.attachmentData(attachment, of: message) else { return }
        let name = MacFileSaver.suggestedName(attachment.name, fallback: "File", fileExtension: attachment.format, date: message.date)
        Task { _ = await MacFileSaver.save(data, suggestedName: name) }
        #endif
    }
}
