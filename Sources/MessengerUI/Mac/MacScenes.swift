// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import AppKit
import MessengerCore
import SwiftUI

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
        CommandGroup(replacing: .newItem) {
            Button("New Chat…") { send(.newChat) }
                .keyboardShortcut("n")
                .disabled(!state.acceptsChatCommands)
            Button("Add Contact…") { send(.addContact) }
                .disabled(!state.acceptsChatCommands)
            Button("Show My Code") { send(.showMyCode) }
                .disabled(!state.acceptsChatCommands)
            Divider()
            Button("Attach…") { send(.attach) }
                .keyboardShortcut("a", modifiers: [.command, .shift])
                .disabled(!state.acceptsChatCommands || !state.hasSelection)
        }
        CommandGroup(after: .textEditing) {
            Divider()
            Button("Find in Chat") { send(.findInThread) }
                .keyboardShortcut("f")
                .disabled(!state.acceptsChatCommands || !state.hasSelection)
            Button("Search Chats") { send(.searchChats) }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(!state.acceptsChatCommands)
        }
        CommandGroup(before: .sidebar) {
            Button("Show Sidebar") { send(.toggleSidebar) }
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
public final class MagHopMacAppDelegate: NSObject, NSApplicationDelegate {
    /// The wake observer.
    private var wakeObserver: NSObjectProtocol?

    /// Creates the delegate.
    override public init() {
        super.init()
    }

    /// Starts observing wake from sleep.
    public func applicationDidFinishLaunching(_ notification: Notification) {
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
        #endif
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
