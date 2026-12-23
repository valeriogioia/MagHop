// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if DEBUG
import Foundation
import MessengerCore

/// The File details states that `--screen` opens with the mock engine, for screenshots of the
/// `mvp-file-open-*`, `mvp-file-safety-*` and `mvp-file-menu-*` boards. Each adds one
/// conversation (`DemoFiles`) and opens it at the state.
@MainActor
enum FileScreenshot: String, CaseIterable {
    /// File details of a Word document.
    case details = "file-details"
    /// The inline PDF.
    case preview = "file-preview"
    /// The inline text.
    case text = "file-text"
    /// The inline audio player.
    case audio = "file-audio"
    /// The question about a sender outside Contacts.
    case warningSender = "file-warning-sender"
    /// The question about a script from a contact.
    case warningScript = "file-warning-script"
    /// The question about a profile from a sender outside Contacts.
    case warningBoth = "file-warning-both"
    /// Opening…, held.
    case opening = "file-opening"
    /// Quick Look over File details.
    case viewer = "file-viewer"
    /// Open pressed on a text file: Quick Look, or the default app on the Mac.
    case open = "file-open"
    /// Couldn’t open this file.
    case failed = "file-failed"
    /// File no longer on this device.
    case missing = "file-missing"
    /// A long name.
    case longName = "file-long-name"
    /// The message menu of one file.
    case menu = "file-menu"
    /// The message menu of one file, scrolled to its last actions where it scrolls.
    case menuEnd = "file-menu-end"
    /// The message menu of several files.
    case filesMenu = "files-menu"
    /// The Files list.
    case list = "files-list"
    /// The Files list with one file gone.
    case listMissing = "files-list-missing"
    /// A file chosen from the list.
    case picked = "files-picked"
    /// The file of the list that is gone.
    case pickedMissing = "files-picked-missing"
    /// A file whose copy goes after it was read, just before Open.
    case lost = "file-lost"

    /// What a file does once it was read, instead of waiting for the user.
    enum Action {
        /// Ask for Quick Look: Open on iPhone and iPad, Space on the Mac.
        case quickLook
        /// Press Open.
        case open
        /// Stay at Opening….
        case hold
        /// Fail to open.
        case fail
        /// Lose the copy, then press Open.
        case lose
    }

    /// The state to open, until it was opened.
    static var requested: FileScreenshot?
    /// The action of the first file that is read, until it was taken.
    static var action: Action?

    /// Whether a menu that scrolls opens at its last action.
    static var showsMenuEnd = false

    /// The state named by a `--screen` value, if any.
    init?(screen: String?) {
        guard let screen, let value = FileScreenshot(rawValue: screen) else { return nil }
        self = value
    }

    /// The sender of the files.
    var peer: Data {
        self == .warningSender || self == .warningBoth ? DemoFiles.alex : DemoFiles.maya
    }

    /// Whether the state is the message menu.
    private var isMenu: Bool { self == .menu || self == .menuEnd || self == .filesMenu }

    /// The files of the message.
    private var samples: [DemoFiles.Sample] {
        switch self {
        case .details, .warningSender, .opening, .viewer, .missing, .lost, .menu: [.plan]
        case .preview, .menuEnd: [.map]
        case .text, .open: [.notes]
        case .audio: [.recording]
        case .warningScript: [.script]
        case .warningBoth: [.profile]
        case .failed: [.route]
        case .longName: [.longPlan]
        case .filesMenu, .list, .listMissing, .picked, .pickedMissing: [.plan, .map, .route]
        }
    }

    /// Adds the conversation and arms the state.
    func seed(_ store: MessengerStore, now: Date) {
        DemoFiles.seed(store, samples: samples, from: peer, missing: [.missing, .listMissing, .pickedMissing].contains(self), now: now)
        Self.requested = self
        switch self {
        case .warningSender, .warningScript, .warningBoth, .viewer: Self.action = .quickLook
        case .open: Self.action = .open
        case .opening: Self.action = .hold
        case .failed: Self.action = .fail
        case .lost: Self.action = .lose
        case .menuEnd: Self.showsMenuEnd = true
        default: break
        }
    }

    /// Saves Maya as a contact.
    func prepare(_ model: MessengerModel) {
        ContactsModel.shared(for: model).save(DemoFiles.maya)
    }

    /// The sheet to open over `messages`, once; nil when another state or none was asked for.
    static func takeSheet(_ messages: [StoredMessage]) -> FilesPresentation? {
        guard let screen = requested, !screen.isMenu, let message = messages.last(where: { $0.attachments?.isEmpty == false }) else { return nil }
        requested = nil
        let files = FileExport.files(of: message)
        switch screen {
        case .list, .listMissing:
            return FilesPresentation(message: message, attachment: nil)
        case .picked:
            return FilesPresentation(message: message, attachment: nil, picked: files.dropFirst().first)
        case .pickedMissing:
            return FilesPresentation(message: message, attachment: nil, picked: files.first)
        default:
            return files.first.map { FilesPresentation(message: message, attachment: $0) }
        }
    }

    /// Whether the menu of `message` opens at launch, once.
    static func takeMenu(_ message: StoredMessage) -> Bool {
        guard requested?.isMenu == true, message.attachments?.isEmpty == false else { return false }
        requested = nil
        return true
    }
}
#endif
