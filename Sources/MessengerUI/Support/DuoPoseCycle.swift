// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import SwiftUI

/// A pose of iPhone Duo for `--duo-poses`, with the size of its frame in design/duo/README.md.
/// The sizes and the fold stand in for a device in tests; the app itself never knows them.
enum DuoPose: String, Equatable, Sendable {
    case closed
    case open
    case seated
    /// Seated with the space that an open keyboard leaves; the keyboard itself does not show.
    case typing

    /// What a device in this pose might report.
    var measurements: DuoMeasurements {
        switch self {
        case .closed:
            let bounds = CGRect(x: 0, y: 0, width: 466, height: 678)
            return DuoMeasurements(bounds: bounds, available: bounds)
        case .open:
            let bounds = CGRect(x: 0, y: 0, width: 951, height: 669)
            let fold = DuoMeasurements.Fold(frame: CGRect(x: 475.5, y: 0, width: 0, height: 669), isActive: false)
            return DuoMeasurements(bounds: bounds, available: bounds, fold: fold)
        case .seated:
            let bounds = CGRect(x: 0, y: 0, width: 669, height: 951)
            let fold = DuoMeasurements.Fold(frame: CGRect(x: 0, y: 465.5, width: 669, height: 20), isActive: true)
            return DuoMeasurements(bounds: bounds, available: bounds, fold: fold)
        case .typing:
            let seated = Self.seated.measurements
            let above = CGRect(x: 0, y: 0, width: 669, height: 455.5)
            return DuoMeasurements(bounds: seated.bounds, available: above, fold: seated.fold)
        }
    }

    /// The arrangement of the chats in this pose.
    func arrangement(isAccessibilitySize: Bool) -> DuoArrangement {
        DuoArrangement.resolve(measurements, isAccessibilitySize: isAccessibilitySize)
    }
}

/// Goes through poses of iPhone Duo on another iPhone (`--duo-poses`), laying the content out at
/// the size of each and scaling it to fit the screen. The content stays the same view.
struct DuoPoseCycle<Content: View>: View {
    let poses: [DuoPose]
    /// The seconds in each pose.
    let interval: TimeInterval
    @ViewBuilder let content: (DuoArrangement) -> Content
    @ViewState private var index = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The content in the current pose.
    var body: some View {
        let pose = poses[index % poses.count]
        let size = pose.measurements.bounds.size
        let arrangement = pose.arrangement(isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
        GeometryReader { proxy in
            content(arrangement)
                .environment(\.duoArrangement, arrangement)
                .environment(\.duoSeating, arrangement.seating(in: pose.measurements))
                .environment(\.isDuoCover, pose.measurements.fold == nil)
                .environment(\.isDuo, true)
                // The space left by a keyboard ends the content, as the real one ends the safe area.
                .frame(width: size.width, height: pose.measurements.available.height)
                .frame(width: size.width, height: size.height, alignment: .top)
                .scaleEffect(min(proxy.size.width / size.width, proxy.size.height / size.height, 1))
                .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval))
                index += 1
            }
        }
    }
}
