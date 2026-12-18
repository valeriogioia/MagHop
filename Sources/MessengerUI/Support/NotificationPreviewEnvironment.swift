// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import Observation
#if os(iOS)
import UIKit
import UserNotifications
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
        #if os(iOS)
        let category = UNNotificationCategory(
            identifier: MessageNotification.categoryIdentifier,
            actions: [],
            intentIdentifiers: [],
            hiddenPreviewsBodyPlaceholder: MessageNotification.emptyBody,
            options: []
        )
        UNUserNotificationCenter.current().setNotificationCategories([category])
        #endif
    }

    /// Removes every delivered and pending alert of the app, after the choice became stricter.
    /// The messages stay; the badge keeps the unread count.
    static func removeRevealingNotifications() {
        #if os(iOS)
        let center = UNUserNotificationCenter.current()
        center.removeAllDeliveredNotifications()
        center.removeAllPendingNotificationRequests()
        #endif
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

        /// The label of the state: Not requested, Off in Settings, On, Delivered quietly.
        var label: String {
            switch self {
            case .unknown: return ""
            case .notRequested: return "Not requested"
            case .denied: return "Off in Settings"
            case .authorized: return "On"
            case .provisional: return "Delivered quietly"
            }
        }
    }

    /// The current state.
    private(set) var status: Status = .unknown

    /// Creates the model; call `refresh()` to read the state.
    init() {}

    /// Reads the system's state.
    func refresh() async {
        #if os(iOS)
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined: status = .notRequested
        case .denied: status = .denied
        case .provisional: status = .provisional
        default: status = .authorized
        }
        #else
        status = .notRequested
        #endif
    }

    /// Presents the system prompt, once, then reads the outcome.
    func request() async {
        #if os(iOS)
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])
        #endif
        await refresh()
    }

    /// Opens the app's notification settings in the Settings app.
    func openSystemSettings() {
        #if os(iOS)
        if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
            UIApplication.shared.open(url)
        }
        #endif
    }
}
