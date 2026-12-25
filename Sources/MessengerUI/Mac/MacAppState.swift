// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import AppKit
import MessengerCore
import Observation
import UserNotifications

/// What the Mac app's scenes share: the model of the main window, so that the Settings
/// window and the menu commands act on the same identity, and the commands the menus send
/// to the main window.
///
/// The main window publishes its model here once it is ready; the Settings window shows a
/// placeholder until then. Commands are counters, so that every menu choice is a change the
/// window observes, even when the same command is chosen twice.
@MainActor
@Observable
public final class MacAppState {
    /// The state of the running app.
    public static let shared = MacAppState()

    /// The model of the main window, once loaded; nil during the setup's identity choice.
    public internal(set) var model: MessengerModel?
    /// The launch options of the main window.
    var options = MessengerLaunchOptions.current
    /// The Keychain item of the identity, for Back up identity in Settings.
    var identityStore: IdentityStore?
    /// Whether the first-launch setup is on screen, which disables the chat commands.
    var isOnboarding = false
    /// Whether a sheet covers the main window, which suspends the chat shortcuts.
    var isSheetPresented = false
    /// Whether a conversation is selected in the main window.
    var hasSelection = false
    /// Whether the main window itself is the key window: false with Settings or a sheet of
    /// its own (photo viewer, file panel) in front, so a shortcut never edits a hidden thread.
    var isMainWindowKey = true
    /// Whether the chats list is shown, for the Hide Sidebar / Show Sidebar title.
    var isSidebarShown = true
    /// The search of the active peers or of Contacts in the key window, which ⌘F focuses; nil
    /// while the key window shows none.
    private(set) var peerSearch: MacPeerSearchTarget?
    /// The last Show in chat request for the main window, with a sequence number.
    private(set) var messageRequest: (destination: Data, messageID: UUID, sequence: Int)?
    /// The last Contact details request for the main window, with a sequence number.
    private(set) var contactRequest: (destination: Data, sequence: Int)?

    /// The last request for New chat with the words of a search, with a sequence number.
    private(set) var newChatRequest: (search: NewChatSearch, sequence: Int)?

    /// The last command a menu sent to the main window, with a sequence number.
    private(set) var command: (kind: MacCommand, sequence: Int)?
    /// The settings pane to show when the Settings window opens.
    var settingsPane: MacSettingsPane = .profile
    /// Screens to open over `settingsPane` when Settings next shows (Back up identity after
    /// a PIN recovery); cleared once applied.
    var settingsPathRequest: [MainRoute]?

    /// Opens (or raises) the main window through the scene's `openWindow` action; set by the
    /// menu commands, which exist while the app runs, also with every window closed.
    @ObservationIgnored var openMainWindowAction: (() -> Void)?
    /// Whether the open conversation of the main window is in sight: MagHop is active and the
    /// main window is open, not minimized and not covered (audit 02).
    @ObservationIgnored private(set) var isConversationVisible = true

    /// Creates the state.
    init() {}

    /// Brings the main window forward (audit 02): opens it when it was closed, restores it
    /// when it was minimized, and makes it key, so a notification click or Message from
    /// Settings shows the thread.
    func bringMainWindowForward() {
        openMainWindowAction?()
        NSApp.activate()
        if let window = Self.mainWindow {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        }
    }

    /// The main conversation window, when it is open (minimized included).
    static var mainWindow: NSWindow? {
        NSApp.windows.first { window in
            window.canBecomeMain && isMainWindow(window) && (window.isVisible || window.isMiniaturized)
        }
    }

    /// Re-evaluates whether the open conversation is in sight, and tells the model when that
    /// changes: only a conversation the user can see marks its new messages read, so
    /// activating MagHop through Settings, or with the main window minimized or closed, leaves
    /// them unread (audit 02).
    func updateConversationVisibility() {
        guard let model else { return }
        let visible: Bool
        if NSApp.isActive, let window = Self.mainWindow {
            visible = window.isVisible && !window.isMiniaturized && window.occlusionState.contains(.visible)
        } else {
            visible = false
        }
        guard visible != isConversationVisible else { return }
        isConversationVisible = visible
        if visible {
            model.showConversationOnScreenAgain()
        } else {
            model.hideConversationOnScreen()
        }
    }

    /// How an alert shows while MagHop is active: not at all when the main window is in sight,
    /// and as a banner, in Notification Center and with its sound when it is not.
    static func alertOptions(isConversationVisible: Bool) -> UNNotificationPresentationOptions {
        isConversationVisible ? [] : [.banner, .list, .sound, .badge]
    }

    /// Asks the main window to open `destination` at `messageID` (Show in chat).
    func showMessage(_ messageID: UUID, in destination: Data) {
        messageRequest = (destination, messageID, (messageRequest?.sequence ?? 0) + 1)
    }

    /// Asks the main window to open the conversation with `destination` beside its contact
    /// details.
    func showContact(_ destination: Data) {
        contactRequest = (destination, (contactRequest?.sequence ?? 0) + 1)
    }

    /// Asks the main window to open New chat with the words of a search.
    func showNewChat(_ search: NewChatSearch) {
        newChatRequest = (search, (newChatRequest?.sequence ?? 0) + 1)
    }

    /// Notes that ⌘F belongs to `target`, whose window became the key one.
    func offerPeerSearch(_ target: MacPeerSearchTarget) {
        peerSearch = target
    }

    /// Takes the search `id` back. The one of another screen, offered meanwhile, stays.
    func withdrawPeerSearch(_ id: UUID) {
        if peerSearch?.id == id { peerSearch = nil }
    }

    /// Sends `command` to the main window.
    func send(_ command: MacCommand) {
        self.command = (command, (self.command?.sequence ?? 0) + 1)
    }

    /// Whether the chat commands of the menus apply now: a model, no setup and no sheet.
    var acceptsChatCommands: Bool {
        model != nil && !isOnboarding && !isSheetPresented && isMainWindowKey
    }

    /// Whether `window`, now key, is the main window itself: not Settings, not a sheet.
    static func isMainWindow(_ window: NSWindow) -> Bool {
        // Settings carries the SwiftUI Settings identifier; panels and sheets are excluded.
        // Unknown windows count as main, so a missed identifier never disables the menus.
        // The player's window shows no conversation either.
        guard window.sheetParent == nil, !(window is NSPanel), window.identifier != VideoWindow.identifier else { return false }
        return window.identifier?.rawValue.localizedCaseInsensitiveContains("settings") != true
    }
}

/// The search of one screen, for Edit → Search Active Peers or Search Contacts (⌘F).
struct MacPeerSearchTarget: Identifiable {
    /// The screen that offers it.
    let id: UUID
    /// The title of the menu item.
    var title = "Search Active Peers"
    /// Focuses the field and selects its text.
    let focus: () -> Void
}

/// A menu command for the main window (see the keyboard map in design/macos/README.md).
enum MacCommand: Equatable {
    /// File → New Chat… (⌘N).
    case newChat
    /// Add contact, from the plus menu.
    case addContact
    /// Show my code, from the plus menu.
    case showMyCode
    /// Contacts, beside All and Unread.
    case contacts
    /// File → Attach… (⇧⌘A).
    case attach
    /// Edit → Find (⌘F): search the current thread.
    case findInThread
    /// Edit → Search Chats (⇧⌘F).
    case searchChats
    /// View → Show Sidebar (⌃⌘S).
    case toggleSidebar
    /// View → Contact Details (⌘I).
    case toggleInspector
    /// Conversation → Check for Messages (⌘R).
    case checkForMessages
    /// Window → Connection.
    case connection
    /// Window → Activity Log.
    case activityLog
    /// Help → MagHop Help.
    case help
    /// Help → Licenses.
    case licenses
    /// Help → Report a Problem….
    case reportProblem
}

/// A pane of the Settings window, Profile first.
enum MacSettingsPane: String, CaseIterable, Identifiable, Hashable {
    case profile, appearance, voiceNotes, notifications, privacy, identity, connection, activityLog

    /// The pane itself.
    var id: Self { self }

    /// The title in the sidebar and above the pane.
    var title: String {
        switch self {
        case .profile: "Profile"
        case .appearance: "Appearance"
        case .voiceNotes: "Voice notes"
        case .notifications: "Notifications"
        case .privacy: "Privacy"
        case .identity: "Identity"
        case .connection: "Connection"
        case .activityLog: "Activity log"
        }
    }

    /// The symbol on the colored tile of the sidebar.
    var systemImage: String {
        switch self {
        case .profile: "person"
        case .appearance: "paintpalette"
        case .voiceNotes: "mic"
        case .notifications: "bell"
        case .privacy: "lock"
        case .identity: "key"
        case .connection: "point.3.connected.trianglepath.dotted"
        case .activityLog: "waveform.path.ecg"
        }
    }
}
#endif
