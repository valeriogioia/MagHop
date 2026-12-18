// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import LocalAuthentication
import MessengerCore

/// Face ID, Touch ID or Optic ID through LocalAuthentication, biometrics only: the PIN stays
/// the fallback ("Use PIN") and the system's passcode is never offered.
@MainActor
final class SystemBiometrics: BiometricAuthenticating {
    /// The sensor of the device, also when it can't be used now.
    var biometry: BiometryKind {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .faceID: return .faceID
        case .touchID: return .touchID
        case .opticID: return .opticID
        default: return .none
        }
    }

    /// Available, explicitly denied (only then Open Settings), unavailable, or no sensor.
    var availability: BiometricAvailability {
        let context = LAContext()
        var error: NSError?
        if context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) {
            return .available
        }
        if context.biometryType == .none {
            return .unsupported
        }
        return Self.isDenial(error, context: context) ? .denied : .unavailable
    }

    /// The current enrollment, to notice faces or fingers added or removed after the opt-in.
    var enrollment: Data? {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { return nil }
        return context.evaluatedPolicyDomainState
    }

    /// Shows the system's biometric prompt once, with "Use PIN" as the fallback button.
    func authenticate(reason: String) async -> BiometricOutcome {
        let context = LAContext()
        context.localizedFallbackTitle = "Use PIN"
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason) ? .success : .failed
        } catch let error as LAError {
            switch error.code {
            case .userCancel, .userFallback:
                return .cancelled
            case .systemCancel, .appCancel:
                return .interrupted
            case .biometryLockout, .biometryNotEnrolled:
                return .unavailable
            case .biometryNotAvailable:
                return Self.isDenial(error as NSError, context: context) ? .denied : .unavailable
            default:
                return .failed
            }
        } catch {
            return .failed
        }
    }

    /// Whether `error` means the owner denied the app access to the sensor: the sensor
    /// needs a permission (Face ID, Optic ID), yet LocalAuthentication reports it unavailable.
    /// Touch ID has no permission, so it is never a denial.
    private static func isDenial(_ error: NSError?, context: LAContext) -> Bool {
        guard let error, error.domain == LAError.errorDomain,
              error.code == LAError.Code.biometryNotAvailable.rawValue else { return false }
        return context.biometryType == .faceID || context.biometryType == .opticID
    }
}

/// A sensor for screenshots and the mock engine's states: Face ID that the test decides.
@MainActor
final class ScreenshotBiometrics: BiometricAuthenticating {
    /// Always Face ID.
    var biometry: BiometryKind { .faceID }
    /// The availability the screenshot state shows.
    var availability: BiometricAvailability
    /// A fixed enrollment.
    var enrollment: Data? { Data([1]) }
    /// The outcome of every prompt.
    var outcome: BiometricOutcome

    /// Creates the sensor with the availability and the outcome of a screenshot state.
    init(availability: BiometricAvailability = .available, outcome: BiometricOutcome = .cancelled) {
        self.availability = availability
        self.outcome = outcome
    }

    /// Answers at once with the chosen outcome.
    func authenticate(reason: String) async -> BiometricOutcome {
        outcome
    }
}
