// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import RNSKit

/// The block, report, help and mute states that `--screen` opens with the mock engine, for
/// screenshots (RM-064). Each one adds Luca, an unsaved sender with three received messages
/// (14:02, 14:04 and 14:06 in the boards; relative to launch here), to the demo network.
enum SafetyScreenshot: String, CaseIterable {
    /// Luca's conversation with the first-contact banner (`blStranger`).
    case chat = "safety-chat"
    /// Chats with Luca's row, muted rows marked (`blChats`).
    case chats = "safety-chats"
    /// Block Luca? over the conversation (`blConfirm`).
    case blockConfirm = "safety-block"
    /// Delete chat with Luca? over the conversation (`blDelete`).
    case deleteConfirm = "safety-delete"
    /// Luca blocked: the read-only conversation with the Unblock footer (`blBlocked`).
    case blockedChat = "safety-blocked-chat"
    /// Luca's contact details with the Safety section (`blContact`).
    case contact = "safety-contact"
    /// Luca saved and blocked: the blocked contact details (`blDetail`).
    case blockedContact = "safety-blocked-contact"
    /// Luca saved and blocked: New chat keeps the row visible and marked (`bcNew`).
    case newChat = "safety-new-chat"
    /// Report this message? from the held 14:04 message (`rpMessage`).
    case reportMessage = "report-message"
    /// Report Luca: reason and note (`rpReason`).
    case reportReason = "report-reason"
    /// Include messages? (`rpSelect`).
    case reportSelect = "report-select"
    /// Review report with Also block (`rpReview`).
    case reportReview = "report-review"
    /// Review report of a blocked contact (`rpBlocked`).
    case reportBlocked = "report-blocked"
    /// Submitting… (`rpSubmitting`): the mock service does not answer.
    case reportSubmitting = "report-submitting"
    /// Couldn't submit report (`rpFailed`): the mock service is unavailable.
    case reportFailed = "report-failed"
    /// You're offline (`rpOffline`).
    case reportOffline = "report-offline"
    /// Report submitted, with Luca blocked by Also block (`rpSent`).
    case reportSent = "report-sent"
    /// Settings → Privacy → Blocked contacts with Luca (`bcList`).
    case blockedList = "blocked-contacts"
    /// Blocked contacts, empty (`bcEmpty`).
    case blockedEmpty = "blocked-empty"
    /// Block by address, empty (`bcAdd`).
    case blockAddress = "block-address"
    /// Block by address with 31 digits (`bcInvalid`).
    case blockAddressInvalid = "block-address-invalid"
    /// Block this address? (`bcConfirm`).
    case blockAddressConfirm = "block-address-confirm"
    /// Settings → Help (`brHelp`).
    case help = "help"
    /// Settings → Help → Report a problem (`brProblem`).
    case reportProblem = "report-problem"
    /// Chats with Luca's conversation muted (no board: built from the same system).
    case muted = "safety-muted"

    /// Luca's address, as in the boards.
    static let luca = Data(hex: "aa3c019c09144e539445e8027a3a8217")!
    /// The address of the Block by address samples.
    static let pastedAddress = "ac49a754b056d8421c643ec1c0c13bfe"
    #if DEBUG
    /// Luca's three messages, oldest first, with their minutes before launch.
    static let messages: [(text: String, minutesAgo: Int)] = [
        ("Hey, are you there?", 4),
        ("Take a look at this offer.", 2),
        ("I can send you the details.", 0),
    ]
    #endif

    /// The state named by a `--screen` value, if any.
    init?(screen: String?) {
        guard let screen, let value = SafetyScreenshot(rawValue: screen) else { return nil }
        self = value
    }

    /// Whether Luca is blocked at launch.
    var blocksLuca: Bool {
        switch self {
        case .blockedChat, .blockedContact, .newChat, .reportBlocked, .blockedList: return true
        default: return false
        }
    }

    /// Whether Luca is a saved contact at launch.
    var savesLuca: Bool {
        self == .blockedContact || self == .newChat
    }

    /// Whether the screen is a step of the report flow, opened over Luca's conversation.
    var reportStep: ReportFlowView.Step? {
        switch self {
        case .reportMessage: return .message
        case .reportReason: return .reason
        case .reportSelect: return .select
        case .reportReview, .reportBlocked, .reportSubmitting, .reportFailed, .reportOffline, .reportSent: return .review
        default: return nil
        }
    }

    /// Whether the report flow submits at once (the outcome screens).
    var submitsReport: Bool {
        switch self {
        case .reportSubmitting, .reportFailed, .reportOffline, .reportSent: return true
        default: return false
        }
    }

    #if DEBUG
    /// The submitter of the mock run: it never sends anything.
    var reportSubmitter: any ReportSubmitting {
        switch self {
        case .reportSubmitting: return StalledReportSubmitter()
        case .reportFailed: return MockReportSubmitter(outcomes: [.unavailable])
        case .reportOffline: return MockReportSubmitter(outcomes: [.offline])
        default: return MockReportSubmitter()
        }
    }
    #endif

    /// The screens under the root at launch.
    var path: [MainRoute] {
        let luca = Self.luca
        switch self {
        case .chats, .muted: return []
        case .chat, .blockConfirm, .deleteConfirm, .blockedChat: return [.chat(luca)]
        case .contact, .blockedContact: return [.chat(luca), .contact(luca)]
        case .newChat: return [.newChat]
        case .blockedList, .blockedEmpty: return [.settings, .privacy, .blockedContacts]
        case .blockAddress, .blockAddressInvalid, .blockAddressConfirm: return [.settings, .privacy, .blockedContacts, .blockByAddress]
        case .help: return [.settings, .help]
        case .reportProblem: return [.settings, .help, .reportProblem]
        default: return [.chat(luca)]
        }
    }

    /// The confirmation the conversation opens at launch, if any.
    var chatRequest: SafetyRequest? {
        switch self {
        case .blockConfirm: return .block(Self.luca)
        case .deleteConfirm: return .deleteChat(Self.luca)
        default: return nil
        }
    }

    /// The text Block by address starts with.
    var addressText: String? {
        switch self {
        case .blockAddressInvalid: return String(Self.pastedAddress.dropLast())
        case .blockAddressConfirm: return Self.pastedAddress
        default: return nil
        }
    }

    #if DEBUG
    /// Adds Luca and his messages to a mock store, once.
    static func seed(_ store: MessengerStore, now: Date) {
        guard store.messages(with: luca).isEmpty else { return }
        store.recordAnnouncement(PeerAnnouncement(
            destination: luca, displayName: "Luca", identityHash: Data(repeating: 0xAA, count: 16),
            heardAt: now.addingTimeInterval(-300), hops: 2, rawPacket: Data("mock-announce".utf8) + luca
        ))
        for (index, message) in messages.enumerated() {
            let sentAt = now.addingTimeInterval(TimeInterval(-message.minutesAgo * 60))
            store.addInbound(InboundMessage(
                messageHash: Data("safety-\(index)".utf8) + Data(repeating: 0, count: 24),
                source: luca, sentAt: sentAt, receivedAt: sentAt.addingTimeInterval(2), title: "",
                content: message.text, signature: .valid, route: .direct
            ), read: true)
        }
    }

    /// Applies the launch state to the model: the block and the saved contact.
    @MainActor
    func prepare(_ model: MessengerModel) async {
        if savesLuca {
            ContactsModel.shared(for: model).save(Self.luca)
        }
        if blocksLuca {
            await model.block(Self.luca)
        }
        if self == .muted {
            model.setMuted(true, for: Self.luca)
        }
    }
    #endif
}

#if DEBUG
/// A report service that never answers, for the Submitting… screenshot. Sends nothing.
struct StalledReportSubmitter: ReportSubmitting {
    /// Waits until cancelled.
    func submit(_ report: AbuseReport) async throws(ReportSubmissionError) -> ReportReceipt {
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        throw .cancelled
    }
}
#endif
