// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import AppKit
import MessengerCore
import SwiftUI
import UserNotifications

/// The scenes of the Mac app: one primary window and the Settings window, with the native
/// menus of the keyboard map in design/macos/README.md.
public struct MagHopMacScenes: Scene {
    /// Creates the scenes.
    public init() {}

    /// The main window, Settings and the menu commands.
    public var body: some Scene {
        Window("MagHop", id: "main") {
            MessengerRootView()
                .frame(minWidth: MacLayout.minimumWindow.width, minHeight: MacLayout.minimumWindow.height)
        }
        .defaultSize(width: MacLayout.initialWindow.width, height: MacLayout.initialWindow.height)
        .windowResizability(.contentMinSize)
        .windowStyle(.hiddenTitleBar)
        .commands {
            MagHopMacCommands()
        }
        Settings {
            MagHopSettingsWindow()
        }
        .defaultSize(width: MacLayout.settingsWindow.width, height: MacLayout.settingsWindow.height)
    }
}

/// The menu commands of the main window. Chat commands are disabled while the setup or a sheet
/// is in front, so a shortcut never acts behind a modal surface; system commands stay with the
/// system menus.
struct MagHopMacCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    private let state = MacAppState.shared

    /// The File, Edit, View, Conversation and Window additions.
    var body: some Commands {
        let _ = registerOpenWindow()
        CommandGroup(replacing: .newItem) {
            Button("New Chat…") { send(.newChat) }
                .keyboardShortcut("n")
                .disabled(!state.acceptsChatCommands)
            Button("Add Contact…") { send(.addContact) }
                .disabled(!state.acceptsChatCommands)
            Button("Show My Code") { send(.showMyCode) }
                .disabled(!state.acceptsChatCommands)
            Divider()
            Button("Attach File…") { send(.attach) }
                .keyboardShortcut("a", modifiers: [.command, .shift])
                .disabled(!state.acceptsChatCommands || !state.hasSelection)
        }
        CommandGroup(after: .textEditing) {
            Divider()
            // One Find for the window in front: the active peers in Connection or in a server's
            // details, Contacts, else the conversation.
            if let search = state.peerSearch {
                Button(search.title, action: search.focus)
                    .keyboardShortcut("f")
            } else {
                Button("Find in Chat") { send(.findInThread) }
                    .keyboardShortcut("f")
                    .disabled(!state.acceptsChatCommands || !state.hasSelection)
            }
            Button("Search Chats") { send(.searchChats) }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(!state.acceptsChatCommands)
        }
        CommandGroup(before: .sidebar) {
            Button(state.isSidebarShown ? "Hide Sidebar" : "Show Sidebar") { send(.toggleSidebar) }
                .keyboardShortcut("s", modifiers: [.command, .control])
                .disabled(!state.acceptsChatCommands)
            Button("Contact Details") { send(.toggleInspector) }
                .keyboardShortcut("i")
                .disabled(!state.acceptsChatCommands || !state.hasSelection)
            Divider()
        }
        CommandMenu("Conversation") {
            Button("Check for Messages") { send(.checkForMessages) }
                .keyboardShortcut("r")
                .disabled(!state.acceptsChatCommands || state.model?.canRefreshInbox != true)
        }
        // Help, licenses and reporting, as in iPhone Settings (audit 20).
        CommandGroup(replacing: .help) {
            Button("MagHop Help") { send(.help) }
                .keyboardShortcut("?")
                .disabled(!state.acceptsChatCommands)
            Button("Licenses") { send(.licenses) }
                .disabled(!state.acceptsChatCommands)
            Divider()
            Button("Report a Problem…") { send(.reportProblem) }
                .disabled(!state.acceptsChatCommands)
        }
        CommandGroup(before: .windowList) {
            Button("MagHop") { openWindow(id: "main") }
                .keyboardShortcut("0")
            Button("Connection") { send(.connection) }
                .disabled(!state.acceptsChatCommands)
            Button("Activity Log") { send(.activityLog) }
                .disabled(!state.acceptsChatCommands)
            Divider()
        }
    }

    /// Lets the app delegate open the main window (a notification click with the window
    /// closed, audit 02); the commands live as long as the app.
    private func registerOpenWindow() -> Bool {
        state.openMainWindowAction = { [openWindow] in openWindow(id: "main") }
        return true
    }

    /// Brings the main window forward and sends it `command`.
    private func send(_ command: MacCommand) {
        openWindow(id: "main")
        state.send(command)
    }
}

/// The Mac application delegate: the app keeps running, and receiving, after its window
/// closes; on wake it reconnects and checks for offline messages without moving the reading
/// anchor. Nothing is promised during sleep or after quit: pending items and their 24-hour
/// deadlines are stored and reconciled at the next launch or wake.
@MainActor
public final class MagHopMacAppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    /// The wake observer.
    private var wakeObserver: NSObjectProtocol?
    /// The key-window observer, which scopes the chat commands to the main window.
    private var keyObserver: NSObjectProtocol?
    /// The window observers that decide whether the open conversation is in sight.
    private var visibilityObservers: [NSObjectProtocol] = []
    /// Shows the message alerts and the Dock badge.
    private let notifier = SystemMessageNotifier()

    /// Creates the delegate.
    override public init() {
        super.init()
    }

    /// Starts observing wake from sleep, and hands every model the notifier.
    public func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        NotificationPreviewEnvironment.registerCategory()
        // Voice notes play in their bubble and record from the composer's mic (audit 06).
        VoiceNotes.install()
        // Copies of attachments that an earlier run handed to Quick Look or another app.
        AttachmentExport.releaseAll()
        MessengerSession.shared.modelCreated = { [weak self] model in
            self?.attach(model)
        }
        if let model = MessengerSession.shared.model {
            attach(model)
        }
        // Chat commands follow the key window (audit 01).
        keyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { notification in
            guard let window = notification.object as? NSWindow else { return }
            MainActor.assumeIsolated {
                MacAppState.shared.isMainWindowKey = MacAppState.isMainWindow(window)
            }
        }
        // A minimized, closed or covered main window leaves new messages unread (audit 02).
        let windowEvents: [Notification.Name] = [
            NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification,
            NSWindow.willCloseNotification, NSWindow.didChangeOcclusionStateNotification,
            NSWindow.didBecomeKeyNotification,
        ]
        visibilityObservers = windowEvents.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    // After the event: a closing window is still listed while it closes.
                    DispatchQueue.main.async { MacAppState.shared.updateConversationVisibility() }
                }
            }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { _ in
            Task { @MainActor in
                guard let model = MacAppState.shared.model else { return }
                ActivityLog.shared(for: model).record(line: "BACKGROUND the Mac woke from sleep")
                await model.sceneDidBecomeActive()
            }
        }
        #if DEBUG
        applyWindowSizeArgument()
        applySnapshotArgument()
        applyNotificationRequestArgument()
        #endif
    }

    /// Hands the model the notifier: alerts show while MagHop is not the active app. Also gives
    /// it the App Nap policy: App Nap stays on, and an activity is held only while a send, a
    /// transfer, an inbox check or a reconnect runs (`BackgroundActivityPolicy`).
    private func attach(_ model: MessengerModel) {
        model.isInForeground = NSApp.isActive
        let policy = BackgroundActivityPolicy(holder: ProcessActivityHolder()) { [weak model] line in
            guard let model else { return }
            ActivityLog.shared(for: model).record(line: "BACKGROUND \(line)")
        }
        policy.observe(.connection(model.connection))
        model.backgroundActivity = policy
        model.enableNotifications(
            notifier,
            senderName: { [weak model] destination in
                guard let model else { return nil }
                return ContactsModel.shared(for: model).name(for: destination)
            },
            preview: { NotificationPreviewEnvironment.settings.preview }
        )
    }

    /// MagHop became the active app: the open conversation is read again when the main
    /// window shows it (not through Settings alone, nor minimized or closed), and alerts stop.
    /// A stale connection (dropped, or a retry that is overdue after App Nap) reconnects, and
    /// a live one checks the relay when a check is due, even with the window closed.
    public func applicationDidBecomeActive(_ notification: Notification) {
        guard let model = MacAppState.shared.model else { return }
        MacAppState.shared.updateConversationVisibility()
        Task { await model.sceneDidBecomeActive() }
    }

    /// Another app became active: new messages stay unread and show alerts. The connection
    /// stays as it is, unlike the background on iOS.
    public func applicationDidResignActive(_ notification: Notification) {
        MacAppState.shared.updateConversationVisibility()
    }

    /// The system asks this only while MagHop is active. The alert shows when the main window
    /// is out of sight (Settings in front of it, minimized or closed), and stays silent when
    /// the chats already show the message.
    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        nonisolated(unsafe) let reply = completionHandler
        Task { @MainActor in
            reply(MacAppState.alertOptions(isConversationVisible: MacAppState.shared.isConversationVisible))
        }
    }

    /// Opens the chat of a clicked alert, after the unlock while App Lock is on, in the main
    /// window, which comes forward (opened again, or restored from the Dock) exactly once.
    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let peer = MessageNotification.peer(fromUserInfo: response.notification.request.content.userInfo)
        if let peer {
            Task { @MainActor in
                AppLockEnvironment.controller(options: .current).performAfterAccess {
                    MessengerSession.shared.openConversation(peer)
                    MacAppState.shared.bringMainWindowForward()
                }
            }
        }
        completionHandler()
    }

    #if DEBUG
    /// `--window-size WIDTHxHEIGHT` (debug builds): resizes the main window once it shows, for
    /// screenshots of the three width ranges.
    private func applyWindowSizeArgument() {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "--window-size"), index + 1 < arguments.count else { return }
        let parts = arguments[index + 1].split(separator: "x").compactMap { Double($0) }
        guard parts.count == 2 else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) else { return }
            var frame = window.frame
            frame.size = CGSize(width: parts[0], height: parts[1])
            window.setFrame(frame, display: true)
        }
    }

    /// `--request-notifications` (debug builds): asks for the notification permission as Enable
    /// notifications does, logging the state before and after, to check a build's signing.
    private func applyNotificationRequestArgument() {
        guard ProcessInfo.processInfo.arguments.contains("--request-notifications") else { return }
        Task { @MainActor in
            let authorization = NotificationAuthorization()
            await authorization.refresh()
            NSLog("MagHop notifications before: %@", String(describing: authorization.status))
            await authorization.request()
            NSLog("MagHop notifications after: %@", String(describing: authorization.status))
        }
    }

    /// `--snapshot SECONDS` (debug builds): after that many seconds, draws every visible window
    /// into a PNG named after its title in the container's `Library/Caches/Snapshots`, for
    /// screenshots on a Mac where screen capture is not available. Materials may draw flat.
    private func applySnapshotArgument() {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "--snapshot"), index + 1 < arguments.count,
              let delay = Double(arguments[index + 1]) else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
            let folder = caches.appendingPathComponent("Snapshots", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for window in NSApp.windows where window.isVisible {
                guard let view = window.contentView?.superview ?? window.contentView,
                      let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                view.cacheDisplay(in: view.bounds, to: bitmap)
                let name = window.title.isEmpty ? (window.sheetParent == nil ? "Settings" : "Sheet") : window.title
                try? bitmap.representation(using: .png, properties: [:])?
                    .write(to: folder.appendingPathComponent("\(name).png"))
            }
        }
    }
    #endif

    /// Closing the last window leaves the app running, so it keeps receiving messages.
    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// A click on the Dock icon without a window opens the main window again.
    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        true
    }
}
#endif
