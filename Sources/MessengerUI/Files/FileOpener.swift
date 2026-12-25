// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import Observation
import SwiftUI
#if os(macOS)
import AppKit
#else
import QuickLook
#endif

/// Opens one file from File details: reads the local copy, asks "Open this file?" when it must,
/// and hands a copy to Quick Look or, on the Mac, to the default app. Nothing opens without the
/// user's action, and MagHop never runs or installs a file itself.
@MainActor
@Observable
final class FileOpener {
    /// Who opens the file.
    enum Target {
        /// The system viewer: Open on iPhone and iPad, Space on the Mac.
        case quickLook
        /// The app the Mac opens such files with: Open on the Mac.
        case defaultApp

        /// What the Open button asks for on this device.
        static var primary: Target {
            #if os(macOS)
            .defaultApp
            #else
            .quickLook
            #endif
        }
    }

    let model: MessengerModel
    let message: StoredMessage
    let attachment: StoredAttachment

    /// What the screen shows and offers.
    private(set) var state: FileDetailsState = .loading
    /// The type and the risks, once the copy was read.
    private(set) var inspection: FileInspection?
    /// The checked inline preview; `.details` when there is none, or while the question about an
    /// unknown sender is open.
    private(set) var preview: SharedFilePreview = .details
    /// The question on screen.
    private(set) var question: FileOpenQuestion?
    /// The copy in Quick Look; the system sets it to nil when the viewer closes.
    var quickLookFile: URL? {
        didSet { if quickLookFile != oldValue { AttachmentExport.release(oldValue) } }
    }

    /// The digest of the copy that `inspection` and `preview` describe.
    @ObservationIgnored private var shownDigest: Data?
    /// What the question is about: exactly these bytes open after Open.
    @ObservationIgnored private var asked: (copy: FileCopy, target: Target)?
    /// The running read or handoff.
    @ObservationIgnored private var work: Task<Void, Never>?

    /// Creates the opener of `attachment`.
    init(model: MessengerModel, message: StoredMessage, attachment: StoredAttachment) {
        self.model = model
        self.message = message
        self.attachment = attachment
    }

    /// The name of the sender, "You" for our files.
    var sender: String {
        message.direction == .outbound ? "You" : model.titleName(message.peer)
    }

    // MARK: - Reading

    /// Reads the copy and decides what to show. Later calls, when the screen comes back, only
    /// check that the copy is still here and keep a failure on screen.
    func load() async {
        let notice = SignatureNotice(message)
        guard notice == .none else {
            state = .unverified(notice)
            return
        }
        guard state == .loading else {
            checkCopy()
            return
        }
        guard let copy = await read() else {
            if !Task.isCancelled { state = .missing }
            return
        }
        guard !Task.isCancelled else { return }
        inspection = copy.inspection
        shownDigest = copy.digest
        await decidePreview(copy)
        if state == .loading { state = .ready }
        #if DEBUG
        if FileScreenshot.action != nil {
            // The view can be replaced while the Mac window sets up: act in the one that stays.
            try? await Task.sleep(for: .seconds(1))
        }
        if !Task.isCancelled, let action = FileScreenshot.action {
            FileScreenshot.action = nil
            switch action {
            case .quickLook: open(.quickLook)
            case .open: open(.primary)
            case .hold: state = .opening
            case .fail: state = .failed
            case .lose:
                if let url = model.attachmentURL(attachment, of: message) { try? FileManager.default.removeItem(at: url) }
                open(.primary)
            }
        }
        #endif
    }

    /// Whether the complete copy is still on this device, asked before Save and Share… and when
    /// the screen comes back. When it is gone the screen turns to the missing state.
    @discardableResult
    func checkCopy() -> Bool {
        switch state {
        case .missing, .unverified: return false
        case .loading, .opening: return true
        case .ready, .failed: break
        }
        // The question is about bytes that were read already.
        if question != nil || model.hasLocalCopy(attachment, of: message) { return true }
        loseCopy()
        return false
    }

    /// Shows that the copy is gone or damaged. What an earlier read found goes with it: only the
    /// name, the stored size and the sender stay.
    private func loseCopy() {
        inspection = nil
        preview = .details
        shownDigest = nil
        VoiceNotePlayer.shared.stop(key: AudioFileBubbleContent.key(for: attachment))
        state = .missing
        announceNotice()
    }

    /// Reads the copy off the main actor.
    private func read() async -> FileCopy? {
        let record = attachment, url = model.attachmentURL(attachment, of: message)
        return await Task.detached(priority: .userInitiated) { FileCopy(record, at: url) }.value
    }

    /// The question about a copy, or nil when it needs none or the user already agreed to it.
    private func question(about copy: FileCopy) -> FileOpenQuestion? {
        guard !model.fileOpenApprovals.isApproved(digest: copy.digest, messageID: message.id, attachmentID: attachment.id) else { return nil }
        return FileOpenQuestion(
            name: attachment.name, inspection: copy.inspection, sender: sender, isSenderKnown: model.isKnownSender(of: message),
            isSenderBlocked: model.isBlocked(message.peer)
        )
    }

    /// Checks the inline preview of a passive file, unless the user must agree to open it first.
    private func decidePreview(_ copy: FileCopy) async {
        guard copy.inspection.risks.isEmpty, question(about: copy) == nil else { return }
        let record = attachment
        let decided = await Task.detached(priority: .userInitiated) { SharedFilePreview.decide(record, data: copy.data) }.value
        // The copy can have been lost or replaced meanwhile.
        if shownDigest == copy.digest { preview = decided }
    }

    // MARK: - Opening

    /// Opens the file with `target`, after the question when one applies. A second request while
    /// one runs does nothing.
    func open(_ target: Target) {
        guard state.offersOpen, work == nil, question == nil, quickLookFile == nil else { return }
        work = Task {
            // The stored file can have changed since the screen appeared.
            let copy = await read()
            guard !Task.isCancelled else { return }
            work = nil
            guard let copy else {
                loseCopy()
                return
            }
            let isReplaced = copy.digest != shownDigest
            inspection = copy.inspection
            shownDigest = copy.digest
            if isReplaced { preview = .details }
            if let question = question(about: copy) {
                // The content stays hidden until the user agrees.
                preview = .details
                asked = (copy, target)
                self.question = question
            } else {
                handOff(copy, to: target)
                if isReplaced { await decidePreview(copy) }
            }
        }
    }

    /// Open in the question: remembers the answer for these bytes and opens them.
    func confirm() {
        guard let asked else { return }
        self.asked = nil
        question = nil
        // When the answer cannot be saved the question comes again next time.
        try? model.fileOpenApprovals.approve(digest: asked.copy.digest, messageID: message.id, attachmentID: attachment.id)
        handOff(asked.copy, to: asked.target)
        Task { await decidePreview(asked.copy) }
    }

    /// Cancel or Escape in the question: the file stays closed and the question armed.
    func declineQuestion() {
        asked = nil
        question = nil
    }

    /// Ends a pending presentation: Back, or Cancel beside Opening….
    func cancel() {
        work?.cancel()
        work = nil
        declineQuestion()
        if state == .opening { state = .ready }
    }

    /// Hands `copy` to the system.
    private func handOff(_ copy: FileCopy, to target: Target) {
        state = .opening
        VoiceNotePlayer.shared.stop(key: AudioFileBubbleContent.key(for: attachment))
        AccessibilityNotification.Announcement(FileDetailsText.spokenOpening(attachment.name)).post()
        let name = attachment.name
        work = Task {
            let file = await Task.detached(priority: .userInitiated) { try? AttachmentExport.openingCopy(copy.data, name: name) }.value
            guard !Task.isCancelled else {
                AttachmentExport.release(file)
                return
            }
            let isOpen: Bool
            if let file {
                isOpen = await present(file, with: target)
            } else {
                isOpen = false
            }
            guard !Task.isCancelled else { return }
            work = nil
            if isOpen {
                state = .ready
            } else {
                AttachmentExport.release(file)
                state = .failed
                announceNotice()
            }
        }
    }

    /// Reads the notice of the state once. The focus moves at the same time, to Share… after a
    /// failure, and must not cut it off.
    private func announceNotice() {
        guard let notice = state.spokenNotice else { return }
        var text = AttributedString(notice)
        text.accessibilitySpeechAnnouncementPriority = .high
        AccessibilityNotification.Announcement(text).post()
    }

    /// Asks the system to show `file`. Returns false when it has nothing that opens it.
    private func present(_ file: URL, with target: Target) async -> Bool {
        #if os(macOS)
        if target == .defaultApp {
            let workspace = NSWorkspace.shared
            guard workspace.urlForApplication(toOpen: file) != nil else { return false }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.addsToRecentItems = false
            return (try? await workspace.open(file, configuration: configuration)) != nil
        }
        #else
        guard QLPreviewController.canPreview(file as NSURL) else { return false }
        #endif
        quickLookFile = file
        return true
    }
}
