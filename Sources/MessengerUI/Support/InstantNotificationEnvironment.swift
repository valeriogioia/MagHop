// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import RNSKit
import UserNotifications

/// The system's notification permission: the one place that reads it and asks for it.
@MainActor
enum SystemNotificationPermission {
    /// Plays the permission for the demo boards; nil uses the system's.
    static var sample: NotificationAuthorization.Status?

    /// The current state.
    static func status() async -> NotificationAuthorization.Status {
        if let sample { return sample }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return NotificationAuthorization.status(of: settings.authorizationStatus)
    }

    /// Shows the system question and returns once it was answered.
    static func ask() async {
        if let sample {
            if sample == .notRequested { self.sample = .authorized }
            return
        }
        do {
            _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])
        } catch {
            #if os(macOS)
            NSLog("MagHop notification authorization failed: %@", String(describing: error))
            #endif
        }
    }
}

extension NotificationAuthorization.Status {
    /// The answer that decides about Instant notifications; nil while it is not known.
    var permission: NotificationPermission? {
        switch self {
        case .unknown: return nil
        case .notRequested: return .undecided
        case .denied: return .denied
        case .authorized, .provisional: return .allowed
        }
    }
}

extension SystemNotificationPermission {
    /// Whether this debug run must never ask by itself (`--no-notification-prompt`), so that
    /// screenshots show no system alert.
    nonisolated static var isPromptSuppressed: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("--no-notification-prompt")
        #else
        false
        #endif
    }
}

/// Instant notifications of this process (MH-001), and the one place that decides whether the
/// app has them.
@MainActor
enum InstantNotificationEnvironment {
    /// The demo states of `--instant-notifications`, with the mock engine only.
    enum Sample: String, CaseIterable {
        /// The feature with a stand-in for the server and the system's own permission.
        case demo
        /// The notice, with nobody asked yet.
        case notice
        /// The notice after an update, with the permission given before.
        case update
        /// The switch on and the address linked.
        case on
        /// The permission allows quiet delivery.
        case quiet
        /// The switch off.
        case off
        /// The switch on, with no server in reach.
        case pending
        /// The switch turned off with no server in reach.
        case removing
        /// The switch on, without MagHop's server.
        case other
        /// Notifications refused.
        case denied
        /// The notice completed, with nobody asked yet.
        case ask

        /// The permission the state plays; nil uses the system's.
        var permission: NotificationAuthorization.Status? {
            switch self {
            case .demo: return nil
            case .notice, .ask: return .notRequested
            case .quiet: return .provisional
            case .denied: return .denied
            default: return .authorized
            }
        }

        /// Whether the state starts with the notice.
        var showsNotice: Bool { self == .notice || self == .update }
    }

    /// The state of this process. It does nothing without a service.
    static let shared: InstantNotifications = make(options: .current)

    /// The service that links this device, and with it the switch of the whole feature.
    ///
    /// It is off until the feature ships (`isReleased`): every build without a demo state has no
    /// service, so it shows no notice and no switch, asks for the permission as before, and links
    /// nothing.
    static func service(options: MessengerLaunchOptions) -> (any InstantNotificationService)? {
        #if DEBUG && os(iOS)
        if sample(options: options) != nil { return demoService }
        #endif
        #if os(iOS)
        guard isReleased || usesLocalService(options: options), !options.useMockEngine,
              let destination = NotifierDestination(publicKey: NotifierKey.current) else { return nil }
        return NotifierLinkService(service: destination, server: NotifierKey.server) { identity, configuration in
            EngineFactory.makeRequestEngine(identity: identity, configuration: configuration)
        }
        #else
        return nil
        #endif
    }

    /// Whether the app has the feature. Turning it on also needs the push entitlement.
    nonisolated static var isReleased: Bool { false }

    /// Whether a debug run asks for the service that `tools/local` of maghop-notifier runs on this
    /// Mac (`--instant-notifications local`, with the real engine).
    static func usesLocalService(options: MessengerLaunchOptions) -> Bool {
        #if DEBUG
        options.instantNotifications == "local"
        #else
        false
        #endif
    }

    /// How Apple reaches this app with the token iOS gave it.
    static func device(token: Data) -> NotificationDevice {
        NotificationDevice(token: token, environment: PushEnvironment.current)
    }

    /// Makes the state for a launch: demo runs and runs with the local service keep their own file,
    /// apart from the real one.
    static func make(options: MessengerLaunchOptions) -> InstantNotifications {
        let name = options.useMockEngine ? "InstantNotifications-Mock"
            : usesLocalService(options: options) ? "InstantNotifications-Local" : "InstantNotifications"
        let directory = (try? MessengerStore.defaultDirectory(name: name))
            ?? URL.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
        let storage = InstantNotificationStorage(directory: directory)
        #if DEBUG
        if let sample = sample(options: options) {
            if options.resetData || sample != .demo { storage.erase() }
            SystemNotificationPermission.sample = sample.permission
        }
        #endif
        let service = service(options: options)
        let state = InstantNotifications(
            service: service,
            storage: storage,
            permission: NotificationPermissionAccess(
                current: { await SystemNotificationPermission.status().permission },
                ask: {
                    guard !SystemNotificationPermission.isPromptSuppressed else { return }
                    await SystemNotificationPermission.ask()
                }
            )
        )
        #if DEBUG
        if service is DemoInstantNotificationService {
            // The stand-in needs no token of Apple.
            state.useDevice(NotificationDevice(token: Data(repeating: 0, count: 32), environment: .sandbox))
        }
        #endif
        return state
    }

    #if DEBUG
    /// The stand-in for the server.
    private static let demoService = DemoInstantNotificationService()

    /// The demo state asked by the launch options, with the mock engine only.
    static func sample(options: MessengerLaunchOptions) -> Sample? {
        options.useMockEngine ? options.instantNotifications.flatMap(Sample.init(rawValue:)) : nil
    }

    /// Brings a new model to the demo state.
    static func prepare(_ model: MessengerModel, options: MessengerLaunchOptions) async {
        guard let sample = sample(options: options), sample != .demo else { return }
        if sample != .other {
            _ = await ServersModel(model: model).addMagHopServer()
        }
        guard !sample.showsNotice else { return }
        if sample == .pending { await demoService.setOnline(false) }
        await shared.completeNotice(isEnabled: sample != .off, asks: sample != .ask)
        if sample == .removing {
            // Turned off once the server knows the link.
            while shared.registration != .active { try? await Task.sleep(for: .milliseconds(50)) }
            await demoService.setOnline(false)
            shared.setEnabled(false)
        }
    }
    #endif
}
