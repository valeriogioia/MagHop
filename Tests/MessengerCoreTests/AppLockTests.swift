// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import RNSKit
import Testing

/// A clock the tests move by hand.
private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current = Date(timeIntervalSince1970: 1_800_000_000)

    /// The current time.
    var now: Date { lock.withLock { current } }

    /// Moves the clock by `seconds` (negative moves it back).
    func advance(_ seconds: TimeInterval) {
        lock.withLock { current = current.addingTimeInterval(seconds) }
    }
}

/// A biometric sensor that answers as told.
@MainActor
private final class StubBiometrics: BiometricAuthenticating {
    var biometry: BiometryKind = .faceID
    var availability: BiometricAvailability = .available
    var enrollment: Data? = Data([1])
    var outcome: BiometricOutcome = .success
    var prompts = 0

    func authenticate(reason: String) async -> BiometricOutcome {
        prompts += 1
        return outcome
    }
}

/// A store with a cheap PIN hash, so the tests stay fast.
private func makeStore(_ secrets: InMemoryKeychain = InMemoryKeychain()) -> AppLockStore {
    AppLockStore(secrets: secrets, account: "app-lock.test", iterations: 1_000)
}

/// A fresh, empty UserDefaults suite.
private func makeDefaults() -> UserDefaults {
    let name = "AppLockTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
}

@Suite("App lock PIN")
struct AppLockPINTests {
    @Test("Only six ASCII digits are a PIN; the field keeps digits only")
    func validation() {
        #expect(AppLockPIN.isValid("012345"))
        #expect(!AppLockPIN.isValid("12345"))
        #expect(!AppLockPIN.isValid("1234567"))
        #expect(!AppLockPIN.isValid("12345a"))
        #expect(!AppLockPIN.isValid("١٢٣٤٥٦"))
        #expect(AppLockPIN.sanitized(" 12-34 5678") == "123456")
        #expect(AppLockPIN.sanitized("١٢٣4") == "4")
    }

    @Test("The hash is salted PBKDF2: same PIN, different salt, different hash; never the PIN")
    func hashing() throws {
        let first = try AppLockPINHash.make(pin: "246810", iterations: 1_000)
        let second = try AppLockPINHash.make(pin: "246810", iterations: 1_000)
        #expect(first.salt.count == AppLockPINHash.saltLength)
        #expect(first.hash.count == 32)
        #expect(first.salt != second.salt)
        #expect(first.hash != second.hash)
        #expect(first.matches("246810"))
        #expect(!first.matches("246811"))
        #expect(!first.matches(""))
        let encoded = try JSONEncoder().encode(first)
        #expect(!String(decoding: encoded, as: UTF8.self).contains("246810"))
    }

    @Test("PBKDF2-HMAC-SHA256 matches the reference vector")
    func referenceVector() throws {
        // python3 -c "import hashlib;print(hashlib.pbkdf2_hmac('sha256',b'123456',b'reticulum-salt!!',1000).hex())"
        let hash = try AppLockPINHash.make(pin: "123456", iterations: 1_000, salt: Data("reticulum-salt!!".utf8))
        #expect(hash.hash.hex == "1c42a27f344ebfeae747f1970de125a33387f6e062933e24942bb959dbe53ff4")
    }

    @Test("An invalid PIN is refused, and a damaged hash never matches")
    func malformed() {
        #expect(throws: AppLockError.invalidPIN) { try AppLockPINHash.make(pin: "12ab56", iterations: 1_000) }
        let damaged = AppLockPINHash(salt: Data(), iterations: 0, hash: Data([1, 2, 3]))
        #expect(!damaged.matches("123456"))
        let huge = AppLockPINHash(salt: Data([1]), iterations: .max, hash: Data(count: 32))
        #expect(!huge.matches("123456"))
    }
}

@Suite("App lock attempts")
struct AppLockAttemptsTests {
    @Test("Five wrong PINs are free, then 1, 5, 15 and 60 minutes")
    func schedule() {
        #expect((0...4).map(AppLockAttempts.delay(afterFailures:)) == [0, 0, 0, 0, 0])
        #expect(AppLockAttempts.delay(afterFailures: 5) == 60)
        #expect(AppLockAttempts.delay(afterFailures: 6) == 300)
        #expect(AppLockAttempts.delay(afterFailures: 7) == 900)
        #expect(AppLockAttempts.delay(afterFailures: 8) == 3600)
        #expect(AppLockAttempts.delay(afterFailures: 50) == 3600)
    }

    @Test("A wait counts down and a clock set back never shortens it")
    func countdown() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        var attempts = AppLockAttempts()
        for _ in 0..<4 { attempts.recordFailure(now: start) }
        #expect(attempts.remainingDelay(now: start) == 0)
        #expect(attempts.attemptsBeforeDelay == 1)
        attempts.recordFailure(now: start)
        #expect(attempts.remainingDelay(now: start) == 60)
        #expect(attempts.remainingDelay(now: start.addingTimeInterval(45)) == 15)
        #expect(attempts.remainingDelay(now: start.addingTimeInterval(61)) == 0)
        #expect(attempts.remainingDelay(now: start.addingTimeInterval(-3600)) == 60)
        attempts.recordSuccess()
        #expect(attempts == AppLockAttempts())
    }

    @Test("The wait reads as on the board, rounded up, never zero")
    func waitLabel() {
        #expect(AppLockAttempts.waitLabel(remaining: 300) == "Try again in 5 min")
        #expect(AppLockAttempts.waitLabel(remaining: 241) == "Try again in 5 min")
        #expect(AppLockAttempts.waitLabel(remaining: 60) == "Try again in 1 min")
        #expect(AppLockAttempts.waitLabel(remaining: 44.2) == "Try again in 45 sec")
        #expect(AppLockAttempts.waitLabel(remaining: 0.1) == "Try again in 1 sec")
        #expect(AppLockAttempts.waitLabel(remaining: 3600) == "Try again in 60 min")
    }
}

@Suite("App lock grace period and session")
struct AppLockSessionTests {
    @Test("The grace period decides whether a return locks")
    func grace() {
        let left = Date(timeIntervalSince1970: 1_000)
        #expect(AppLockGracePeriod.immediately.requiresUnlock(backgroundedAt: left, now: left))
        #expect(!AppLockGracePeriod.oneMinute.requiresUnlock(backgroundedAt: left, now: left.addingTimeInterval(59)))
        #expect(AppLockGracePeriod.oneMinute.requiresUnlock(backgroundedAt: left, now: left.addingTimeInterval(60)))
        #expect(!AppLockGracePeriod.fifteenMinutes.requiresUnlock(backgroundedAt: left, now: left.addingTimeInterval(899)))
        #expect(AppLockGracePeriod.fiveMinutes.requiresUnlock(backgroundedAt: left, now: left.addingTimeInterval(-1)))
        #expect(AppLockGracePeriod.allCases.map(\.seconds) == [0, 60, 300, 900])
        #expect(AppLockGracePeriod.allCases.map(\.label) == ["Immediately", "1 minute", "5 minutes", "15 minutes"])
    }

    @Test("A launch with the lock on starts locked; returns lock after the grace period")
    func session() {
        let now = Date(timeIntervalSince1970: 5_000)
        var session = AppLockSession(lockEnabled: true)
        #expect(session.isLocked)
        session.unlock()
        session.didEnterBackground(at: now)
        session.didBecomeActive(at: now.addingTimeInterval(30), lockEnabled: true, gracePeriod: .oneMinute)
        #expect(!session.isLocked)
        session.didEnterBackground(at: now)
        session.didBecomeActive(at: now.addingTimeInterval(90), lockEnabled: true, gracePeriod: .oneMinute)
        #expect(session.isLocked)
        #expect(!AppLockSession(lockEnabled: false).isLocked)
    }

    @Test("Becoming active without going to the background never locks")
    func inactiveOnly() {
        var session = AppLockSession(lockEnabled: true)
        session.unlock()
        session.didBecomeActive(at: Date(), lockEnabled: true, gracePeriod: .immediately)
        #expect(!session.isLocked)
    }
}

@Suite("App lock store")
struct AppLockStoreTests {
    @Test("Enable keeps only a hash; verify, change and disable")
    func lifecycle() throws {
        let secrets = InMemoryKeychain()
        let store = makeStore(secrets)
        #expect(try store.load() == nil)
        try store.enable(pin: "135790", usesBiometrics: false)
        let raw = try #require(try secrets.readSecret(account: "app-lock.test"))
        #expect(!String(decoding: raw, as: UTF8.self).contains("135790"))
        #expect(try store.verify("135790") == .unlocked)
        #expect(try store.verify("000000") == .wrongPIN(attemptsLeft: 4))
        try store.changePIN(to: "112233")
        #expect(try store.verify("135790") == .wrongPIN(attemptsLeft: 4))
        #expect(try store.verify("112233") == .unlocked)
        try store.setGracePeriod(.fiveMinutes)
        try store.setUsesBiometrics(true, enrollment: Data([7]))
        let record = try #require(try store.load())
        #expect(record.gracePeriod == .fiveMinutes)
        #expect(record.usesBiometrics)
        #expect(record.biometricEnrollment == Data([7]))
        #expect(record.attempts == AppLockAttempts())
        try store.disable()
        #expect(try store.load() == nil)
        #expect(throws: AppLockError.notEnabled) { try store.verify("112233") }
    }

    @Test("Wrong PINs start waits that survive a relaunch, and no PIN is checked meanwhile")
    func persistentDelay() throws {
        let secrets = InMemoryKeychain()
        let start = Date(timeIntervalSince1970: 2_000_000)
        try makeStore(secrets).enable(pin: "123456")
        for left in [4, 3, 2, 1] {
            #expect(try makeStore(secrets).verify("999999", now: start) == .wrongPIN(attemptsLeft: left))
        }
        #expect(try makeStore(secrets).verify("999999", now: start) == .wrongPIN(attemptsLeft: nil))
        // A new store over the same Keychain is a relaunch: the wait is still there.
        let relaunched = makeStore(secrets)
        #expect(try relaunched.verify("123456", now: start.addingTimeInterval(30)) == .delayed(until: start.addingTimeInterval(60)))
        #expect(try relaunched.verify("999999", now: start.addingTimeInterval(61)) == .wrongPIN(attemptsLeft: nil))
        #expect(try relaunched.load()?.attempts.remainingDelay(now: start.addingTimeInterval(61)) == 300)
        #expect(try relaunched.verify("123456", now: start.addingTimeInterval(400)) == .unlocked)
        #expect(try relaunched.load()?.attempts == AppLockAttempts())
    }

    @Test("Leading zeros are a PIN; the old PIN stays until a change is saved")
    func leadingZerosAndChange() throws {
        let store = makeStore()
        try store.enable(pin: "000123")
        #expect(try store.load()?.usesBiometrics == false)
        #expect(try store.verify("123") == .wrongPIN(attemptsLeft: 4))
        #expect(try store.verify("000123") == .unlocked)
        #expect(throws: AppLockError.invalidPIN) { try store.changePIN(to: "12345") }
        #expect(try store.verify("000123") == .unlocked)
    }

    @Test("A record of the first version, without an enrollment, still loads")
    func earlierRecord() throws {
        let secrets = InMemoryKeychain()
        let hash = try AppLockPINHash.make(pin: "123456", iterations: 1_000)
        var json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(
            AppLockRecord(pin: hash, usesBiometrics: true, gracePeriod: .oneMinute))) as? [String: Any])
        json.removeValue(forKey: "biometricEnrollment")
        try secrets.writeSecret(try JSONSerialization.data(withJSONObject: json), account: "app-lock.test")
        let record = try #require(try makeStore(secrets).load())
        #expect(record.usesBiometrics)
        #expect(record.biometricEnrollment == nil)
        #expect(record.gracePeriod == .oneMinute)
    }

    @Test("Damaged records read as off; a record from an earlier installation is removed")
    func damagedAndLeftOver() throws {
        let secrets = InMemoryKeychain()
        try secrets.writeSecret(Data([0xFF, 0x00, 0x7B]), account: "app-lock.test")
        #expect(try makeStore(secrets).load() == nil)
        try makeStore(secrets).enable(pin: "123456")
        #expect(!makeStore(secrets).removeIfLeftOver(installMarkerPresent: true))
        #expect(try makeStore(secrets).load() != nil)
        #expect(makeStore(secrets).removeIfLeftOver(installMarkerPresent: false))
        #expect(try makeStore(secrets).load() == nil)
    }

    @Test("Turning App Lock on, Face ID or Lock after never changes the preview choice")
    @MainActor
    func lockLeavesPreviewChoice() throws {
        let defaults = try #require(UserDefaults(suiteName: "app-lock.preview.\(UUID().uuidString)"))
        let previews = NotificationPreviewSettings(defaults: defaults)
        previews.select(.nameOnly)
        let store = makeStore(InMemoryKeychain())
        try store.enable(pin: "135790", usesBiometrics: false)
        try store.setUsesBiometrics(true, enrollment: Data([7]))
        try store.setGracePeriod(.fiveMinutes)
        #expect(NotificationPreviewSettings(defaults: defaults).preview == .nameOnly)
        try store.disable()
        #expect(NotificationPreviewSettings(defaults: defaults).preview == .nameOnly)
        let peer = Fixture.destination(1)
        let message = StoredMessage(id: UUID(), peer: peer, direction: .inbound, text: "Meet at the gate", date: Date(), signature: .valid)
        let full = MessageNotification(message: message, senderName: "Alice", badge: 2)
        #expect(full.title == "Alice")
        #expect(full.body == "Meet at the gate")
    }
}

@Suite("App lock controller")
@MainActor
struct AppLockControllerTests {
    @Test("Enable, relaunch locked, unlock with the PIN, lock again after the grace period")
    func flow() async throws {
        let secrets = InMemoryKeychain()
        let defaults = makeDefaults()
        let clock = TestClock()
        let controller = AppLockController(store: makeStore(secrets), biometrics: nil, defaults: defaults, clock: { clock.now })
        #expect(!controller.isEnabled)
        #expect(!controller.isLocked)
        #expect(await controller.enable(pin: "123456"))
        #expect(controller.isEnabled)
        #expect(!controller.isLocked)

        let relaunched = AppLockController(store: makeStore(secrets), biometrics: nil, defaults: defaults, clock: { clock.now })
        #expect(relaunched.isLocked)
        #expect(await relaunched.unlock(pin: "000000") == .wrongPIN(attemptsLeft: 4))
        #expect(relaunched.isLocked)
        #expect(await relaunched.unlock(pin: "123456") == .unlocked)
        #expect(!relaunched.isLocked)

        relaunched.setGracePeriod(.oneMinute)
        relaunched.sceneDidEnterBackground()
        clock.advance(30)
        relaunched.sceneDidBecomeActive()
        #expect(!relaunched.isLocked)
        relaunched.sceneDidEnterBackground()
        clock.advance(61)
        relaunched.sceneDidBecomeActive()
        #expect(relaunched.isLocked)
    }

    @Test("Face ID turns on only after an opt-in that succeeds, and unlocks once it is on")
    func biometrics() async throws {
        let biometrics = StubBiometrics()
        let defaults = makeDefaults()
        let secrets = InMemoryKeychain()
        let setup = AppLockController(store: makeStore(secrets), biometrics: biometrics, defaults: defaults)
        #expect(await setup.enable(pin: "123456"))
        #expect(!setup.unlocksWithBiometrics)
        #expect(setup.mode == .pin)
        #expect(biometrics.prompts == 0)
        biometrics.outcome = .cancelled
        #expect(await setup.enableBiometrics() == .cancelled)
        #expect(setup.mode == .pin)
        biometrics.outcome = .success
        #expect(await setup.enableBiometrics() == .success)
        #expect(setup.unlocksWithBiometrics)
        #expect(setup.mode == .pinAndBiometrics(.faceID))
        #expect(setup.mode.label == "PIN & Face ID")

        let locked = AppLockController(store: makeStore(secrets), biometrics: biometrics, defaults: defaults)
        #expect(locked.isLocked)
        #expect(locked.claimBiometricPrompt())
        #expect(!locked.claimBiometricPrompt())
        biometrics.outcome = .cancelled
        #expect(await locked.unlockWithBiometrics() == .cancelled)
        #expect(locked.isLocked)
        biometrics.outcome = .success
        #expect(await locked.unlockWithBiometrics() == .success)
        #expect(!locked.isLocked)

        setup.disableBiometrics()
        #expect(setup.mode == .pin)
        #expect(try makeStore(secrets).load()?.biometricEnrollment == nil)
    }

    @Test("A cancelled or unavailable Face ID costs no attempt and never clears the wait")
    func biometricsAndAttempts() async throws {
        let biometrics = StubBiometrics()
        let clock = TestClock()
        let secrets = InMemoryKeychain()
        let defaults = makeDefaults()
        let setup = AppLockController(store: makeStore(secrets), biometrics: biometrics, defaults: defaults, clock: { clock.now })
        #expect(await setup.enable(pin: "123456"))
        #expect(await setup.enableBiometrics() == .success)
        let locked = AppLockController(store: makeStore(secrets), biometrics: biometrics, defaults: defaults, clock: { clock.now })
        for _ in 0..<5 {
            _ = await locked.unlock(pin: "000000")
        }
        #expect(locked.remainingDelay(at: clock.now) == 60)
        biometrics.outcome = .cancelled
        #expect(await locked.unlockWithBiometrics() == .cancelled)
        #expect(locked.record?.attempts.failures == 5)
        // Face ID still unlocks during the wait, which keeps applying to PIN checks.
        biometrics.outcome = .success
        #expect(await locked.unlockWithBiometrics() == .success)
        #expect(!locked.isLocked)
        #expect(await locked.check(pin: "123456") == .delayed(until: clock.now.addingTimeInterval(60)))
        biometrics.availability = .unavailable
        locked.lockNow()
        #expect(!locked.unlocksWithBiometrics)
        #expect(await locked.unlockWithBiometrics() == .unavailable)
        #expect(biometrics.prompts == 3)
    }

    @Test("Denial is known only from the sensor; no sensor hides the opt-in")
    func availability() async throws {
        let biometrics = StubBiometrics()
        let controller = AppLockController(store: makeStore(), biometrics: biometrics, defaults: makeDefaults())
        #expect(await controller.enable(pin: "123456"))
        biometrics.availability = .denied
        #expect(await controller.enableBiometrics() == .denied)
        #expect(controller.biometricAvailability == .denied)
        #expect(controller.mode == .pin)
        biometrics.biometry = .none
        biometrics.availability = .unsupported
        controller.refreshBiometrics()
        #expect(!controller.offersBiometrics)
        #expect(AppLockController(store: makeStore(), biometrics: nil, defaults: makeDefaults()).mode == .off)
    }

    @Test("A new biometric enrollment turns Face ID off until the owner opts in again")
    func enrollmentChange() async throws {
        let biometrics = StubBiometrics()
        let secrets = InMemoryKeychain()
        let defaults = makeDefaults()
        let setup = AppLockController(store: makeStore(secrets), biometrics: biometrics, defaults: defaults)
        #expect(await setup.enable(pin: "123456"))
        #expect(await setup.enableBiometrics() == .success)
        biometrics.enrollment = Data([2])
        let relaunched = AppLockController(store: makeStore(secrets), biometrics: biometrics, defaults: defaults)
        #expect(relaunched.isLocked)
        #expect(!relaunched.unlocksWithBiometrics)
        #expect(!relaunched.claimBiometricPrompt())
        #expect(try makeStore(secrets).load()?.usesBiometrics == false)
        #expect(await relaunched.unlock(pin: "123456") == .unlocked)
        #expect(await relaunched.enableBiometrics() == .success)
        #expect(try makeStore(secrets).load()?.biometricEnrollment == Data([2]))
    }

    @Test("Cold starts and Lock now lock; each locked entry asks for Face ID once")
    func lockEntries() async throws {
        let biometrics = StubBiometrics()
        let clock = TestClock()
        let secrets = InMemoryKeychain()
        let defaults = makeDefaults()
        let setup = AppLockController(store: makeStore(secrets), biometrics: biometrics, defaults: defaults, clock: { clock.now })
        #expect(await setup.enable(pin: "123456"))
        #expect(await setup.enableBiometrics() == .success)
        setup.setGracePeriod(.fifteenMinutes)
        let controller = AppLockController(store: makeStore(secrets), biometrics: biometrics, defaults: defaults, clock: { clock.now })
        #expect(controller.isLocked)
        #expect(controller.claimBiometricPrompt())
        // The system prompt makes the scene inactive and active again: no new entry.
        controller.sceneDidBecomeActive()
        #expect(!controller.claimBiometricPrompt())
        // A return while still locked is a new entry.
        controller.sceneDidEnterBackground()
        controller.sceneDidBecomeActive()
        #expect(controller.claimBiometricPrompt())
        #expect(await controller.unlock(pin: "123456") == .unlocked)
        controller.lockNow()
        #expect(controller.isLocked)
        #expect(controller.claimBiometricPrompt())
        #expect(controller.coversContentWhenInactive)
    }

    @Test("The automatic Face ID prompt waits for an active scene and asks once per entry")
    func automaticPrompt() async throws {
        let biometrics = StubBiometrics()
        let clock = TestClock()
        let secrets = InMemoryKeychain()
        let defaults = makeDefaults()
        let setup = AppLockController(store: makeStore(secrets), biometrics: biometrics, defaults: defaults, clock: { clock.now })
        #expect(await setup.enable(pin: "123456"))
        #expect(await setup.enableBiometrics() == .success)
        setup.setGracePeriod(.fiveMinutes)

        // Cold start: locked, but not before the scene is active.
        let controller = AppLockController(store: makeStore(secrets), biometrics: biometrics, defaults: defaults, clock: { clock.now })
        #expect(controller.isLocked)
        #expect(!controller.isSceneActive)
        #expect(!controller.claimAutomaticBiometricPrompt())
        controller.setSceneActive(true)
        #expect(controller.claimAutomaticBiometricPrompt())
        // The prompt makes the scene inactive and active again: never a second prompt.
        biometrics.outcome = .cancelled
        #expect(await controller.unlockWithBiometrics() == .cancelled)
        controller.setSceneActive(false)
        #expect(!controller.claimAutomaticBiometricPrompt())
        controller.sceneDidBecomeActive()
        #expect(!controller.claimAutomaticBiometricPrompt())

        // Unlock, then a return within the lock delay: no lock, no prompt.
        #expect(await controller.unlock(pin: "123456") == .unlocked)
        controller.sceneDidEnterBackground()
        #expect(!controller.isSceneActive)
        clock.advance(60)
        controller.sceneDidBecomeActive()
        #expect(!controller.isLocked)
        #expect(!controller.claimAutomaticBiometricPrompt())

        // A return after the lock delay: locked again, one prompt, only once active.
        controller.sceneDidEnterBackground()
        clock.advance(600)
        #expect(!controller.claimAutomaticBiometricPrompt())
        controller.sceneDidBecomeActive()
        #expect(controller.isLocked)
        #expect(controller.claimAutomaticBiometricPrompt())
        #expect(!controller.claimAutomaticBiometricPrompt())
    }

    @Test("An interrupted automatic prompt gets one more try; cancel and failure never do")
    func interruptedPrompt() async throws {
        let biometrics = StubBiometrics()
        let secrets = InMemoryKeychain()
        let defaults = makeDefaults()
        let setup = AppLockController(store: makeStore(secrets), biometrics: biometrics, defaults: defaults)
        #expect(await setup.enable(pin: "123456"))
        #expect(await setup.enableBiometrics() == .success)
        let controller = AppLockController(store: makeStore(secrets), biometrics: biometrics, defaults: defaults)
        controller.setSceneActive(true)
        #expect(controller.claimAutomaticBiometricPrompt())
        biometrics.outcome = .interrupted
        #expect(await controller.unlockWithBiometrics() == .interrupted)
        #expect(controller.isLocked)
        #expect(controller.releaseInterruptedPrompt())
        #expect(controller.claimAutomaticBiometricPrompt())
        #expect(await controller.unlockWithBiometrics() == .interrupted)
        // Only one extra try per entry, so a system that keeps cancelling can't loop.
        #expect(!controller.releaseInterruptedPrompt())
        #expect(!controller.claimAutomaticBiometricPrompt())
        // Lock now is a new entry with its own prompt.
        biometrics.outcome = .success
        #expect(await controller.unlockWithBiometrics() == .success)
        controller.lockNow()
        #expect(controller.claimAutomaticBiometricPrompt())
    }

    @Test("No automatic prompt without usable Face ID; during a PIN wait it still asks")
    func automaticPromptConditions() async throws {
        let biometrics = StubBiometrics()
        let clock = TestClock()
        let secrets = InMemoryKeychain()
        let defaults = makeDefaults()
        let setup = AppLockController(store: makeStore(secrets), biometrics: biometrics, defaults: defaults, clock: { clock.now })
        #expect(await setup.enable(pin: "123456"))

        // PIN only: never.
        let pinOnly = AppLockController(store: makeStore(secrets), biometrics: biometrics, defaults: defaults, clock: { clock.now })
        pinOnly.setSceneActive(true)
        #expect(!pinOnly.claimAutomaticBiometricPrompt())

        #expect(await setup.enableBiometrics() == .success)
        // Not enrolled or locked out: never.
        biometrics.availability = .unavailable
        let unavailable = AppLockController(store: makeStore(secrets), biometrics: biometrics, defaults: defaults, clock: { clock.now })
        unavailable.setSceneActive(true)
        #expect(!unavailable.claimAutomaticBiometricPrompt())
        // No sensor: never.
        let noSensor = AppLockController(store: makeStore(secrets), biometrics: nil, defaults: defaults, clock: { clock.now })
        noSensor.setSceneActive(true)
        #expect(!noSensor.claimAutomaticBiometricPrompt())

        // During the wrong-PIN wait, previously authorized Face ID still asks; the wait stays.
        biometrics.availability = .available
        let waiting = AppLockController(store: makeStore(secrets), biometrics: biometrics, defaults: defaults, clock: { clock.now })
        for _ in 0..<5 {
            _ = await waiting.unlock(pin: "000000")
        }
        #expect(waiting.remainingDelay(at: clock.now) == 60)
        waiting.setSceneActive(true)
        #expect(waiting.claimAutomaticBiometricPrompt())
        biometrics.outcome = .cancelled
        #expect(await waiting.unlockWithBiometrics() == .cancelled)
        #expect(waiting.remainingDelay(at: clock.now) == 60)
        #expect(waiting.record?.attempts.failures == 5)
    }

    @Test("Deep links wait for the unlock, and for the return from the background")
    func deepLinks() async throws {
        let clock = TestClock()
        let secrets = InMemoryKeychain()
        let defaults = makeDefaults()
        let setup = AppLockController(store: makeStore(secrets), biometrics: nil, defaults: defaults, clock: { clock.now })
        #expect(await setup.enable(pin: "123456"))
        var opened: [Int] = []
        let controller = AppLockController(store: makeStore(secrets), biometrics: nil, defaults: defaults, clock: { clock.now })
        controller.performAfterAccess { opened.append(1) }
        #expect(opened.isEmpty)
        _ = await controller.unlock(pin: "000000")
        #expect(opened.isEmpty)
        _ = await controller.unlock(pin: "123456")
        #expect(opened == [1])

        controller.setGracePeriod(.fiveMinutes)
        controller.sceneDidEnterBackground()
        controller.performAfterAccess { opened.append(2) }
        #expect(opened == [1])
        clock.advance(10)
        controller.sceneDidBecomeActive()
        #expect(opened == [1, 2])

        controller.sceneDidEnterBackground()
        controller.performAfterAccess { opened.append(3) }
        clock.advance(600)
        controller.sceneDidBecomeActive()
        #expect(controller.isLocked)
        #expect(opened == [1, 2])
        _ = await controller.unlock(pin: "123456")
        #expect(opened == [1, 2, 3])

        let unlocked = AppLockController(store: makeStore(), biometrics: nil, defaults: makeDefaults())
        unlocked.performAfterAccess { opened.append(4) }
        #expect(opened.last == 4)
    }

    @Test("Erase local data runs only on success, never by itself, and removes the lock")
    func erase() async throws {
        let secrets = InMemoryKeychain()
        let defaults = makeDefaults()
        let setup = AppLockController(store: makeStore(secrets), biometrics: nil, defaults: defaults)
        #expect(await setup.enable(pin: "123456"))
        let controller = AppLockController(store: makeStore(secrets), biometrics: nil, defaults: defaults)
        for _ in 0..<20 {
            _ = await controller.unlock(pin: "000000")
        }
        #expect(controller.isEnabled)
        #expect(!(await controller.eraseLocalData()))
        var setUp = false
        controller.eraseLocalDataHandler = { false }
        controller.setUpHandler = { setUp = true }
        #expect(!(await controller.eraseLocalData()))
        #expect(controller.isEnabled)
        controller.eraseLocalDataHandler = { true }
        #expect(await controller.eraseLocalData())
        #expect(!controller.isEnabled)
        #expect(controller.isLocked)
        #expect(controller.hasErasedLocalData)
        #expect(try makeStore(secrets).load() == nil)
        controller.finishErasure()
        #expect(!controller.isLocked)
        #expect(setUp)
    }

    @Test("Turning the lock off removes the PIN and the marker; a reinstall drops a leftover lock")
    func disableAndReinstall() async throws {
        let secrets = InMemoryKeychain()
        let defaults = makeDefaults()
        let controller = AppLockController(store: makeStore(secrets), biometrics: nil, defaults: defaults)
        #expect(await controller.enable(pin: "123456"))
        #expect(controller.disable())
        #expect(!controller.isEnabled)
        #expect(try makeStore(secrets).load() == nil)

        #expect(await controller.enable(pin: "123456"))
        // A fresh installation has empty defaults but the same Keychain.
        let reinstalled = AppLockController(store: makeStore(secrets), biometrics: nil, defaults: makeDefaults())
        #expect(!reinstalled.isEnabled)
        #expect(!reinstalled.isLocked)
    }
}
