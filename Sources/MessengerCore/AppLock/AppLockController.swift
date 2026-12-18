// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import Observation

/// The biometric sensor of the device, whether or not it can be used now.
public enum BiometryKind: Sendable, Equatable {
    case none
    case faceID
    case touchID
    case opticID

    /// The name shown in labels such as "Use Face ID".
    public var name: String {
        switch self {
        case .none: return "PIN"
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        }
    }

    /// The SF Symbol of the sensor.
    public var systemImage: String {
        switch self {
        case .none: return "lock"
        case .faceID: return "faceid"
        case .touchID: return "touchid"
        case .opticID: return "opticid"
        }
    }
}

/// Whether the biometric sensor can be used now.
public enum BiometricAvailability: Sendable, Equatable {
    /// Enrolled and allowed.
    case available
    /// The owner explicitly denied the app access to Face ID: only then is Open Settings offered.
    case denied
    /// Not enrolled, temporarily locked out, or unavailable for another reason.
    case unavailable
    /// The device has no biometric sensor: the opt-in is hidden.
    case unsupported
}

/// The outcome of one biometric evaluation.
public enum BiometricOutcome: Sendable, Equatable {
    /// The owner was verified.
    case success
    /// The owner cancelled or chose Use PIN. Costs no PIN attempt.
    case cancelled
    /// Face ID could not run (locked out, not enrolled, unavailable).
    case unavailable
    /// Face ID access was explicitly denied in the system settings.
    case denied
    /// The system ended the prompt without the owner choosing (the app went inactive, another
    /// system prompt took over). Costs no PIN attempt.
    case interrupted
    /// Any other failure; the fallback stays neutral.
    case failed
}

/// Biometric checks: LocalAuthentication in the app, a stub in tests. Evaluation is
/// biometrics-only; the system passcode is never offered.
@MainActor
public protocol BiometricAuthenticating: AnyObject {
    /// The sensor of the device, also when it can't be used now; `.none` without one.
    var biometry: BiometryKind { get }
    /// Whether the sensor can be used now.
    var availability: BiometricAvailability { get }
    /// The current enrollment (LocalAuthentication's domain state), if it can be read.
    var enrollment: Data? { get }
    /// Asks the system to verify the owner once, with Use PIN as the fallback button.
    func authenticate(reason: String) async -> BiometricOutcome
}

/// The value of the App Lock row in Settings → Privacy.
public enum AppLockMode: Sendable, Equatable {
    case off
    case pin
    case pinAndBiometrics(BiometryKind)

    /// "Off", "PIN" or "PIN & Face ID".
    public var label: String {
        switch self {
        case .off: return "Off"
        case .pin: return "PIN"
        case .pinAndBiometrics(let kind): return "PIN & \(kind.name)"
        }
    }
}

/// Where the app goes once the lock screen is gone, when the unlock asked for it.
public enum AppLockDestination: Sendable, Equatable {
    /// Back up identity, after "Unlock with Face ID" on Forgot your PIN?.
    case backUpIdentity
}

/// The app lock as the screens see it: whether it is on, whether the lock screen is up, and the
/// actions of Settings and of the lock screen. The engine is never paused: messages keep arriving
/// behind the lock. Notification taps and other deep links wait until access is granted.
@MainActor
@Observable
public final class AppLockController {
    /// The UserDefaults key prefix of the marker that this installation turned the lock on.
    /// The marker holds no secret: it only tells a record left by an earlier installation.
    public static let installMarkerKey = "reticulum.appLock.installed"

    /// The Keychain item of the lock.
    public let store: AppLockStore
    /// The saved settings, or nil when the lock is off.
    public private(set) var record: AppLockRecord?
    /// Whether the lock screen is up.
    public private(set) var session: AppLockSession
    /// The sensor of the device.
    public private(set) var biometry: BiometryKind
    /// Whether the sensor can be used now.
    public private(set) var biometricAvailability: BiometricAvailability
    /// Whether a biometric prompt is on screen, which makes the scene inactive without leaving.
    public private(set) var isAuthenticatingWithBiometrics = false
    /// Counts the locked entries (launch, Lock now, a return that locks): the lock screen asks
    /// for Face ID once per entry.
    public private(set) var lockEntry = 0
    /// Whether the scene is active (foreground, no system prompt or app switcher over it). The
    /// lock screen lives in its own window, so it reads the phase here rather than from SwiftUI.
    public private(set) var isSceneActive = false
    /// Whether local data was erased from Forgot your PIN?, until Set up MagHop.
    public private(set) var hasErasedLocalData = false
    /// Where to go after the unlock, when the unlock asked for it.
    public private(set) var pendingDestination: AppLockDestination?
    /// Erases the identity and the local data; set by the app. Returns whether it succeeded.
    @ObservationIgnored public var eraseLocalDataHandler: (@MainActor () async -> Bool)?
    /// Starts the setup after the erasure; set by the app.
    @ObservationIgnored public var setUpHandler: (@MainActor () -> Void)?

    @ObservationIgnored private let biometrics: (any BiometricAuthenticating)?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let clock: @Sendable () -> Date
    /// Whether the last read of the Keychain failed, so the state must be read again.
    @ObservationIgnored private var needsReload = false
    /// Whether the app is in the background, so a deep link waits for the access decision.
    @ObservationIgnored private var isInBackground = false
    /// Deep links waiting for access, run in order after it.
    @ObservationIgnored private var pendingActions: [@MainActor () -> Void] = []
    /// The locked entry whose Face ID prompt was already shown.
    @ObservationIgnored private var promptedEntry = 0
    /// The locked entry whose interrupted automatic prompt was already given another try.
    @ObservationIgnored private var retriedEntry = 0

    /// Loads the lock: a launch with the lock on starts locked. A record left by an earlier
    /// installation is removed first.
    public init(
        store: AppLockStore,
        biometrics: (any BiometricAuthenticating)?,
        defaults: UserDefaults = .standard,
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.store = store
        self.biometrics = biometrics
        self.defaults = defaults
        self.clock = clock
        store.removeIfLeftOver(installMarkerPresent: defaults.bool(forKey: Self.markerKey(store)))
        var loaded: AppLockRecord?
        var unreadable = false
        do throws(AppLockError) {
            loaded = try store.load()
        } catch {
            // Unreadable before the first device unlock: stay locked until it can be read.
            unreadable = true
        }
        record = loaded
        needsReload = unreadable
        session = AppLockSession(lockEnabled: loaded != nil || unreadable)
        biometry = biometrics?.biometry ?? .none
        biometricAvailability = biometrics?.availability ?? .unsupported
        lockEntry = session.isLocked ? 1 : 0
        checkEnrollment()
    }

    /// Whether the app lock is on.
    public var isEnabled: Bool { record != nil }
    /// Whether the lock screen is up.
    public var isLocked: Bool { session.isLocked }
    /// Whether Face ID is turned on and can be used now.
    public var unlocksWithBiometrics: Bool { record?.usesBiometrics == true && biometricAvailability == .available }
    /// Whether the device has a sensor to offer, so Use Face ID is shown.
    public var offersBiometrics: Bool { biometry != .none && biometricAvailability != .unsupported }
    /// The grace period in effect.
    public var gracePeriod: AppLockGracePeriod { record?.gracePeriod ?? .immediately }
    /// Off, PIN or PIN & Face ID, for the row in Settings → Privacy.
    public var mode: AppLockMode {
        guard let record else { return .off }
        return record.usesBiometrics && biometry != .none ? .pinAndBiometrics(biometry) : .pin
    }

    /// How long the wrong-PIN wait still lasts at `date`.
    public func remainingDelay(at date: Date) -> TimeInterval {
        record?.attempts.remainingDelay(now: date) ?? 0
    }

    /// Whether the app content must be covered while the scene is not active (app switcher),
    /// also during Lock after. A biometric prompt alone does not cover or lock.
    public var coversContentWhenInactive: Bool {
        (isEnabled || needsReload) && !isAuthenticatingWithBiometrics
    }

    // MARK: - Scene

    /// Notes when the app went to the background, for the grace period and for deep links.
    public func sceneDidEnterBackground() {
        isSceneActive = false
        isInBackground = true
        session.didEnterBackground(at: clock())
    }

    /// Reads the settings again, locks when the grace period has passed, and runs the deep
    /// links that waited when the app stays unlocked.
    public func sceneDidBecomeActive() {
        let returning = isInBackground
        isInBackground = false
        if needsReload {
            do throws(AppLockError) {
                let loaded = try store.load()
                needsReload = false
                record = loaded
                if loaded == nil {
                    session.unlock()
                }
            } catch {
                // Still unreadable: stay locked and try again at the next return.
            }
        }
        refreshBiometrics()
        let wasLocked = session.isLocked
        session.didBecomeActive(at: clock(), lockEnabled: isEnabled || needsReload, gracePeriod: gracePeriod)
        if session.isLocked, returning || !wasLocked {
            lockEntry += 1
        }
        isSceneActive = true
        if !session.isLocked {
            runPendingActions()
        }
    }

    /// Notes that the scene left the active phase without going to the background (a system
    /// prompt, the app switcher, Control Center), or that it was already active at launch.
    public func setSceneActive(_ active: Bool) {
        isSceneActive = active
    }

    /// Reads the sensor's state again and turns Face ID off after an enrollment change.
    public func refreshBiometrics() {
        biometry = biometrics?.biometry ?? .none
        biometricAvailability = biometrics?.availability ?? .unsupported
        checkEnrollment()
    }

    /// Runs `action` now when the app is accessible, else once the owner unlocked: a tapped
    /// notification or another deep link never shows content before the unlock.
    public func performAfterAccess(_ action: @escaping @MainActor () -> Void) {
        if session.isLocked || ((isEnabled || needsReload) && isInBackground) {
            pendingActions.append(action)
        } else {
            action()
        }
    }

    /// Whether the lock screen should ask for Face ID now: once per locked entry, when Face ID
    /// is on and can be used. The first caller of an entry gets true.
    public func claimBiometricPrompt() -> Bool {
        guard session.isLocked, unlocksWithBiometrics, !hasErasedLocalData, !isAuthenticatingWithBiometrics,
              lockEntry != promptedEntry else { return false }
        promptedEntry = lockEntry
        return true
    }

    /// Whether the lock screen should open the Face ID prompt by itself now, without a tap:
    /// once per locked entry (a cold start, Lock now, or a return after the lock delay), only
    /// while the scene is active, and only when Face ID is on and can be used. The prompt
    /// itself makes the scene inactive, so this never asks twice for the same entry. The first
    /// caller of an entry gets true.
    public func claimAutomaticBiometricPrompt() -> Bool {
        guard isSceneActive else { return false }
        return claimBiometricPrompt()
    }

    /// Gives an automatic prompt that the system interrupted (not the owner) one more try at
    /// the next activation of the same entry. A cancel or a failure never comes back by itself.
    /// Returns whether the entry may be asked again.
    @discardableResult
    public func releaseInterruptedPrompt() -> Bool {
        guard session.isLocked, promptedEntry == lockEntry, retriedEntry != lockEntry else { return false }
        retriedEntry = lockEntry
        promptedEntry = 0
        return true
    }

    /// Forgets the destination after the app opened it.
    public func clearPendingDestination() {
        pendingDestination = nil
    }

    // MARK: - Unlocking

    /// Checks `pin` without changing the lock screen; wrong PINs count toward the shared wait.
    public func check(pin: String) async -> AppLockVerification? {
        let store = store
        let now = clock()
        let result = await Task.detached(priority: .userInitiated) { () -> Result<AppLockVerification, AppLockError> in
            do throws(AppLockError) {
                return .success(try store.verify(pin, now: now))
            } catch {
                return .failure(error)
            }
        }.value
        record = try? store.load()
        return try? result.get()
    }

    /// Checks `pin` on the lock screen and unlocks when it is right.
    public func unlock(pin: String) async -> AppLockVerification? {
        let result = await check(pin: pin)
        if result == .unlocked {
            grantAccess()
        }
        return result
    }

    /// Asks for Face ID once and unlocks on success. A cancelled or failed scan costs no PIN
    /// attempt and leaves the wrong-PIN wait as it is. With `destination`, the app opens it
    /// after the unlock (Back up identity from Forgot your PIN?).
    public func unlockWithBiometrics(then destination: AppLockDestination? = nil) async -> BiometricOutcome {
        refreshBiometrics()
        guard let biometrics, record?.usesBiometrics == true else { return .unavailable }
        switch biometricAvailability {
        case .available: break
        case .denied: return .denied
        case .unavailable, .unsupported: return .unavailable
        }
        let outcome = await authenticate(biometrics, reason: "Unlock MagHop")
        guard outcome == .success else {
            refreshBiometrics()
            return outcome
        }
        if let destination {
            pendingDestination = destination
        }
        grantAccess()
        return .success
    }

    /// Locks at once (Lock now).
    public func lockNow() {
        guard isEnabled else { return }
        refreshBiometrics()
        session.lock()
        lockEntry += 1
    }

    // MARK: - Settings

    /// Turns the lock on with a confirmed `pin`; the app stays unlocked and Face ID stays off
    /// until an explicit opt-in. Returns whether it was saved.
    public func enable(pin: String) async -> Bool {
        let store = store
        let saved = await Task.detached(priority: .userInitiated) {
            (try? store.enable(pin: pin)) != nil
        }.value
        guard saved else { return false }
        defaults.set(true, forKey: Self.markerKey(store))
        record = try? store.load()
        return record != nil
    }

    /// Replaces the PIN after the current one was checked and the new one confirmed. The old
    /// PIN stays until this succeeds. Returns whether it was saved.
    public func changePIN(to pin: String) async -> Bool {
        let store = store
        let saved = await Task.detached(priority: .userInitiated) {
            (try? store.changePIN(to: pin)) != nil
        }.value
        record = try? store.load()
        return saved
    }

    /// Turns the lock and Face ID off after the PIN was checked and Turn Off confirmed.
    /// Returns whether it was removed.
    @discardableResult
    public func disable() -> Bool {
        guard (try? store.disable()) != nil else { return false }
        defaults.removeObject(forKey: Self.markerKey(store))
        record = nil
        session.unlock()
        runPendingActions()
        return true
    }

    /// Turns Face ID on after the PIN was checked: asks the system once and saves the choice
    /// only on success. Returns the outcome; `.denied` offers Open Settings.
    public func enableBiometrics() async -> BiometricOutcome {
        refreshBiometrics()
        guard let biometrics, isEnabled else { return .unavailable }
        switch biometricAvailability {
        case .available: break
        case .denied: return .denied
        case .unavailable, .unsupported: return .unavailable
        }
        let outcome = await authenticate(biometrics, reason: "Use \(biometry.name) to unlock MagHop on this device.")
        guard outcome == .success else {
            refreshBiometrics()
            return outcome
        }
        guard (try? store.setUsesBiometrics(true, enrollment: biometrics.enrollment)) != nil else { return .failed }
        record = try? store.load()
        return .success
    }

    /// Turns Face ID off after the PIN was checked; the PIN stays.
    public func disableBiometrics() {
        try? store.setUsesBiometrics(false)
        record = try? store.load()
    }

    /// Changes the grace period after the PIN was checked.
    public func setGracePeriod(_ period: AppLockGracePeriod) {
        try? store.setGracePeriod(period)
        record = try? store.load()
    }

    // MARK: - Forgotten PIN

    /// Erases the identity and the local data after the separate confirmation, then removes
    /// the lock. The lock screen stays up with "Local data erased" until Set up MagHop.
    /// Returns whether the data was erased; nothing changes on failure.
    public func eraseLocalData() async -> Bool {
        guard let eraseLocalDataHandler, await eraseLocalDataHandler() else { return false }
        try? store.disable()
        defaults.removeObject(forKey: Self.markerKey(store))
        record = nil
        pendingActions.removeAll()
        pendingDestination = nil
        hasErasedLocalData = true
        session.lock()
        return true
    }

    /// Set up MagHop after the erasure: removes the lock screen and starts the setup.
    public func finishErasure() {
        hasErasedLocalData = false
        session.unlock()
        setUpHandler?()
    }

    // MARK: - Private

    /// Removes the lock screen and runs the deep links that waited for it.
    private func grantAccess() {
        session.unlock()
        runPendingActions()
    }

    /// Runs the deep links that waited for access.
    private func runPendingActions() {
        let actions = pendingActions
        pendingActions.removeAll()
        for action in actions {
            action()
        }
    }

    /// Turns Face ID off when the enrollment changed since the opt-in: the owner must use the
    /// PIN and opt in again.
    private func checkEnrollment() {
        guard let record, record.usesBiometrics, let saved = record.biometricEnrollment,
              let current = biometrics?.enrollment, current != saved else { return }
        try? store.setUsesBiometrics(false)
        self.record = try? store.load()
    }

    /// Asks the system for a biometric check, noting the prompt for the privacy cover.
    private func authenticate(_ biometrics: any BiometricAuthenticating, reason: String) async -> BiometricOutcome {
        isAuthenticatingWithBiometrics = true
        defer { isAuthenticatingWithBiometrics = false }
        return await biometrics.authenticate(reason: reason)
    }

    /// The UserDefaults key of the install marker of `store`'s account.
    private static func markerKey(_ store: AppLockStore) -> String {
        "\(installMarkerKey).\(store.account)"
    }
}
