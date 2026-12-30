// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// The user's unsent choices for a report about one destination (`rpReason`, `rpMessage`,
/// `rpSelect`, `rpReview`). Kept while the app runs, also after a failed submission.
public struct ReportDraft: Equatable, Sendable {
    /// The reported `lxmf.delivery` destination.
    public let destination: Data
    /// The id of the submission: kept across explicit retries of unchanged evidence, so a lost
    /// response cannot make two reports, and renewed by any change to the reason, the note or
    /// the selection.
    public private(set) var submissionID = UUID()
    /// The chosen reason; nil until chosen.
    public var reason: ReportReason? {
        didSet { if reason != oldValue { submissionID = UUID() } }
    }
    /// The optional note, as typed.
    public var note = "" {
        didSet { if note != oldValue { submissionID = UUID() } }
    }
    /// The messages explicitly selected for the report.
    public var selectedMessageIDs: Set<UUID> = [] {
        didSet { if selectedMessageIDs != oldValue { submissionID = UUID() } }
    }
    /// Also block: on by default. Applied only after the service accepted the report, and only
    /// when the destination is not blocked yet (an existing block always stays).
    public var alsoBlock = true
    /// The message the report started from (Report message). It is included only after the user
    /// chooses Include this message (`includeHighlightedMessage()`).
    public var highlightedMessageID: UUID?

    /// Creates an empty draft about `destination`.
    public init(destination: Data, highlightedMessageID: UUID? = nil) {
        self.destination = destination
        self.highlightedMessageID = highlightedMessageID
    }

    /// Include this message: adds the highlighted message to the selection.
    public mutating func includeHighlightedMessage() {
        if let highlightedMessageID {
            selectedMessageIDs.insert(highlightedMessageID)
        }
    }

    /// What the message selection says after a chosen message was hidden and taken out.
    public static let hiddenMessageNotice = "A hidden message was removed from your report. Review the report before sending."

    /// Takes out the chosen messages that are hidden in `conversation`, as a contact card that is not
    /// verified. They do not come back by themselves once they can be shown.
    ///
    /// - Returns: Whether one was chosen: the report then needs a new review.
    @discardableResult
    public mutating func removeHiddenMessages(in conversation: [StoredMessage]) -> Bool {
        let hidden = conversation.filter { !$0.canBeEvidence && selectedMessageIDs.contains($0.id) }.map(\.id)
        guard !hidden.isEmpty else { return false }
        selectedMessageIDs.subtract(hidden)
        return true
    }

    /// Whether the review can be prepared: a reason is chosen and the note fits.
    public var canReview: Bool {
        reason != nil && note.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count <= AbuseReport.maximumNoteLength
    }
}

/// Where a report's submission stands (`rpReview`, `rpBlocked`, `rpSubmitting`, `rpSent`,
/// `rpFailed`, `rpOffline`).
public enum ReportSubmissionState: Equatable, Sendable {
    /// Not submitted yet.
    case idle
    /// In flight: keep the review visible, disable editing and Submit report.
    case submitting
    /// The service accepted the report. `block` is the outcome of a newly requested Also block:
    /// nil when none was requested or the destination was already blocked. A failed block is
    /// shown separately, with a retry for the block only (`retryBlockAfterReport(about:)`).
    case submitted(ReportReceipt, block: BlockChangeResult?)
    /// The report was not accepted; the draft is kept. Offer Try again, Review report and, when
    /// not blocked, Block now.
    case failed(ReportSubmissionError)
}

/// Reporting in the app model (RM-064): a report is built locally from the reason, the optional
/// note and the explicitly selected messages, shown in full, and submitted to MagHop support
/// with one tap. See docs/blocking.md for the API contract and the board mapping.
extension MessengerModel {
    /// The draft about `destination`: the existing one (drafts are preserved), or a new one.
    /// Starting from a held message (Report message) highlights it without selecting it.
    public func startReport(about destination: Data, message: UUID? = nil) -> ReportDraft {
        var draft = reportDrafts[destination] ?? ReportDraft(destination: destination)
        if let message {
            draft.highlightedMessageID = message
        }
        reportDrafts[destination] = draft
        if case .submitted = reportStates[destination] {
            reportStates[destination] = nil
        }
        return draft
    }

    /// Keeps the user's changes to a draft, without the chosen messages that are hidden. Ignored
    /// while that report is being submitted.
    ///
    /// - Returns: false when a hidden message was taken out: show the selection again, and submit only
    ///   after a new review.
    @discardableResult
    public func updateReportDraft(_ draft: ReportDraft) -> Bool {
        guard reportStates[draft.destination] != .submitting else { return true }
        var kept = draft
        let isChanged = kept.removeHiddenMessages(in: messages(with: draft.destination))
        reportDrafts[draft.destination] = kept
        return !isChanged
    }

    /// Cancel: forgets the draft about `destination`. The block state is unchanged.
    public func discardReportDraft(about destination: Data) {
        guard reportStates[destination] != .submitting else { return }
        reportDrafts[destination] = nil
        reportStates[destination] = nil
    }

    /// The messages that can be selected for a report about `destination`: those received from
    /// it, oldest first. Those that cannot be evidence (`StoredMessage.canBeEvidence`) are among them, to
    /// be shown as hidden and without a choice.
    public func reportableMessages(about destination: Data) -> [StoredMessage] {
        messages(with: destination).filter { $0.direction == .inbound }
    }

    /// The report the review shows for the draft about `destination`, exactly as it would be
    /// sent now.
    public func reviewReport(about destination: Data) -> Result<AbuseReport, ReportBuildError> {
        guard let draft = reportDrafts[destination] else { return .failure(.missingReason) }
        do {
            return .success(try ReportBuilder.build(draft, conversation: messages(with: destination), createdAt: now()))
        } catch {
            return .failure(error)
        }
    }

    /// The review text for the draft about `destination`, with the reporter's own address.
    public func reportPreviewText(about destination: Data) -> String? {
        guard case .success(let report) = reviewReport(about: destination) else { return nil }
        return ReportPreview.text(of: report, reporterAddress: ownDestination)
    }

    /// Submit report (or Try again): submits the reviewed draft once. Confirms only after the
    /// service accepted it; then the draft is cleared and a newly requested Also block is applied.
    /// A failure keeps the draft and the block state. Never retries in the background; a second
    /// call while one is in flight is ignored.
    @discardableResult
    public func submitReport(about destination: Data) async -> ReportSubmissionState {
        if reportStates[destination] == .submitting {
            return .submitting
        }
        guard let draft = reportDrafts[destination] else { return reportStates[destination] ?? .idle }
        let report: AbuseReport
        switch reviewReport(about: destination) {
        case .success(let built):
            report = built
        case .failure(.hiddenMessage):
            // It was hidden after the review: nothing goes out until the user reviewed the rest.
            reportDrafts[destination]?.removeHiddenMessages(in: messages(with: destination))
            reportStates[destination] = nil
            return .idle
        case .failure(let error):
            let submissionError: ReportSubmissionError
            if case .tooLarge = error {
                submissionError = .tooLarge
            } else {
                submissionError = .invalid
            }
            let state = ReportSubmissionState.failed(submissionError)
            reportStates[destination] = state
            return state
        }
        reportStates[destination] = .submitting
        let submitter = reportSubmitter
        let receipt: ReportReceipt
        do {
            receipt = try await submitter.submit(report)
        } catch {
            let state = ReportSubmissionState.failed(error)
            reportStates[destination] = state
            return state
        }
        reportDrafts[destination] = nil
        var blockResult: BlockChangeResult?
        if draft.alsoBlock, !isBlocked(destination) {
            blockResult = await block(destination)
        }
        let state = ReportSubmissionState.submitted(receipt, block: blockResult)
        reportStates[destination] = state
        return state
    }

    /// Retries a local block that failed after the service accepted the report. The report is
    /// not sent again.
    @discardableResult
    public func retryBlockAfterReport(about destination: Data) async -> BlockChangeResult {
        let result = await block(destination)
        if case .submitted(let receipt, _) = reportStates[destination] {
            reportStates[destination] = .submitted(receipt, block: result)
        }
        return result
    }

    /// Block now, after a failed submission: blocks at once, independently of the report, and
    /// keeps the unsent draft. Cancelling the report later leaves this block in place.
    @discardableResult
    public func blockNowAfterFailedReport(about destination: Data) async -> BlockChangeResult {
        await block(destination)
    }

    /// Done on the confirmation: forgets the result.
    public func finishReport(about destination: Data) {
        if case .submitted = reportStates[destination] {
            reportStates[destination] = nil
        }
    }
}
