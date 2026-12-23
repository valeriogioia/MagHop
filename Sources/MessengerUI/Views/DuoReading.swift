// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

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

extension View {
    /// Calls `found` once the system reports that the app runs on iPhone Duo: a fold in the
    /// window, or the vertical system bars of the cover display. Other iPhones report neither,
    /// and earlier systems have no such device, so nothing changes there.
    @ViewBuilder
    func onDuoFound(_ found: @escaping @MainActor () -> Void) -> some View {
        if #available(iOS 27.1, macOS 27.1, *) {
            modifier(DuoFinder(found: found))
        } else {
            self
        }
    }
}

/// Watches the window for the signs of iPhone Duo, without taking part in the layout.
@available(iOS 27.1, macOS 27.1, *)
private struct DuoFinder: ViewModifier {
    let found: @MainActor () -> Void
    @Environment(\.toolbarVerticalEdge) private var verticalEdge

    /// The content, unchanged.
    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: Bool.self) { proxy in
                !proxy.reservedRegions(kind: .division, options: .includeInactive).isEmpty
            } action: { hasFold in
                if hasFold { found() }
            }
            .onChange(of: verticalEdge != nil, initial: true) { _, hasVerticalBars in
                if hasVerticalBars { found() }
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
            let arrangement = DuoArrangement.resolve(
                DuoMeasurements(proxy), isAccessibilitySize: dynamicTypeSize.isAccessibilitySize
            )
            content(arrangement)
                .environment(\.duoArrangement, arrangement)
        }
    }
}

/// How the chats use iPhone Duo; nil on every other device.
private struct DuoArrangementKey: EnvironmentKey {
    static let defaultValue: DuoArrangement? = nil
}

extension EnvironmentValues {
    /// How the chats use iPhone Duo, set by the root; nil on every other device.
    var duoArrangement: DuoArrangement? {
        get { self[DuoArrangementKey.self] }
        set { self[DuoArrangementKey.self] = newValue }
    }
}
