// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import Observation
import UserNotifications
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Where the Notification previews choice lives for a launch (the standard user defaults, a
/// separate suite for the mock engine, a throwaway one for screenshots), the message category
/// that honors iOS's own preview setting, and the removal of alerts that reveal more than a
/// stricter choice allows.
@MainActor
enum NotificationPreviewEnvironment {
    /// The user defaults suite of the choice with the mock engine, apart from the real one.
    static let mockSuite = "maghop.notificationPreviews.mock"
    /// The throwaway suite of the screenshot states, emptied at each launch.
    static let screenshotSuite = "maghop.notificationPreviews.screenshot"

    /// The screenshot states (`--screen`), with the mock engine only.
    enum Screenshot: String {
        /// Settings → Notifications, with the link to the picker (`nOn`).
        case notifications
        /// Settings → Privacy → Notification previews, Name and message (`npFull`).
        case nameAndMessage = "notification-previews"
        /// The picker with Name only (`npName`).
        case nameOnly = "notification-previews-name"
        /// The picker with No preview (`npHidden`).
        case hidden = "notification-previews-hidden"

        /// The screens under Settings this state opens.
        var settingsPath: [MainRoute] {
            switch self {
            case .notifications: return [.settings, .notifications]
            case .nameAndMessage, .nameOnly, .hidden: return [.settings, .privacy, .notificationPreviews]
            }
        }

        /// The choice the state starts with.
        var preview: NotificationPreview {
            switch self {
            case .notifications, .nameAndMessage: return .nameAndMessage
            case .nameOnly: return .nameOnly
            case .hidden: return .hidden
            }
        }
    }

    /// The settings of this process, made once.
    private static var shared: NotificationPreviewSettings?

    /// The screenshot state asked by the launch options, with the mock engine only.
    static func screenshot(options: MessengerLaunchOptions) -> Screenshot? {
        guard options.useMockEngine, let screen = options.screen else { return nil }
        return Screenshot(rawValue: screen)
    }

    /// The choice of this process. Notifications read it for each alert, also when the system
    /// launched the app in the background without a window. A stricter choice removes the
    /// alerts already delivered.
    static var settings: NotificationPreviewSettings {
        if let shared {
            return shared
        }
        let options = MessengerLaunchOptions.current
        let defaults: UserDefaults
        if let screenshot = screenshot(options: options) {
            defaults = UserDefaults(suiteName: screenshotSuite) ?? .standard
            defaults.removePersistentDomain(forName: screenshotSuite)
            defaults.set(screenshot.preview.rawValue, forKey: NotificationPreviewSettings.defaultsKey)
        } else if options.useMockEngine {
            defaults = UserDefaults(suiteName: mockSuite) ?? .standard
        } else {
            defaults = .standard
        }
        let settings = NotificationPreviewSettings(defaults: defaults)
        settings.onStricter = { _ in
            removeRevealingNotifications()
        }
        shared = settings
        return settings
    }

    /// Registers the message category. When iOS hides previews (Show Previews: When Unlocked or
    /// Never), the system shows the app's name and "New message", whatever the choice.
    static func registerCategory() {
        let category = UNNotificationCategory(
            identifier: MessageNotification.categoryIdentifier,
            actions: [],
            intentIdentifiers: [],
            hiddenPreviewsBodyPlaceholder: MessageNotification.emptyBody,
            options: []
        )
        UNUserNotificationCenter.current().setNotificationCategories([category])
    }

    /// Removes every delivered and pending alert of the app, after the choice became stricter.
    /// The messages stay; the badge keeps the unread count.
    static func removeRevealingNotifications() {
        let center = UNUserNotificationCenter.current()
        center.removeAllDeliveredNotifications()
        center.removeAllPendingNotificationRequests()
    }
}

/// The notification permission as Settings → Notifications shows it, read again whenever the
/// screen appears or the app returns to the foreground. Asking happens only from Enable
/// notifications, never from the preview choice.
@MainActor
@Observable
final class NotificationAuthorization {
    /// The states of the permission.
    enum Status: Equatable {
        /// Not read yet.
        case unknown
        /// Never asked.
        case notRequested
        /// Denied, or turned off in the Settings app.
        case denied
        /// Allowed.
        case authorized
        /// Allowed quietly (provisional).
        case provisional

        #if os(macOS)
        private static let offLabel = "Off in System Settings"
        #else
        private static let offLabel = "Off in Settings"
        #endif

        /// The label of the state: Not requested, Off in Settings, On, Delivered quietly.
        var label: String {
            switch self {
            case .unknown: return ""
            case .notRequested: return "Not requested"
            case .denied: return Self.offLabel
            case .authorized: return "On"
            case .provisional: return "Delivered quietly"
            }
        }
    }

    /// The current state.
    private(set) var status: Status = .unknown
    /// Whether the state is fixed, never read from the system: for previews and renders.
    private let isFixed: Bool
    /// Stands in for the Settings app in tests.
    private let settingsOpener: (() -> Void)?

    /// Creates the model; call `refresh()` to read the state.
    init() {
        isFixed = false
        settingsOpener = nil
    }

    /// Creates a model that keeps `status` and never asks the system, for previews and renders
    /// in a process without notification access. `settingsOpener` stands in for the Settings app.
    init(fixed status: Status, settingsOpener: (() -> Void)? = nil) {
        self.status = status
        self.settingsOpener = settingsOpener
        isFixed = true
    }

    /// Reads the system's state; a fixed model keeps its own.
    func refresh() async {
        guard !isFixed else { return }
        status = await SystemNotificationPermission.status()
    }

    /// The state shown for a system authorization status.
    static func status(of authorization: UNAuthorizationStatus) -> Status {
        switch authorization {
        case .notDetermined: return .notRequested
        case .denied: return .denied
        case .provisional: return .provisional
        default: return .authorized
        }
    }

    /// Presents the system prompt, once, then reads the outcome. On the Mac the prompt is a
    /// notification banner with Allow; a refusal or an error leaves the state as read after.
    func request() async {
        guard !isFixed else { return }
        let instant = InstantNotificationEnvironment.shared
        if instant.isAvailable {
            // Never before Continue; the answer also decides about the link.
            await instant.askForPermission()
        } else {
            await SystemNotificationPermission.ask()
        }
        await refresh()
    }

    #if os(macOS)
    /// System Settings → Notifications → MagHop, the pane of this app.
    static var systemSettingsURL: URL? {
        let bundle = Bundle.main.bundleIdentifier ?? "com.valeriogioia.maghop"
        return URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(bundle)")
    }
    #endif

    /// Opens the app's notification settings in the Settings app (System Settings on the Mac).
    func openSystemSettings() {
        if let settingsOpener { return settingsOpener() }
        #if os(iOS)
        if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
            UIApplication.shared.open(url)
        }
        #elseif os(macOS)
        if let url = Self.systemSettingsURL {
            NSWorkspace.shared.open(url)
        }
        #endif
    }
}
