// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// A request to save or share a copy of one attachment.
struct AttachmentExportRequest: Identifiable, Equatable {
    /// Save or Share….
    enum Action {
        case save, share
    }

    /// A fresh id per request, so that the same action can be asked for twice.
    let id = UUID()
    /// The message that carries the attachment.
    let message: StoredMessage
    /// The attachment.
    let attachment: StoredAttachment
    /// What to do.
    let action: Action
}

/// Saves and shares attachments for a screen: the Files exporter and the share sheet on iPhone
/// and iPad, the save panel and the share menu on the Mac, always with the original bytes. It
/// confirms a save only when the system reported it.
struct AttachmentExporter: ViewModifier {
    let model: MessengerModel
    /// Set by the screen to start; cleared once it is taken.
    @Binding var request: AttachmentExportRequest?
    /// The room under the confirmation.
    var noticeInset: CGFloat = 90

    @ViewState private var shareURL: URL?
    @ViewState private var exportDocument: AttachmentDocument?
    @ViewState private var exportName = ""
    @ViewState private var notice: String?

    /// The screen with the system's pickers and the short confirmation.
    func body(content: Content) -> some View {
        content
            .onChange(of: request) { _, new in
                guard let new else { return }
                request = nil
                start(new)
            }
            #if os(iOS)
            .sheet(isPresented: Binding(get: { shareURL != nil }, set: { if !$0 { shareURL = nil } })) {
                if let shareURL {
                    ActivityShareSheet(file: shareURL) { _ in self.shareURL = nil }
                        .ignoresSafeArea()
                        .presentationDetents([.medium, .large])
                }
            }
            .onChange(of: shareURL) { old, new in
                if new == nil { AttachmentExport.release(old) }
            }
            #else
            .onDisappear { AttachmentExport.release(shareURL) }
            #endif
            .fileExporter(
                isPresented: Binding(get: { exportDocument != nil }, set: { if !$0 { exportDocument = nil } }),
                document: exportDocument,
                contentType: .data,
                defaultFilename: exportName
            ) { result in
                if case .success = result {
                    show(AttachmentSaveText.saved)
                }
            }
            .overlay(alignment: .bottom) {
                if let notice {
                    Label(notice, systemImage: "checkmark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                        .background(Color.black.opacity(0.85), in: Capsule())
                        .padding(.bottom, noticeInset)
                        .transition(.opacity)
                }
            }
    }

    /// Reads the copy and opens the picker, the panel or the share sheet.
    private func start(_ request: AttachmentExportRequest) {
        let attachment = request.attachment
        // A file cut short is not the one that arrived.
        guard attachment.kind != .file || model.hasLocalCopy(attachment, of: request.message),
              let data = model.attachmentData(attachment, of: request.message) else {
            show("This file isn’t available.")
            return
        }
        switch request.action {
        case .save:
            #if os(macOS)
            // Save…: the save panel, original bytes and name (audit 07).
            Task { @MainActor in
                let name = MacFileSaver.suggestedName(
                    FileNameText.plain(attachment.name), fallback: "File", fileExtension: attachment.format, date: request.message.date
                )
                switch await MacFileSaver.save(data, suggestedName: name) {
                case .saved: show(AttachmentSaveText.saved)
                case .failed: show("Couldn’t save the file.")
                case .cancelled: break
                }
            }
            #else
            exportName = AttachmentExport.fileName(attachment.name)
            exportDocument = AttachmentDocument(data: data)
            #endif
        case .share:
            #if os(macOS)
            // The share menu reads the copy after it closes; the previous one goes now.
            AttachmentExport.release(shareURL)
            shareURL = AttachmentExport.temporaryCopy(data, name: attachment.name)
            if let shareURL { MacFileSaver.share(shareURL) }
            #else
            shareURL = AttachmentExport.temporaryCopy(data, name: attachment.name)
            #endif
        }
    }

    /// Shows a short confirmation and announces it once.
    private func show(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
        withAnimation { notice = text }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            withAnimation { notice = nil }
        }
    }
}
