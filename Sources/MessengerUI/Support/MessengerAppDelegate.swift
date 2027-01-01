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
///   attempted, a check for messages runs or a link of Instant notifications is being removed,
///   it asks for extra time with `beginBackgroundTask` and runs `SendOnClose`. The task always ends: when the work is done,
///   at the deadline, when the app returns, or when the system expires it.
/// - **Notifications**: messages received while the app is in the background are notified
///   (see `MessageNotification`), never while it is in the foreground. Tapping one opens the
///   chat. Permission is asked once, right after the user sends a message, not at launch.
/// - **Screen**: while a message, a file or waiting messages are on their way, the screen does
///   not lock by itself (`BackgroundActivityPolicy` decides, `ScreenAwakeHolder` holds).
@MainActor
public final class MessengerAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    /// Identifier of the Background App Refresh task (also listed in the app's Info.plist under
    /// `BGTaskSchedulerPermittedIdentifiers`). It follows the bundle identifier, so that a trial build
    /// beside MagHop has its own.
    public static let refreshTaskIdentifier = (Bundle.main.bundleIdentifier ?? "com.valeriogioia.maghop") + ".refresh"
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
    /// Keeps the screen on for `screenPolicy` while a window of the app is active.
    private let screenHolder = ScreenAwakeHolder { staysOn in
        UIApplication.shared.isIdleTimerDisabled = staysOn
        MessengerAppDelegate.logger.debug("Idle timer disabled: \(UIApplication.shared.isIdleTimerDisabled, privacy: .public)")
    }
    /// Follows the work of the current model; kept here so that a model that goes away never
    /// leaves the screen on.
    private var screenPolicy: BackgroundActivityPolicy?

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
        // Copies of attachments that an earlier run handed to Quick Look or another app.
        AttachmentExport.releaseAll()
        UNUserNotificationCenter.current().delegate = self
        NotificationPreviewEnvironment.registerCategory()
        session.modelCreated = { [weak self] model in
            self?.attach(model)
        }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(appDidEnterBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(appDidBecomeActive), name: UIApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(appWillTerminate), name: UIApplication.willTerminateNotification, object: nil)
        center.addObserver(self, selector: #selector(sceneDidActivate), name: UIScene.didActivateNotification, object: nil)
        for name in [UIScene.willDeactivateNotification, UIScene.didEnterBackgroundNotification, UIScene.didDisconnectNotification] {
            center.addObserver(self, selector: #selector(sceneDidLeave), name: name, object: nil)
        }
        return true
    }

    // MARK: - Lifecycle

    /// Hands the model the notifier and tells it whether the app is in the foreground.
    private func attach(_ model: MessengerModel) {
        model.isInForeground = UIApplication.shared.applicationState != .background
        keepScreenOn(for: model)
        model.enableNotifications(
            notifier,
            senderName: { [weak model] destination in
                guard let model else { return nil }
                return ContactsModel.shared(for: model).name(for: destination)
            },
            preview: { NotificationPreviewEnvironment.settings.preview },
            onMessageSent: {
                // With Instant notifications only the notice and Enable notifications ask.
                guard !InstantNotificationEnvironment.shared.isAvailable else { return }
                // Automated mock runs (screenshots) never ask: the alert would cover the screen.
                guard !MessengerLaunchOptions.current.createsMockIdentity else { return }
                Task { await Self.requestNotificationPermissionIfUndetermined() }
            }
        )
        attachInstantNotifications(to: model)
    }

    /// Lets Instant notifications follow the identity and the connection of a new model, also in
    /// the background, where a removal that is still owed gets its chance. Without the feature
    /// it does nothing.
    private func attachInstantNotifications(to model: MessengerModel) {
        let instant = InstantNotificationEnvironment.shared
        guard instant.isAvailable else { return }
        model.enableInstantNotifications(instant)
        instant.requestDevice { UIApplication.shared.registerForRemoteNotifications() }
        Task {
            #if DEBUG
            await InstantNotificationEnvironment.prepare(model, options: .current)
            #endif
            await instant.refresh()
        }
    }

    /// The app moved to the background: notifications start, the next refresh is scheduled,
    /// and unfinished work gets extra time.
    /// Gives the model the policy that keeps the screen on while a lock would cut its work off,
    /// in place of the one of an earlier model.
    private func keepScreenOn(for model: MessengerModel) {
        screenPolicy?.endAll()
        let policy = BackgroundActivityPolicy(
            holder: screenHolder, scope: .cutOffByLock,
            log: { line in Self.logger.debug("Screen: \(line, privacy: .public)") },
            counts: { [weak model] event in model?.mayKeepScreenOn(event) ?? false }
        )
        policy.observe(.connection(model.connection))
        screenPolicy = policy
        model.backgroundActivity = policy
    }

    /// A window became active. Work whose time ran out while the app was suspended is ended
    /// first, so that it does not hold the screen again.
    @objc private func sceneDidActivate(_ notification: Notification) {
        guard let scene = notification.object as? UIScene else { return }
        screenPolicy?.expireDue()
        screenHolder.windowDidActivate(ObjectIdentifier(scene))
    }

    /// A window is about to become inactive, moved to the background, or was closed.
    @objc private func sceneDidLeave(_ notification: Notification) {
        guard let scene = notification.object as? UIScene else { return }
        screenHolder.windowDidLeave(ObjectIdentifier(scene))
    }

    @objc private func appDidEnterBackground() {
        guard let model = session.model else { return }
        model.appDidEnterBackground()
        scheduleRefresh()
        beginSendOnClose(model)
    }

    /// The app became active: no more notifications, and an engine suspended by a refresh
    /// starts again. Send on close, if any, ends by itself.
    @objc private func appDidBecomeActive() {
        // The permission may have changed in the Settings app.
        Task { await InstantNotificationEnvironment.shared.refresh() }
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
        guard let model = session.model, model.canRefreshInBackground else { return }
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

    /// iOS gave the app its token for alerts from MagHop's server.
    public func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        InstantNotificationEnvironment.shared.useDevice(InstantNotificationEnvironment.device(token: deviceToken))
    }

    /// iOS could not give the app a token.
    public func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        Self.logger.error("No token for alerts: \(error.localizedDescription, privacy: .public)")
        InstantNotificationEnvironment.shared.deviceUnavailable()
    }

    /// Asks for permission to show notifications when the user was never asked. A denial
    /// changes nothing else. Debug runs with `--no-notification-prompt` never ask, so that
    /// screenshots show no system alert.
    nonisolated static func requestNotificationPermissionIfUndetermined() async {
        guard !SystemNotificationPermission.isPromptSuppressed else { return }
        try? await Task.sleep(nanoseconds: UInt64(permissionPromptDelay * 1_000_000_000))
        guard await SystemNotificationPermission.status() == .notRequested else { return }
        await SystemNotificationPermission.ask()
    }

    /// Shows nothing while the app is in the foreground, also no alert of MagHop's server: the
    /// chats show the message already, or once it arrives from the relay.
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

#endif
