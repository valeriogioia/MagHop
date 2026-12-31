// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import UserNotifications

/// Local notifications and the badge through `UNUserNotificationCenter`. Without permission
/// the system drops them silently.
@MainActor
final class SystemMessageNotifier: MessageNotifying {
    /// Shows the notification of a conversation, replacing its earlier one. Its title and body
    /// already follow the Notification previews choice (`MessageNotification`); App Lock never
    /// changes them. When the system hides previews, the message category shows only "New message".
    /// A quiet alert (a reaction) plays no sound and does not vibrate.
    func deliver(_ notification: MessageNotification) {
        let content = UNMutableNotificationContent()
        content.title = notification.title
        content.body = notification.body
        content.categoryIdentifier = MessageNotification.categoryIdentifier
        content.threadIdentifier = notification.threadIdentifier
        content.userInfo = notification.userInfo
        content.sound = notification.isQuiet ? nil : .default
        content.badge = NSNumber(value: notification.badge)
        let request = UNNotificationRequest(identifier: notification.identifier, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }

    /// Sets the app badge.
    func setBadgeCount(_ count: Int) {
        UNUserNotificationCenter.current().setBadgeCount(count, withCompletionHandler: nil)
    }

    /// Removes the delivered notification of a conversation that was read.
    func removeDelivered(for peer: Data) {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [MessageNotification.identifier(for: peer)])
    }

    /// Removes the delivered or pending notification with this identifier, silently: the alert
    /// of a reaction that was withdrawn.
    func removeDelivered(identifier: String) {
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
    }

    /// Removes the alerts that came from Apple. The app's own ones stay.
    func removeServerAlert() {
        Task {
            let center = UNUserNotificationCenter.current()
            let alerts = await center.deliveredNotifications().filter { $0.request.trigger is UNPushNotificationTrigger }
            center.removeDeliveredNotifications(withIdentifiers: alerts.map(\.request.identifier))
        }
    }

    /// Removes every delivered and pending notification of the app.
    func removeAllDelivered() {
        NotificationPreviewEnvironment.removeRevealingNotifications()
    }
}
