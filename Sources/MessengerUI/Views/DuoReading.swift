// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import SwiftUI

@available(iOS 27.1, macOS 27.1, *)
extension DuoMeasurements {
    /// Reads the space of a view: its bounds with the safe areas, the fold and the cameras.
    ///
    /// The fold is asked for also while inactive: a flat display still reports where it folds.
    init(_ proxy: GeometryProxy) {
        let insets = proxy.safeAreaInsets
        self.init(
            bounds: CGRect(
                x: -insets.leading, y: -insets.top,
                width: proxy.size.width + insets.leading + insets.trailing,
                height: proxy.size.height + insets.top + insets.bottom
            ),
            available: CGRect(origin: .zero, size: proxy.size),
            fold: proxy.reservedRegions(kind: .division, options: .includeInactive).first.map {
                Fold(frame: $0.frame, isActive: $0.isActive)
            },
            cameras: proxy.reservedRegions(kind: .occlusion).map(\.frame)
        )
    }
}

/// Whether the app runs on iPhone Duo: a fact of the device that holds in every pose.
///
/// No API states it. The system reports a hinge and a fold only about a second after launch, so
/// the finding is kept with the model identifier of the device: later launches know it from the
/// first frame, and a backup restored on another model does not carry it over.
enum DuoDevice {
    /// The key of the model identifier that reported a hinge or a fold.
    static let storageKey = "duo.modelIdentifier"

    /// How long the first setup waits for a hinge or a fold, in seconds from the launch.
    static let reportTime: TimeInterval = 1.6

    /// Whether this model was found to be an iPhone Duo before.
    static func isKnown(model: String = modelIdentifier, in defaults: UserDefaults = .standard) -> Bool {
        !model.isEmpty && defaults.string(forKey: storageKey) == model
    }

    /// Whether this start may still find out that the iPhone is a Duo: the system can report a
    /// fold, and none was found on this model before.
    @MainActor static var mayBeFound: Bool {
        guard #available(iOS 27.1, *), MagHopDevice.isPhone else { return false }
        return !isKnown()
    }

    /// Remembers that this model is an iPhone Duo.
    static func remember(model: String = modelIdentifier, in defaults: UserDefaults = .standard) {
        guard !model.isEmpty else { return }
        defaults.set(model, forKey: storageKey)
    }

    /// The model identifier of the device, or of the simulated one; empty when unknown.
    static var modelIdentifier: String {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {
            return simulated
        }
        var system = utsname()
        guard uname(&system) == 0 else { return "" }
        return withUnsafeBytes(of: &system.machine) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
    }
}

extension View {
    /// Calls `found` once the system reports that the device folds: a hinge, or a fold in the
    /// window. Other iPhones report neither, and earlier systems have no such device, so
    /// nothing changes there.
    @ViewBuilder
    func onDuoFound(_ found: @escaping @MainActor () -> Void) -> some View {
        if #available(iOS 27.1, macOS 27.1, *) {
            modifier(DuoFinder(found: found))
        } else {
            self
        }
    }
}

/// Watches for the signs of iPhone Duo, without taking part in the layout. The hinge only
/// identifies the device here; the layout follows the fold.
@available(iOS 27.1, macOS 27.1, *)
private struct DuoFinder: ViewModifier {
    let found: @MainActor () -> Void

    /// The content, unchanged.
    func body(content: Content) -> some View {
        content
            .onHingeChange { _, context in
                if context.hinge != nil { found() }
            }
            .onGeometryChange(for: Bool.self) { proxy in
                !proxy.reservedRegions(kind: .division, options: .includeInactive).isEmpty
            } action: { hasFold in
                if hasFold { found() }
            }
    }
}

/// Lays out its content for what iPhone Duo reports now, and again at every change of display,
/// pose, window or text size.
@available(iOS 27.1, macOS 27.1, *)
struct DuoReader<Content: View>: View {
    @ViewBuilder let content: (DuoArrangement) -> Content
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The content, with the arrangement in its environment.
    var body: some View {
        GeometryReader { proxy in
            let measured = DuoMeasurements(proxy)
            let arrangement = DuoArrangement.resolve(measured, isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
            content(arrangement)
                .environment(\.duoArrangement, arrangement)
                .environment(\.duoSeating, arrangement.seating(in: measured))
                .environment(\.duoFirstSide, DuoArrangement.firstSide(measured, isAccessibilitySize: dynamicTypeSize.isAccessibilitySize))
                .environment(\.isDuoCover, measured.fold == nil)
        }
    }
}

/// Whether the device is an iPhone Duo.
private struct IsDuoKey: EnvironmentKey {
    static let defaultValue = false
}

/// How the chats use iPhone Duo; nil on every other device.
private struct DuoArrangementKey: EnvironmentKey {
    static let defaultValue: DuoArrangement? = nil
}

/// The seated halves and their free space; nil in every other pose and on every other device.
private struct DuoSeatingKey: EnvironmentKey {
    static let defaultValue: DuoSeating? = nil
}

/// Whether the app is on the cover display of an iPhone Duo.
private struct IsDuoCoverKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// The width that a page may use at accessibility text sizes on a display folded like a book;
    /// nil in every other pose and at every other size (see `DuoArrangement.firstSide`).
    @Entry var duoFirstSide: CGFloat?

    /// Whether the app is on the cover display of an iPhone Duo, or in a window that does not
    /// reach the fold, where Chats has no refresh button; false on every other device.
    var isDuoCover: Bool {
        get { self[IsDuoCoverKey.self] }
        set { self[IsDuoCoverKey.self] = newValue }
    }

    /// Whether the device is an iPhone Duo, in every pose; the arrangement is `duoArrangement`.
    var isDuo: Bool {
        get { self[IsDuoKey.self] }
        set { self[IsDuoKey.self] = newValue }
    }

    /// How the chats use iPhone Duo, set by the root; nil on every other device.
    var duoArrangement: DuoArrangement? {
        get { self[DuoArrangementKey.self] }
        set { self[DuoArrangementKey.self] = newValue }
    }

    /// The seated halves of iPhone Duo and the space free in them, which changes with the
    /// keyboard; nil in every other pose and on every other device.
    var duoSeating: DuoSeating? {
        get { self[DuoSeatingKey.self] }
        set { self[DuoSeatingKey.self] = newValue }
    }
}
