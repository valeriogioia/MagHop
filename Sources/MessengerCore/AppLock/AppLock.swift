// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CryptoKit
import Foundation

/// The PIN of the app lock: exactly six ASCII digits, leading zeros included.
public enum AppLockPIN {
    /// The number of digits of a PIN.
    public static let length = 6

    /// Whether `pin` is exactly six ASCII digits.
    public static func isValid(_ pin: String) -> Bool {
        pin.utf8.count == length && pin.utf8.allSatisfy { $0 >= 0x30 && $0 <= 0x39 }
    }

    /// The ASCII digits of `input`, at most six: what a PIN field keeps of typed or pasted text.
    public static func sanitized(_ input: String) -> String {
        String(String.UnicodeScalarView(input.unicodeScalars.lazy.filter { $0.value >= 0x30 && $0.value <= 0x39 }.prefix(length)))
    }
}

/// A salted PBKDF2-HMAC-SHA256 hash of a PIN. The PIN itself is never stored.
public struct AppLockPINHash: Codable, Equatable, Sendable {
    /// The iteration count of new hashes: about 0.1 s on a recent iPhone, so each guess costs
    /// time even before the attempt limiter applies.
    public static let defaultIterations: UInt32 = 210_000
    /// The length of the random salt, in bytes.
    public static let saltLength = 16
    /// The largest iteration count accepted from storage, so a damaged record cannot stall
    /// the app for minutes.
    static let maximumIterations: UInt32 = 10_000_000

    /// The random salt.
    public var salt: Data
    /// The PBKDF2 iteration count.
    public var iterations: UInt32
    /// The 32-byte derived hash.
    public var hash: Data

    /// Creates a hash from its stored parts.
    public init(salt: Data, iterations: UInt32, hash: Data) {
        self.salt = salt
        self.iterations = iterations
        self.hash = hash
    }

    /// Hashes `pin` with a fresh random salt (or `salt`, for tests).
    ///
    /// - Throws: `AppLockError.invalidPIN` when `pin` is not six digits,
    ///   `AppLockError.hashingFailed` when the derivation or the random generator fails.
    public static func make(pin: String, iterations: UInt32 = defaultIterations, salt: Data? = nil) throws(AppLockError) -> AppLockPINHash {
        guard AppLockPIN.isValid(pin) else { throw .invalidPIN }
        let saltBytes: Data
        if let salt {
            saltBytes = salt
        } else {
            saltBytes = try randomSalt()
        }
        let hash = try derive(pin: pin, salt: saltBytes, iterations: iterations)
        return AppLockPINHash(salt: saltBytes, iterations: iterations, hash: hash)
    }

    /// Whether `pin` derives this hash. The comparison takes the same time wherever the
    /// bytes differ. A malformed stored hash never matches.
    public func matches(_ pin: String) -> Bool {
        guard AppLockPIN.isValid(pin), !salt.isEmpty, iterations > 0, iterations <= Self.maximumIterations,
              hash.count == IdentityBackupFormat.derivedKeyLength,
              let candidate = try? Self.derive(pin: pin, salt: salt, iterations: iterations) else { return false }
        var difference: UInt8 = 0
        for (a, b) in zip(candidate, hash) {
            difference |= a ^ b
        }
        return difference == 0
    }

    /// PBKDF2-HMAC-SHA256 of `pin`, through the identity backup's key derivation.
    private static func derive(pin: String, salt: Data, iterations: UInt32) throws(AppLockError) -> Data {
        do {
            let key = try IdentityBackup.deriveKey(password: pin, salt: salt, iterations: iterations)
            return key.withUnsafeBytes { Data($0) }
        } catch {
            throw .hashingFailed
        }
    }

    /// A fresh random salt.
    private static func randomSalt() throws(AppLockError) -> Data {
        do {
            return try IdentityBackup.randomBytes(count: saltLength)
        } catch {
            throw .hashingFailed
        }
    }
}

/// Errors of the app lock.
public enum AppLockError: Error, Equatable, Sendable {
    /// The PIN is not six digits.
    case invalidPIN
    /// The PIN could not be hashed.
    case hashingFailed
    /// The app lock is off: there is no PIN to check or change.
    case notEnabled
    /// The Keychain could not be read or written.
    case storageFailed
}

/// The wrong-PIN counter and the waits it imposes: one budget, persisted across launches, for
/// every PIN check (unlock, App Lock settings, identity replacement). Four wrong PINs are free;
/// the 5th, 6th, 7th, and 8th and later wrong PINs wait 1, 5, 15 and 60 minutes. Nothing is ever
/// erased. A cancelled Face ID scan is not a wrong PIN. Only a correct PIN resets the budget.
public struct AppLockAttempts: Codable, Equatable, Sendable {
    /// The wrong PINs allowed before the first wait.
    public static let freeAttempts = 5
    /// The waits after the 5th, 6th, 7th, and 8th and later wrong PINs.
    public static let delays: [TimeInterval] = [60, 300, 900, 3600]

    /// The wrong PINs since the last correct one.
    public private(set) var failures = 0
    /// When the current wait started, if one is running.
    public private(set) var lockedAt: Date?
    /// When the current wait ends, if one is running.
    public private(set) var lockedUntil: Date?

    /// No wrong PIN yet.
    public init() {}

    /// The wait that follows `failures` wrong PINs: zero before the fifth.
    public static func delay(afterFailures failures: Int) -> TimeInterval {
        guard failures >= freeAttempts else { return 0 }
        return delays[min(failures - freeAttempts, delays.count - 1)]
    }

    /// The wrong PINs left before the next wait starts.
    public var attemptsBeforeDelay: Int {
        failures < Self.freeAttempts ? Self.freeAttempts - failures : 1
    }

    /// How long the current wait still lasts at `now`; zero when a PIN can be tried.
    ///
    /// When the clock was set back before the start of the wait, the whole wait applies again
    /// from `now`, so moving the clock never shortens it.
    public func remainingDelay(now: Date) -> TimeInterval {
        guard let lockedAt, let lockedUntil else { return 0 }
        let duration = lockedUntil.timeIntervalSince(lockedAt)
        if now < lockedAt {
            return max(0, duration)
        }
        return max(0, lockedUntil.timeIntervalSince(now))
    }

    /// Counts a wrong PIN at `now` and starts the wait it earns, if any.
    public mutating func recordFailure(now: Date) {
        failures += 1
        let delay = Self.delay(afterFailures: failures)
        if delay > 0 {
            lockedAt = now
            lockedUntil = now.addingTimeInterval(delay)
        } else {
            lockedAt = nil
            lockedUntil = nil
        }
    }

    /// Forgets the wrong PINs after a correct PIN.
    public mutating func recordSuccess() {
        self = AppLockAttempts()
    }

    /// The countdown of a wait as the board shows it, rounded up so it never reads zero while
    /// the PIN is still refused: "Try again in 45 sec", "Try again in 5 min".
    public static func waitLabel(remaining: TimeInterval) -> String {
        let seconds = max(1, Int(remaining.rounded(.up)))
        if seconds < 60 {
            return "Try again in \(seconds) sec"
        }
        return "Try again in \((seconds + 59) / 60) min"
    }
}

/// How long the app may stay in the background before it locks again.
public enum AppLockGracePeriod: Int, Codable, CaseIterable, Sendable, Identifiable {
    case immediately = 0
    case oneMinute = 60
    case fiveMinutes = 300
    case fifteenMinutes = 900

    /// The stable identity of the choice.
    public var id: Int { rawValue }

    /// The grace period in seconds.
    public var seconds: TimeInterval { TimeInterval(rawValue) }

    /// The label of the choice in Settings.
    public var label: String {
        switch self {
        case .immediately: return "Immediately"
        case .oneMinute: return "1 minute"
        case .fiveMinutes: return "5 minutes"
        case .fifteenMinutes: return "15 minutes"
        }
    }

    /// Whether an app that went to the background at `backgroundedAt` must lock at `now`.
    /// A clock set back before `backgroundedAt` locks.
    public func requiresUnlock(backgroundedAt: Date, now: Date) -> Bool {
        let elapsed = now.timeIntervalSince(backgroundedAt)
        return elapsed < 0 || elapsed >= seconds
    }
}

/// The app lock settings, saved as one Keychain item: the PIN hash, Face ID, the grace period
/// and the wrong-PIN counter, so a relaunch keeps a running wait.
public struct AppLockRecord: Codable, Equatable, Sendable {
    /// The format version of the record.
    public var version = 1
    /// The salted hash of the PIN.
    public var pin: AppLockPINHash
    /// Whether Face ID (or Touch ID) may unlock the app instead of the PIN. Set only after an
    /// explicit opt-in that succeeded.
    public var usesBiometrics: Bool
    /// The biometric enrollment (LocalAuthentication's domain state) when Face ID was turned on.
    /// A different enrollment turns Face ID off until the owner opts in again with the PIN.
    public var biometricEnrollment: Data?
    /// How long the app may stay in the background before it locks.
    public var gracePeriod: AppLockGracePeriod
    /// The wrong PINs and the running wait.
    public var attempts: AppLockAttempts

    /// Creates a record.
    public init(
        pin: AppLockPINHash,
        usesBiometrics: Bool,
        gracePeriod: AppLockGracePeriod,
        attempts: AppLockAttempts = AppLockAttempts(),
        biometricEnrollment: Data? = nil
    ) {
        self.pin = pin
        self.usesBiometrics = usesBiometrics
        self.biometricEnrollment = biometricEnrollment
        self.gracePeriod = gracePeriod
        self.attempts = attempts
    }
}

/// The outcome of a PIN check.
public enum AppLockVerification: Equatable, Sendable {
    /// The PIN is right.
    case unlocked
    /// The PIN is wrong; `attemptsLeft` more wrong PINs are allowed before a wait, or nil when
    /// this one started a wait.
    case wrongPIN(attemptsLeft: Int?)
    /// A wait is running: no PIN is checked until `until`.
    case delayed(until: Date)
}

/// Reads and writes the app lock's Keychain item. Only a salted hash of the PIN is kept.
///
/// The app uses `SystemKeychain` (readable after the first unlock, this device only); tests use
/// `InMemoryKeychain`.
public struct AppLockStore: Sendable {
    /// The Keychain account of the real app lock.
    public static let defaultAccount = "app-lock"

    /// Where the record is kept.
    public let secrets: any SecretStore
    /// The account of the record.
    public let account: String
    /// The PBKDF2 iteration count of new PIN hashes.
    public let iterations: UInt32

    /// Creates access to the record under `account`.
    public init(secrets: any SecretStore, account: String = defaultAccount, iterations: UInt32 = AppLockPINHash.defaultIterations) {
        self.secrets = secrets
        self.account = account
        self.iterations = iterations
    }

    /// The saved record, or nil when the app lock is off. A record that cannot be decoded is
    /// treated as no record; a Keychain that cannot be read throws.
    public func load() throws(AppLockError) -> AppLockRecord? {
        let data: Data?
        do {
            data = try secrets.readSecret(account: account)
        } catch {
            throw .storageFailed
        }
        guard let data, data.count <= 4096 else { return nil }
        return try? JSONDecoder().decode(AppLockRecord.self, from: data)
    }

    /// Turns the app lock on with `pin`, replacing any earlier record. Face ID starts off: it is
    /// turned on later, after an explicit opt-in.
    public func enable(pin: String, usesBiometrics: Bool = false, gracePeriod: AppLockGracePeriod = .immediately) throws(AppLockError) {
        let hash = try AppLockPINHash.make(pin: pin, iterations: iterations)
        try save(AppLockRecord(pin: hash, usesBiometrics: usesBiometrics, gracePeriod: gracePeriod))
    }

    /// Checks `pin` at `now`, counting a wrong PIN before returning, so quitting the app never
    /// skips the count. During a wait no PIN is checked.
    public func verify(_ pin: String, now: Date = Date()) throws(AppLockError) -> AppLockVerification {
        guard var record = try load() else { throw .notEnabled }
        let remaining = record.attempts.remainingDelay(now: now)
        if remaining > 0 {
            return .delayed(until: now.addingTimeInterval(remaining))
        }
        if record.pin.matches(pin) {
            if record.attempts != AppLockAttempts() {
                record.attempts.recordSuccess()
                try save(record)
            }
            return .unlocked
        }
        record.attempts.recordFailure(now: now)
        try save(record)
        if record.attempts.remainingDelay(now: now) > 0 {
            return .wrongPIN(attemptsLeft: nil)
        }
        return .wrongPIN(attemptsLeft: record.attempts.attemptsBeforeDelay)
    }

    /// Replaces the PIN in one write, keeping the other settings: the old PIN stays valid until
    /// the new one is confirmed and saved. The caller checks the current PIN first.
    public func changePIN(to pin: String) throws(AppLockError) {
        guard var record = try load() else { throw .notEnabled }
        record.pin = try AppLockPINHash.make(pin: pin, iterations: iterations)
        record.attempts.recordSuccess()
        try save(record)
    }

    /// Turns Face ID unlocking on, with the enrollment it was approved with, or off.
    public func setUsesBiometrics(_ enabled: Bool, enrollment: Data? = nil) throws(AppLockError) {
        guard var record = try load() else { throw .notEnabled }
        record.usesBiometrics = enabled
        record.biometricEnrollment = enabled ? enrollment : nil
        try save(record)
    }

    /// Changes the grace period.
    public func setGracePeriod(_ period: AppLockGracePeriod) throws(AppLockError) {
        guard var record = try load() else { throw .notEnabled }
        record.gracePeriod = period
        try save(record)
    }

    /// Turns the app lock off and removes the PIN hash and Face ID with it. The caller checks the
    /// PIN and asks for a separate confirmation first.
    public func disable() throws(AppLockError) {
        do {
            try secrets.deleteSecret(account: account)
        } catch {
            throw .storageFailed
        }
    }

    /// Removes a record left by an earlier installation: Keychain items outlive the app, its
    /// data does not. `installMarkerPresent` tells whether this installation turned the lock
    /// on. Returns whether a record was removed.
    @discardableResult
    public func removeIfLeftOver(installMarkerPresent: Bool) -> Bool {
        guard !installMarkerPresent, (try? load()) != nil else { return false }
        return (try? disable()) != nil
    }

    /// Writes `record`.
    private func save(_ record: AppLockRecord) throws(AppLockError) {
        do {
            let data = try JSONEncoder().encode(record)
            try secrets.writeSecret(data, account: account)
        } catch {
            throw .storageFailed
        }
    }
}

/// Whether the app is locked, from launch and scene changes. A cold start with the lock on always
/// starts locked; a return from the background locks once the grace period (Lock after) has
/// passed.
public struct AppLockSession: Equatable, Sendable {
    /// Whether the lock screen is up.
    public private(set) var isLocked: Bool
    /// When the app last went to the background, if it is there.
    public private(set) var backgroundedAt: Date?

    /// The state at launch: locked when the app lock is on.
    public init(lockEnabled: Bool) {
        isLocked = lockEnabled
    }

    /// Notes that the app went to the background at `now`.
    public mutating func didEnterBackground(at now: Date) {
        if backgroundedAt == nil {
            backgroundedAt = now
        }
    }

    /// Locks on a return at `now` when the lock is on and the grace period has passed.
    public mutating func didBecomeActive(at now: Date, lockEnabled: Bool, gracePeriod: AppLockGracePeriod) {
        defer { backgroundedAt = nil }
        guard lockEnabled else {
            isLocked = false
            return
        }
        if let backgroundedAt, gracePeriod.requiresUnlock(backgroundedAt: backgroundedAt, now: now) {
            isLocked = true
        }
    }

    /// Unlocks after a correct PIN or Face ID.
    public mutating func unlock() {
        isLocked = false
    }

    /// Locks at once (Lock now, or after local data was erased).
    public mutating func lock() {
        isLocked = true
    }
}
