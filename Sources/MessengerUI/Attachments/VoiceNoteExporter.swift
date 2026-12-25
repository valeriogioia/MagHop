// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI
#if os(iOS)
import UIKit
import UniformTypeIdentifiers
#endif

// Saving and sharing voice notes (RM-085, `mvp-voice-export-*` boards): the notice before the
// first export, the document picker or the share sheet with one protected temporary copy,
// Saved to Files, and Couldn’t save the voice note with Try again.

/// Whether the message menu opens over the first voice note that can be exported, at launch
/// (`--screen voice-menu`, mock engine, debug screenshots).
@MainActor
enum VoiceMenuScreenshot {
    /// Set at launch; cleared once the menu opened.
    static var isRequested = false
}

/// A request to save or share the original audio of one voice note.
struct VoiceNoteExportRequest: Identifiable, Equatable {
    /// A fresh id per request, so that the same action can be asked for twice.
    let id = UUID()
    /// The message that carries the voice note.
    let message: StoredMessage
    /// The voice note.
    let attachment: StoredAttachment
    /// Save to Files or Share….
    let action: VoiceNoteExport.Action
}

/// The temporary copy being handed to iOS, and what for.
private struct VoiceNoteExportPresentation: Identifiable {
    /// The id of the request.
    var id: UUID { request.id }
    /// The request.
    let request: VoiceNoteExportRequest
    /// The protected temporary copy.
    let url: URL
}

/// Runs voice note exports for a screen: rechecks availability, shows the notice once per
/// identity, stages one protected temporary copy, opens the document picker or the share
/// sheet, and confirms a save only when the picker reported it. The copy to save goes on
/// completion, cancellation or error; the copy shared stays until the next share or the next
/// start of the app (`AttachmentExport.keepShared`).
struct VoiceNoteExporter: ViewModifier {
    @Bindable var model: MessengerModel
    /// Set by the screen to start an export; cleared once it is taken.
    @Binding var request: VoiceNoteExportRequest?
    /// Called with the message id when the export ends, so the screen can return VoiceOver
    /// focus to the note.
    var restoreFocus: ((UUID) -> Void)?

    @ViewState private var staging = VoiceNoteExportStaging()
    @ViewState private var notice: VoiceNoteExportRequest?
    /// The request the notice was shown for, to return focus after Cancel.
    @ViewState private var noticeSource: VoiceNoteExportRequest?
    @ViewState private var continued: VoiceNoteExportRequest?
    @ViewState private var presented: VoiceNoteExportPresentation?
    @ViewState private var failed: VoiceNoteExportRequest?
    @ViewState private var savedShown = false
    /// Identifies the latest confirmation, so an older timer does not hide a newer one.
    @ViewState private var savedToken = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// What ended the presented sheet, read when it is dismissed.
    @ViewState private var outcome: Outcome = .cancelled

    /// How a presented picker or share sheet ended.
    enum Outcome {
        case saved, cancelled, failed
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: request) { _, new in
                guard let new else { return }
                request = nil
                start(new)
            }
            .sheet(item: $notice, onDismiss: noticeDismissed) { pending in
                VoiceNoteExportNoticeSheet {
                    VoiceNoteExportNotice().acknowledge(for: model.ownDestination)
                    continued = pending
                    notice = nil
                } cancel: {
                    notice = nil
                }
            }
            .sheet(item: $presented, onDismiss: presentationDismissed) { presentation in
                presentationView(presentation)
            }
            .alert(
                VoiceNoteExport.failureTitle,
                isPresented: Binding(get: { failed != nil }, set: { if !$0 { failed = nil } }),
                presenting: failed
            ) { request in
                Button("Cancel", role: .cancel) {
                    failed = nil
                    restoreFocus?(request.message.id)
                }
                Button("Try again") {
                    failed = nil
                    open(request)
                }
            } message: { _ in
                Text(VoiceNoteExport.failureText)
            }
            .overlay(alignment: .bottom) {
                if savedShown {
                    Label(VoiceNoteExport.savedText, systemImage: "checkmark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                        .background(Color.black.opacity(0.85), in: Capsule())
                        .padding(.bottom, 90)
                        .transition(.opacity)
                        .accessibilityHidden(true)
                }
            }
            .onDisappear { staging.release() }
    }

    /// The document picker or the share sheet for a staged copy.
    @ViewBuilder
    private func presentationView(_ presentation: VoiceNoteExportPresentation) -> some View {
        #if os(iOS)
        switch presentation.request.action {
        case .saveToFiles:
            DocumentExportPicker(url: presentation.url) { result in
                outcome = result
                presented = nil
            }
            .ignoresSafeArea()
        case .share:
            ActivityShareSheet(file: presentation.url) { _ in
                outcome = .cancelled
                presented = nil
            }
            .presentationDetents([.medium, .large])
        }
        #else
        Text(presentation.url.lastPathComponent)
        #endif
    }

    /// Starts a request: checks the note again and opens the system sheet. The owner chose to
    /// skip the board's one-time notice (17 December 2026), so no sheet comes first.
    private func start(_ request: VoiceNoteExportRequest) {
        guard model.canExportVoiceNote(request.attachment, of: request.message) else { return }
        open(request)
    }

    /// After the notice closes: Continue opens the sheet, Cancel returns to the note.
    private func noticeDismissed() {
        let source = noticeSource
        noticeSource = nil
        if let request = continued {
            continued = nil
            open(request)
        } else if let source {
            restoreFocus?(source.message.id)
        }
    }

    /// Stages the one temporary copy and opens the picker or the share sheet. A copy that
    /// cannot be made shows the failure with Try again.
    private func open(_ request: VoiceNoteExportRequest) {
        guard model.canExportVoiceNote(request.attachment, of: request.message),
              let data = model.attachmentData(request.attachment, of: request.message),
              data.count == request.attachment.size else {
            staging.release()
            if request.action == .saveToFiles { failed = request }
            return
        }
        let name = VoiceNoteExport.suggestedFileName(
            for: request.message, mode: request.attachment.audioMode ?? LXMFAudioMode.custom
        )
        do {
            let url = try staging.stage(data, fileName: name)
            if request.action == .share { AttachmentExport.keepShared(staging.handOver()) }
            outcome = .cancelled
            lastRequest = request
            #if os(macOS)
            exportOnMac(request, url: url, name: name)
            #else
            presented = VoiceNoteExportPresentation(request: request, url: url)
            #endif
        } catch {
            staging.release()
            failed = request
        }
    }

    /// After the picker or the share sheet closes: removes the copy to save, then confirms,
    /// offers Try again, or returns quietly.
    private func presentationDismissed() {
        staging.release()
        guard let request = lastRequest else { return }
        lastRequest = nil
        switch outcome {
        case .saved:
            showSaved()
            restoreFocus?(request.message.id)
        case .failed:
            failed = request
        case .cancelled:
            restoreFocus?(request.message.id)
        }
    }

    #if os(macOS)
    /// Save…: the save panel, where the user chooses the folder; Share…: the share menu at
    /// the pointer.
    private func exportOnMac(_ request: VoiceNoteExportRequest, url: URL, name: String) {
        switch request.action {
        case .saveToFiles:
            Task { @MainActor in
                switch await MacFileSaver.save(contentsOf: url, suggestedName: name) {
                case .saved: outcome = .saved
                case .cancelled: outcome = .cancelled
                case .failed: outcome = .failed
                }
                presentationDismissed()
            }
        case .share:
            lastRequest = nil
            MacFileSaver.share(url)
        }
    }
    #endif

    /// The request of the sheet being dismissed, kept because `presented` is already nil.
    @ViewState private var lastRequest: VoiceNoteExportRequest?

    /// Shows Saved to Files for two seconds and announces it once.
    private func showSaved() {
        AccessibilityNotification.Announcement(VoiceNoteExport.savedText).post()
        savedToken += 1
        let token = savedToken
        withAnimation(reduceMotion ? nil : .default) { savedShown = true }
        // Expires after two seconds whatever redraws or sheets come in between; a newer save
        // restarts the two seconds.
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            guard token == savedToken else { return }
            withAnimation(reduceMotion ? nil : .default) { savedShown = false }
        }
    }
}

/// Before you export (`mvp-voice-export-*`, First export): who controls copies outside the
/// app, Continue and Cancel. It scrolls at large text sizes.
struct VoiceNoteExportNoticeSheet: View {
    let proceed: () -> Void
    let cancel: () -> Void

    @Environment(\.magHopTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ViewState private var contentHeight: CGFloat = 260

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    Text(VoiceNoteExportNotice.title)
                        .font(.title2.weight(theme.titleWeight))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    Button(action: cancel) {
                        Image(systemName: "xmark")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 44, height: 44)
                            .background(.regularMaterial, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close")
                }
                Text(VoiceNoteExportNotice.text)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 8) {
                    MagHopPrimaryButton(title: "Continue", action: proceed)
                    MagHopSecondaryButton(title: "Cancel", action: cancel)
                }
                .padding(.top, 6)
            }
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .padding(.bottom, 16)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(MagHopSurface.group.ignoresSafeArea())
        .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.height(min(contentHeight + 12, 700)), .large])
        .presentationDragIndicator(.visible)
    }
}

#if os(iOS)
/// The system document picker exporting one file as a copy. Reports a save only when the
/// picker returned a destination; cancellation and an empty result are reported as such.
struct DocumentExportPicker: UIViewControllerRepresentable {
    let url: URL
    let finished: (VoiceNoteExporter.Outcome) -> Void

    /// Creates the delegate.
    func makeCoordinator() -> Coordinator {
        Coordinator(finished: finished)
    }

    /// Creates the picker.
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        picker.delegate = context.coordinator
        picker.shouldShowFileExtensions = true
        return picker
    }

    /// Nothing changes after creation.
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    /// Forwards the picker's result once.
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private var finished: ((VoiceNoteExporter.Outcome) -> Void)?

        /// Creates the delegate.
        init(finished: @escaping (VoiceNoteExporter.Outcome) -> Void) {
            self.finished = finished
        }

        /// The copy was written to the chosen folder.
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            report(urls.isEmpty ? .failed : .saved)
        }

        /// The user cancelled.
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            report(.cancelled)
        }

        /// Calls the handler at most once.
        private func report(_ outcome: VoiceNoteExporter.Outcome) {
            let handler = finished
            finished = nil
            handler?(outcome)
        }
    }
}
#endif
