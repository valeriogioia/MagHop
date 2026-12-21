// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import AppKit
import MessengerCore
import Observation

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
    /// The last Show in chat request for the main window, with a sequence number.
    private(set) var messageRequest: (destination: Data, messageID: UUID, sequence: Int)?

    /// The last command a menu sent to the main window, with a sequence number.
    private(set) var command: (kind: MacCommand, sequence: Int)?
    /// The settings pane to show when the Settings window opens.
    var settingsPane: MacSettingsPane = .profile
    /// Screens to open over `settingsPane` when Settings next shows (Back up identity after
    /// a PIN recovery); cleared once applied.
    var settingsPathRequest: [MainRoute]?

    /// Creates the state.
    init() {}

    /// Asks the main window to open `destination` at `messageID` (Show in chat).
    func showMessage(_ messageID: UUID, in destination: Data) {
        messageRequest = (destination, messageID, (messageRequest?.sequence ?? 0) + 1)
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
        guard window.sheetParent == nil, !(window is NSPanel) else { return false }
        return window.identifier?.rawValue.localizedCaseInsensitiveContains("settings") != true
    }
}

/// A menu command for the main window (see the keyboard map in design/macos/README.md).
enum MacCommand: Equatable {
    /// File → New Chat… (⌘N).
    case newChat
    /// Add contact, from the plus menu.
    case addContact
    /// Show my code, from the plus menu.
    case showMyCode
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
