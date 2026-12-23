// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if DEBUG
import Foundation
import MessengerCore
import RNSKit

/// The Shared in chat states that `--screen` opens with the mock engine, for screenshots of the
/// `mvp-shared-chat-*` and `mvp-shared-files-*` boards. Each adds Maya Chen's sample
/// conversation (`DemoSharedItems`) and opens it.
enum SharedScreenshot: String, CaseIterable {
    /// Maya's contact details with the Shared in chat row.
    case entry = "shared-entry"
    /// The Photos category.
    case photos = "shared-photos"
    /// The Files category.
    case files = "shared-files"
    /// The Voice notes category.
    case voiceNotes = "shared-voice"
    /// The Links category.
    case links = "shared-links"
    /// The empty collection of a new conversation.
    case empty = "shared-empty"
    /// A photo's details.
    case photo = "shared-photo"
    /// A link's review.
    case link = "shared-link"
    /// The TXT preview.
    case text = "shared-txt"
    /// The PDF preview.
    case pdf = "shared-pdf"
    /// The audio file player.
    case audio = "shared-audio"
    /// Metadata only (GPX).
    case details = "shared-details"
    /// File no longer on this device.
    case missing = "shared-missing"
    /// The question before the PDF opens, with Maya not in Contacts.
    case warning = "shared-warning"
    /// Opening… for the PDF, held.
    case opening = "shared-opening"
    /// Couldn’t open this file (GPX).
    case failed = "shared-failed"

    /// Sam, the new conversation without shared items.
    static let sam = Data(hex: "5a3d0c1e9b7f40a2b6c81d2e3f405162")!

    /// The state named by a `--screen` value, if any.
    init?(screen: String?) {
        guard let screen, let value = SharedScreenshot(rawValue: screen) else { return nil }
        self = value
    }

    /// What the file does once it was read.
    var fileAction: FileScreenshot.Action? {
        switch self {
        case .warning: .quickLook
        case .opening: .hold
        case .failed: .fail
        default: nil
        }
    }

    /// Saves Maya as a contact, except for the question about her.
    @MainActor
    func prepare(_ model: MessengerModel) {
        if self != .warning { ContactsModel.shared(for: model).save(DemoSharedItems.maya) }
    }

    /// Adds Sam with one text message, for the empty collection.
    static func seedEmpty(_ store: MessengerStore, now: Date) {
        guard store.messages(with: sam).isEmpty else { return }
        _ = store.recordAnnouncement(PeerAnnouncement(
            destination: sam, displayName: "Sam Rivera", identityHash: Data(repeating: 0x5A, count: 16),
            heardAt: now.addingTimeInterval(-120), hops: 2, rawPacket: Data("mock-announce".utf8) + sam
        ))
        _ = store.addInbound(InboundMessage(
            messageHash: Data(repeating: 0x5A, count: 32), source: sam, sentAt: now.addingTimeInterval(-300),
            receivedAt: now.addingTimeInterval(-298), title: "", content: "Hi! Nice to meet you.", signature: .valid,
            route: .direct
        ), read: true)
    }

    /// The screens to open at launch.
    @MainActor
    func path(model: MessengerModel) -> [MainRoute] {
        let maya = DemoSharedItems.maya
        let base: [MainRoute] = [.chat(maya), .contact(maya)]
        switch self {
        case .entry: return base
        case .photos: return base + [.sharedInChat(maya, .photos)]
        case .files: return base + [.sharedInChat(maya, .files)]
        case .voiceNotes: return base + [.sharedInChat(maya, .voiceNotes)]
        case .links: return base + [.sharedInChat(maya, .links)]
        case .empty: return [.chat(Self.sam), .contact(Self.sam), .sharedInChat(Self.sam, .photos)]
        case .photo: return item(in: model, category: .photos, base: base)
        case .link: return item(in: model, category: .links, base: base)
        case .text: return file(DemoSharedItems.Name.hikingNotes, model: model, base: base)
        case .pdf, .warning, .opening: return file(DemoSharedItems.Name.trailMap, model: model, base: base)
        case .audio: return file(DemoSharedItems.Name.fieldRecording, model: model, base: base)
        case .details, .failed: return file(DemoSharedItems.Name.northRidge, model: model, base: base)
        case .missing: return file(DemoSharedItems.Name.tripDocuments, model: model, base: base)
        }
    }

    /// The path to the newest item of a category: its message is the newest with such an item.
    @MainActor
    private func item(in model: MessengerModel, category: SharedCategory, base: [MainRoute]) -> [MainRoute] {
        let maya = DemoSharedItems.maya
        let wanted: (StoredMessage) -> Bool = category == .links
            ? { $0.text.contains("https://") }
            : { $0.attachments?.first?.kind == .image }
        guard let message = model.messages(with: maya).last(where: wanted) else { return base }
        let index = category == .links ? (message.attachments?.count ?? 0) : 0
        return base + [.sharedInChat(maya, category), .sharedItem(maya, SharedItemID(messageID: message.id, index: index))]
    }

    /// The path to the details of the sample file named `name`.
    @MainActor
    private func file(_ name: String, model: MessengerModel, base: [MainRoute]) -> [MainRoute] {
        let maya = DemoSharedItems.maya
        guard let message = model.messages(with: maya).first(where: { $0.attachments?.first?.name == name }) else { return base }
        return base + [.sharedInChat(maya, .files), .sharedItem(maya, SharedItemID(messageID: message.id, index: 0))]
    }
}
#endif
