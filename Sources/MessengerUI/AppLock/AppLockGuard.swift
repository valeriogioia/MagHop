// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Where the app lock lives for a launch: the Keychain item (a separate one for the mock engine),
/// the sensor, and the screenshot states of `--screen app-lock…`.
@MainActor
enum AppLockEnvironment {
    /// The Keychain account of the lock used with the mock engine, apart from the real one.
    static let mockAccount = "app-lock.mock"
    /// The sample PIN of the screenshot states (the boards' standalone example). It lives in an
    /// in-memory store only.
    static let screenshotPIN = "246810"

    /// The screenshot states (`--screen`), all on a throwaway in-memory store.
    enum Screenshot: String {
        /// Settings → Privacy with the App Lock row, off (`lkPrivacy`).
        case privacy = "app-lock-privacy"
        /// Settings → Privacy → App Lock, off (`lkOff`).
        case settings = "app-lock"
        /// Create PIN (`lkCreate`).
        case setup = "app-lock-setup"
        /// App Lock on with PIN & Face ID (`lkOn`).
        case settingsOn = "app-lock-on"
        /// Enter current PIN before Change PIN (`lkVerify`).
        case verify = "app-lock-verify"
        /// Lock after (`lkDelay`).
        case delay = "app-lock-delay"
        /// MagHop is locked, with Unlock with Face ID (`lkFace`).
        case locked = "app-lock-locked"
        /// Enter PIN without Face ID (`lkUnlock`).
        case pin = "app-lock-pin"
        /// Enter PIN after Face ID could not run (`lkFallback`).
        case unavailable = "app-lock-unavailable"
        /// The wait after six wrong PINs (`lkWait`).
        case delayed = "app-lock-delayed"
        /// Forgot your PIN? with Face ID available (`lkForgot`).
        case forgot = "app-lock-forgot"
        /// Erase local data? over Forgot your PIN? (`lkErase`).
        case erase = "app-lock-erase"
        /// The app switcher cover (`lkCover`).
        case cover = "app-lock-cover"

        /// The screens under Settings this state opens, if any.
        var settingsPath: [MainRoute]? {
            switch self {
            case .privacy: return [.settings, .privacy]
            case .settings, .setup, .settingsOn, .verify, .delay: return [.settings, .privacy, .appLock]
            case .locked, .pin, .unavailable, .delayed, .forgot, .erase, .cover: return nil
            }
        }

        /// Whether the state has the lock turned on.
        var lockEnabled: Bool {
            switch self {
            case .privacy, .settings, .setup: return false
            default: return true
            }
        }

        /// The PIN flow App Lock opens at once, if any.
        var initialFlow: AppLockSettingsView.Flow? {
            switch self {
            case .setup: return .create
            case .verify: return .change
            case .delay: return .timing
            default: return nil
            }
        }
    }

    /// The controller of this process, made once.
    private static var shared: AppLockController?

    /// The Keychain item of the lock for `options`. Notifications read it too, also when the
    /// system launched the app in the background without a window.
    static func store(options: MessengerLaunchOptions) -> AppLockStore {
        AppLockStore(
            secrets: MessengerBootstrap.secretStore(service: MessengerBootstrap.keychainService),
            account: options.useMockEngine ? mockAccount : AppLockStore.defaultAccount
        )
    }

    /// The screenshot state asked by the launch options, with the mock engine only.
    static func screenshot(options: MessengerLaunchOptions) -> Screenshot? {
        guard options.useMockEngine, let screen = options.screen else { return nil }
        return Screenshot(rawValue: screen)
    }

    /// The controller of this process for `options`.
    static func controller(options: MessengerLaunchOptions) -> AppLockController {
        if let shared {
            return shared
        }
        let controller: AppLockController
        if let screenshot = screenshot(options: options) {
            controller = screenshotController(screenshot)
        } else {
            controller = AppLockController(store: store(options: options), biometrics: SystemBiometrics())
        }
        shared = controller
        return controller
    }

    /// A controller on an in-memory store, prepared for a screenshot state.
    private static func screenshotController(_ screenshot: Screenshot) -> AppLockController {
        let store = AppLockStore(secrets: InMemoryKeychain(), account: mockAccount, iterations: 1_000)
        let defaults = UserDefaults(suiteName: "reticulum.appLock.screenshot") ?? .standard
        defaults.removePersistentDomain(forName: "reticulum.appLock.screenshot")
        let biometrics = ScreenshotBiometrics(
            availability: screenshot == .unavailable ? .unavailable : .available,
            outcome: screenshot.settingsPath != nil ? .success : .cancelled
        )
        if screenshot.lockEnabled {
            try? store.enable(pin: screenshotPIN)
            if screenshot != .pin {
                try? store.setUsesBiometrics(true, enrollment: biometrics.enrollment)
            }
        }
        if screenshot == .delayed {
            // Five wrong PINs a while ago, then a sixth now: the 5-minute wait of the board.
            let earlier = Date().addingTimeInterval(-120)
            for _ in 0..<AppLockAttempts.freeAttempts {
                _ = try? store.verify("000000", now: earlier)
            }
            _ = try? store.verify("000000")
        }
        if screenshot.lockEnabled {
            defaults.set(true, forKey: "\(AppLockController.installMarkerKey).\(mockAccount)")
        }
        return AppLockController(store: store, biometrics: biometrics, defaults: defaults)
    }

    /// Finishes a screenshot state that needs the lock on but unlocked.
    static func prepare(_ controller: AppLockController, options: MessengerLaunchOptions) async {
        guard let screenshot = screenshot(options: options) else { return }
        if screenshot.settingsPath != nil || screenshot == .cover, controller.isLocked {
            _ = await controller.unlock(pin: screenshotPIN)
        }
    }
}

/// Puts the lock screen over the app while it is locked, and a privacy cover over it while the
/// app is in the app switcher or the background with the lock on, also during Lock after. The
/// content stays alive underneath, so the engine keeps receiving messages.
///
/// On iOS both live in a window above the app's own in every scene, so sheets, alerts and the
/// keyboard that were open stay covered too.
struct AppLockGuard: ViewModifier {
    /// What covers the app.
    enum Shield: Equatable {
        case none
        case lockScreen
        case cover
    }

    let options: MessengerLaunchOptions
    /// Erases the identity and the local data (Forgot your PIN? → Erase local data…).
    let eraseLocalData: @MainActor () async -> Bool
    /// Opens the setup after the erasure (Set up MagHop).
    let setUp: @MainActor () -> Void
    @ViewState private var lock: AppLockController
    @Environment(\.scenePhase) private var scenePhase
    /// Whether the app was locked when the scene last left the active phase (a cold start
    /// always is). When the lock then opens while the scene is still inactive, as when Face ID
    /// succeeds while its system prompt is dismissing, no content was visible before the
    /// prompt, so the destination shows at once instead of a privacy cover frame; the cover
    /// still comes back in the background.
    @ViewState private var lockedWhenInactive: Bool
    #if os(iOS)
    @ViewState private var presenter = AppLockWindowPresenter()
    #else
    /// This scene, for the sheet covers shared by the main window and Settings.
    @ViewState private var sceneID = UUID()
    #endif

    /// Creates the guard with the controller of this process.
    init(
        options: MessengerLaunchOptions,
        eraseLocalData: @escaping @MainActor () async -> Bool,
        setUp: @escaping @MainActor () -> Void
    ) {
        self.options = options
        self.eraseLocalData = eraseLocalData
        self.setUp = setUp
        let controller = AppLockEnvironment.controller(options: options)
        _lock = ViewState(initialValue: controller)
        _lockedWhenInactive = ViewState(initialValue: controller.isLocked)
    }

    /// What must cover the app now.
    private var shield: Shield {
        if lock.isLocked {
            return .lockScreen
        }
        if AppLockEnvironment.screenshot(options: options) == .cover {
            return .cover
        }
        if scenePhase == .inactive, lockedWhenInactive {
            // Hand off to the destination right after an unlock during a system prompt.
            return .none
        }
        return scenePhase != .active && lock.coversContentWhenInactive ? .cover : .none
    }

    #if os(macOS)
    /// Closes a file in Quick Look and a video in its window, which a cover cannot follow, while the
    /// app is locked, and while it is covered with another app in front.
    static func closeViewers(for shield: Shield, isActive: Bool) {
        guard shield == .lockScreen || (shield == .cover && !isActive) else { return }
        MacQuickLook.close()
        VideoWindow.close()
    }
    #endif

    /// The content with the lock screen or the cover on top.
    func body(content: Content) -> some View {
        content
            .accessibilityHidden(lock.isLocked)
            .environment(lock)
            .onChange(of: lock.isLocked) { _, isLocked in
                // Nothing goes on playing behind the lock screen.
                if isLocked { VideoPlaybackController.shared.pause() }
            }
            #if os(iOS)
            .onChange(of: shield, initial: true) { _, shield in
                if shield == .none {
                    presenter.hide()
                } else {
                    presenter.show {
                        AppLockShieldView(lock: lock, options: options).magHopAppearance()
                    }
                }
            }
            #else
            .overlay {
                if shield != .none {
                    AppLockShieldView(lock: lock, options: options)
                }
            }
            .onChange(of: shield, initial: true) { _, shield in
                // Sheets are windows of their own on the Mac: cover them too.
                MacSheetCover.update(covered: shield != .none, scene: sceneID)
                Self.closeViewers(for: shield, isActive: NSApp.isActive)
                // The PIN takes the keyboard while locked: give each window its focus back.
                if shield == .none {
                    MacFocusMemory.restore()
                } else {
                    MacFocusMemory.remember()
                }
            }
            .onDisappear {
                // A closed Settings window no longer holds the sheets covered.
                MacSheetCover.update(covered: false, scene: sceneID)
            }
            #endif
            .onChange(of: scenePhase, initial: true) { previous, phase in
                if previous == .active, phase != .active {
                    lockedWhenInactive = lock.isLocked
                }
                guard previous != phase else {
                    // The first value at launch: only note whether the scene is active yet.
                    lock.setSceneActive(phase == .active)
                    return
                }
                switch phase {
                case .background:
                    lock.sceneDidEnterBackground()
                case .active:
                    lock.sceneDidBecomeActive()
                default:
                    lock.setSceneActive(false)
                }
            }
            .task {
                lock.eraseLocalDataHandler = eraseLocalData
                lock.setUpHandler = setUp
                await AppLockEnvironment.prepare(lock, options: options)
            }
    }
}

/// The lock screen while locked, else the privacy cover: an opaque canvas with the stationary
/// app mark, never a chat, a name or the keyboard.
struct AppLockShieldView: View {
    let lock: AppLockController
    let options: MessengerLaunchOptions

    /// The lock screen or the cover.
    var body: some View {
        Group {
            if lock.isLocked {
                AppLockScreen(
                    lock: lock,
                    initialMode: AppLockEnvironment.screenshot(options: options).flatMap(AppLockScreen.Mode.init(screenshot:)),
                    promptsAtOnce: AppLockEnvironment.screenshot(options: options) == nil
                )
                .appLockPadColumn()
                .measuresDuoFold()
            } else {
                AppLockCover()
            }
        }
    }
}

/// The layout of the lock screen on iPad (design/ipad boards, `locked`): one centered column
/// over the whole window, whatever its width, with the actions right below the message
/// instead of at the bottom edge. iPhone keeps the full-screen lock screen.
enum AppLockPadLayout {
    /// The widest column of the lock screen on iPad.
    static let columnWidth: CGFloat = 440
    /// The tallest column, so the keypad and the actions stay near the middle of a tall window.
    static let columnHeight: CGFloat = 720

    /// Whether the app runs on iPad.
    static var isPad: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad
        #else
        false
        #endif
    }
}

/// Centers the lock screen in its iPad column over the opaque canvas; nothing on iPhone.
private struct AppLockPadColumn: ViewModifier {
    /// The content, in its column on iPad.
    @ViewBuilder
    func body(content: Content) -> some View {
        if AppLockPadLayout.isPad {
            content
                .frame(maxWidth: AppLockPadLayout.columnWidth, maxHeight: AppLockPadLayout.columnHeight)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(MagHopSurface.background.ignoresSafeArea())
                .environment(\.isAppLockPadColumn, true)
        } else {
            content
        }
    }
}

/// Whether the view is the lock screen in its iPad column.
private struct AppLockPadColumnKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Whether the view is the lock screen in its iPad column, where the PIN screen and the
    /// actions stay in one centered group; false on iPhone and in Settings.
    var isAppLockPadColumn: Bool {
        get { self[AppLockPadColumnKey.self] }
        set { self[AppLockPadColumnKey.self] = newValue }
    }
}

extension View {
    /// On iPad, centers the lock screen in one column over the whole window (`AppLockPadLayout`).
    func appLockPadColumn() -> some View {
        modifier(AppLockPadColumn())
    }
}

/// The app switcher cover (`lkCover`): the opaque background and the app mark in the middle.
struct AppLockCover: View {
    /// The canvas and the mark.
    var body: some View {
        MagHopSurface.background
            .ignoresSafeArea()
            .overlay {
                MagHopMark()
                    .frame(width: 96, height: 96)
            }
            .accessibilityHidden(true)
    }
}

#if os(iOS)
/// Shows the shield in a window above the app's windows in every scene, so that it covers any
/// sheet or alert before the system takes the app switcher snapshot, and gives the keyboard back
/// to the app's window when it goes away.
@MainActor
final class AppLockWindowPresenter {
    private var windows: [ObjectIdentifier: UIWindow] = [:]
    private var previousKeyWindows: [ObjectIdentifier: UIWindow] = [:]
    /// The field that had the keyboard when the shield came up, focused again when it goes.
    private weak var previousResponder: UIResponder?

    /// Shows the view `make` builds above the app in each scene that has no shield yet.
    func show(_ make: () -> some View) {
        if windows.isEmpty {
            previousResponder = UIResponder.current
        }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for scene in scenes {
            let id = ObjectIdentifier(scene)
            if let window = windows[id] {
                window.isHidden = false
                continue
            }
            if let key = scene.keyWindow {
                previousKeyWindows[id] = key
            }
            let window = UIWindow(windowScene: scene)
            window.windowLevel = .alert + 1
            let host = UIHostingController(rootView: AnyView(make()))
            host.view.backgroundColor = .clear
            window.rootViewController = host
            window.makeKeyAndVisible()
            windows[id] = window
        }
    }

    /// Removes the windows and makes the app's windows key again, then gives the keyboard back
    /// to the field that had it (the composer, Search, a sheet's field) and moves VoiceOver back
    /// to the app.
    func hide() {
        guard !windows.isEmpty else { return }
        for (id, window) in windows {
            window.isHidden = true
            previousKeyWindows[id]?.makeKey()
        }
        windows.removeAll()
        previousKeyWindows.removeAll()
        let responder = previousResponder
        previousResponder = nil
        if let view = responder as? UIView, view.window != nil, !view.isFirstResponder {
            view.becomeFirstResponder()
        }
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }
}

/// Finds the first responder of the key window by sending it an action.
@MainActor
private extension UIResponder {
    /// The responder found by the latest `current` call.
    static weak var found: UIResponder?

    /// The first responder of the key window, if any.
    static var current: UIResponder? {
        found = nil
        UIApplication.shared.sendAction(#selector(UIResponder.reportAsFirstResponder(_:)), to: nil, from: nil, for: nil)
        return found
    }

    /// Records the receiver, which is the first responder the action reached.
    @objc func reportAsFirstResponder(_ sender: Any?) {
        UIResponder.found = self
    }
}
#endif

#if os(macOS)
/// The keyboard focus of each window from before the lock screen or the cover went up, given
/// back once they come down, so a draft or a search field keeps the focus across App Lock
/// (design/macos/README.md "Restore focus after authentication").
@MainActor
enum MacFocusMemory {
    /// A window's first responder, held weakly so a closed window or view is simply skipped.
    private struct Entry {
        weak var window: NSWindow?
        weak var responder: NSResponder?
    }

    /// The remembered focus, or nil when nothing is covered.
    private static var entries: [Entry]?

    /// Remembers every window's first responder, once per lock: a later shield change (the
    /// cover becoming the lock screen) keeps the focus from before the first one.
    static func remember() {
        guard entries == nil else { return }
        entries = NSApp.windows.compactMap { window in
            guard window.isVisible, let responder = window.firstResponder, responder !== window else { return nil }
            return Entry(window: window, responder: responder)
        }
    }

    /// Gives each window its remembered first responder back when it is still in that window,
    /// after the lock screen has left the view hierarchy.
    static func restore() {
        guard let remembered = entries else { return }
        entries = nil
        DispatchQueue.main.async {
            for entry in remembered {
                guard let window = entry.window, let responder = entry.responder else { continue }
                if let view = responder as? NSView, view.window !== window { continue }
                window.makeFirstResponder(responder)
            }
        }
    }
}
#endif

extension View {
    /// Locks the app with the PIN or Face ID while App Lock is on (Settings → Privacy → App Lock).
    func appLock(
        options: MessengerLaunchOptions,
        eraseLocalData: @escaping @MainActor () async -> Bool,
        setUp: @escaping @MainActor () -> Void
    ) -> some View {
        modifier(AppLockGuard(options: options, eraseLocalData: eraseLocalData, setUp: setUp))
    }
}
