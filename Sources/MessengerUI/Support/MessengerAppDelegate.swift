// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(iOS)
import BackgroundTasks
import Foundation
import MessengerCore
import os
import UIKit
import UserNotifications

/// The iOS app's delegate: Background App Refresh, send on close, and local notifications.
///
/// - **Background App Refresh**: the task `refreshTaskIdentifier` is scheduled every time the
///   app moves to the background, at the earliest `refreshInterval` later. On wake it runs
///   `BackgroundRefresh` on the shared model (built and launched when the app was not running),
///   completes the task, and schedules the next one. The system's expiration handler cancels
///   the refresh, which then saves and stops at once.
/// - **Send on close**: when the app moves to the background while a message is being
///   attempted or a check for messages runs, it asks for extra time with
///   `beginBackgroundTask` and runs `SendOnClose`. The task always ends: when the work is done,
///   at the deadline, when the app returns, or when the system expires it.
/// - **Notifications**: messages received while the app is in the background are notified
///   (see `MessageNotification`), never while it is in the foreground. Tapping one opens the
///   chat. Permission is asked once, right after the user sends a message, not at launch.
@MainActor
public final class MessengerAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    /// Identifier of the Background App Refresh task (also listed in the app's Info.plist under
    /// `BGTaskSchedulerPermittedIdentifiers`).
    public static let refreshTaskIdentifier = "com.valeriogioia.maghop.refresh"
    /// Earliest time between leaving the app and the next refresh.
    public static let refreshInterval: TimeInterval = 15 * 60
    /// Delay between sending a message and the permission prompt, so the message shows first.
    static let permissionPromptDelay: TimeInterval = 0.8
    /// Longest time a refresh may take after the system expired it before it is reported.
    static let expirationGrace: TimeInterval = 3

    private static let logger = Logger(subsystem: "com.valeriogioia.maghop", category: "background")

    private let session = MessengerSession.shared
    private let notifier = SystemMessageNotifier()
    /// The background task of send on close; `.invalid` when none is open.
    private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    /// The work of send on close.
    private var sendOnCloseWork: Task<Void, Never>?

    /// Creates the delegate.
    public override init() {
        super.init()
    }

    /// Registers the refresh task and the notification delegate, and follows the app's
    /// lifecycle. The refresh task must be registered before launching ends.
    public func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        registerRefreshTask()
        VoiceNotes.install()
        UNUserNotificationCenter.current().delegate = self
        NotificationPreviewEnvironment.registerCategory()
        session.modelCreated = { [weak self] model in
            self?.attach(model)
        }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(appDidEnterBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(appDidBecomeActive), name: UIApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(appWillTerminate), name: UIApplication.willTerminateNotification, object: nil)
        return true
    }

    // MARK: - Lifecycle

    /// Hands the model the notifier and tells it whether the app is in the foreground.
    private func attach(_ model: MessengerModel) {
        model.isInForeground = UIApplication.shared.applicationState != .background
        model.enableNotifications(
            notifier,
            senderName: { [weak model] destination in
                guard let model else { return nil }
                return ContactsModel.shared(for: model).name(for: destination)
            },
            preview: { NotificationPreviewEnvironment.settings.preview },
            onMessageSent: {
                // Automated mock runs (screenshots) never ask: the alert would cover the screen.
                guard !MessengerLaunchOptions.current.createsMockIdentity else { return }
                Task { await Self.requestNotificationPermissionIfUndetermined() }
            }
        )
    }

    /// The app moved to the background: notifications start, the next refresh is scheduled,
    /// and unfinished work gets extra time.
    @objc private func appDidEnterBackground() {
        guard let model = session.model else { return }
        model.appDidEnterBackground()
        scheduleRefresh()
        beginSendOnClose(model)
    }

    /// The app became active: no more notifications, and an engine suspended by a refresh
    /// starts again. Send on close, if any, ends by itself.
    @objc private func appDidBecomeActive() {
        guard let model = session.model else { return }
        Task {
            await model.appDidBecomeActive()
        }
    }

    /// The app is about to end: pending changes are written, the peers heard per server
    /// included, so the next launch restores the active peer counts.
    @objc private func appWillTerminate() {
        session.model?.appWillTerminate()
    }

    // MARK: - Send on close

    /// Asks for extra time when the model still has work, and ends it when the work is done.
    private func beginSendOnClose(_ model: MessengerModel) {
        let routine = SendOnClose(host: model)
        guard routine.needsTime, backgroundTaskID == .invalid else { return }
        let application = UIApplication.shared
        backgroundTaskID = application.beginBackgroundTask(withName: "Send on close") { [weak self] in
            MainActor.assumeIsolated {
                self?.sendOnCloseWork?.cancel()
                self?.endSendOnClose()
            }
        }
        guard backgroundTaskID != .invalid else { return }
        let deadline = routine.deadline(systemTimeRemaining: application.backgroundTimeRemaining)
        sendOnCloseWork = Task { [weak self] in
            let outcome = await routine.run(until: deadline)
            Self.logger.debug("Send on close ended: \(String(describing: outcome), privacy: .public)")
            ActivityLog.shared(for: model).record(line: "BACKGROUND send on close ended: \(outcome)")
            self?.endSendOnClose()
        }
    }

    /// Ends the background task of send on close, once.
    private func endSendOnClose() {
        sendOnCloseWork = nil
        guard backgroundTaskID != .invalid else { return }
        let id = backgroundTaskID
        backgroundTaskID = .invalid
        UIApplication.shared.endBackgroundTask(id)
    }

    // MARK: - Background App Refresh

    /// Registers the handler of the refresh task, run on the main queue.
    private func registerRefreshTask() {
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.refreshTaskIdentifier, using: .main) { [weak self] task in
            let box = RefreshTaskBox(task)
            MainActor.assumeIsolated {
                guard let self else {
                    box.complete(success: false)
                    return
                }
                self.runRefresh(box)
            }
        }
        if !registered {
            Self.logger.error("The refresh task could not be registered")
        }
    }

    /// Schedules the next refresh, when the settings allow connecting. A pending request with
    /// the same identifier is replaced.
    private func scheduleRefresh() {
        guard let model = session.model, model.canRunInBackground else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshTaskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: Self.refreshInterval)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            // Expected in the simulator and when Background App Refresh is off.
            Self.logger.debug("Refresh not scheduled: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Runs one refresh, completes the system task, and schedules the next one.
    private func runRefresh(_ box: RefreshTaskBox) {
        let session = session
        let work = Task { @MainActor () -> Bool in
            guard let (model, isNew) = try? await session.modelForBackgroundWork() else { return false }
            let outcome = await BackgroundRefresh(host: model).run(restartEngine: !isNew)
            Self.logger.debug("Refresh ended: \(String(describing: outcome), privacy: .public)")
            ActivityLog.shared(for: model).record(line: "BACKGROUND refresh ended\(outcome.success ? "" : ": failed")")
            return outcome.success
        }
        box.task.expirationHandler = {
            work.cancel()
            Task { @MainActor in
                // The refresh saves and stops within a second; never let the task stay open.
                try? await Task.sleep(nanoseconds: UInt64(Self.expirationGrace * 1_000_000_000))
                box.complete(success: false)
            }
        }
        Task { [weak self] in
            let success = await work.value
            box.complete(success: success)
            self?.scheduleRefresh()
        }
    }

    // MARK: - Notifications

    /// Asks for permission to show notifications when the user was never asked. A denial
    /// changes nothing else. Debug runs with `--no-notification-prompt` never ask, so that
    /// screenshots show no system alert.
    nonisolated static func requestNotificationPermissionIfUndetermined() async {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--no-notification-prompt") { return }
        #endif
        try? await Task.sleep(nanoseconds: UInt64(permissionPromptDelay * 1_000_000_000))
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        guard status == .notDetermined else { return }
        _ = try? await center.requestAuthorization(options: [.alert, .badge, .sound])
    }

    /// Shows nothing while the app is in the foreground: the chats show the message already.
    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([])
    }

    /// Opens the chat of a tapped notification, after the unlock while App Lock is on.
    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let peer = MessageNotification.peer(fromUserInfo: response.notification.request.content.userInfo)
        if let peer {
            Task { @MainActor in
                // The chat opens only after the app lock granted access.
                AppLockEnvironment.controller(options: .current).performAfterAccess {
                    MessengerSession.shared.openConversation(peer)
                }
            }
        }
        completionHandler()
    }
}

/// The system task of one refresh, completed exactly once from the main actor.
private final class RefreshTaskBox: @unchecked Sendable {
    /// The system task.
    let task: BGTask
    /// Whether `setTaskCompleted` was called; touched on the main actor only.
    private var isCompleted = false

    /// Wraps the system task.
    init(_ task: BGTask) {
        self.task = task
    }

    /// Reports the end of the refresh to the system, unless it was reported already.
    @MainActor
    func complete(success: Bool) {
        guard !isCompleted else { return }
        isCompleted = true
        task.setTaskCompleted(success: success)
    }
}

/// Local notifications and the badge through `UNUserNotificationCenter`. Without permission
/// the system drops them silently.
@MainActor
final class SystemMessageNotifier: MessageNotifying {
    /// Shows the notification of a conversation, replacing its earlier one. Its title and body
    /// already follow the Notification previews choice (`MessageNotification`); App Lock never
    /// changes them. When iOS hides previews, the message category shows only "New message".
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

    /// Removes every delivered and pending notification of the app.
    func removeAllDelivered() {
        NotificationPreviewEnvironment.removeRevealingNotifications()
    }
}
#endif
