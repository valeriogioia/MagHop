// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// The app's mark in the active theme. Pop draws the resting frame of its launch scene (the lime
/// bubble with its cobalt outline, the accent strokes, the triangle and the three nodes), so the
/// App Lock screens and the cover match the launch animation. Glass shows the stationary frame of
/// the designer's Liquid Glass signal artwork, as at the end of the Glass launch animation: the
/// `LaunchMark` image of the app's asset catalog (copied from `design/kit/LaunchMark.imageset`,
/// Any and Dark). Where that image is missing (package builds, the Mac), a vector drawing of the
/// earlier bubble mark stands in.
/// Decorative: hidden from VoiceOver.
public struct MagHopMark: View {
    /// Which artwork the mark draws.
    public enum Style: Sendable {
        /// The artwork of the active theme (`magHopTheme`): Pop's launch symbol or the glass mark.
        case themed
        /// Always the glass artwork, whatever the theme (the Glass launch scene, the shared
        /// contact card PNG).
        case glass
    }

    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    /// Which artwork the mark draws.
    private let style: Style

    /// Creates the mark; by default it follows the active theme.
    public init(style: Style = .themed) {
        self.style = style
    }

    /// Pop's launch symbol, or the glass artwork.
    public var body: some View {
        Group {
            if style == .themed, theme == .pop {
                PopLaunchMark(dark: scheme == .dark)
            } else {
                glassMark
            }
        }
        .accessibilityHidden(true)
    }

    /// The designer's glass image, or the vector stand-in.
    @ViewBuilder
    private var glassMark: some View {
        #if canImport(UIKit)
        if UIImage(named: "LaunchMark") != nil {
            Image(decorative: "LaunchMark")
                .resizable()
                .scaledToFit()
        } else {
            vectorMark
        }
        #else
        vectorMark
        #endif
    }

    /// The bubble, its highlight, the triangle, and the three nodes, drawn from the 128-unit
    /// vector of the first MVP boards.
    private var vectorMark: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 128
            context.scaleBy(x: scale, y: scale)
            let glass = Gradient(stops: [
                .init(color: Self.rgb(0xFFFFFF), location: 0),
                .init(color: Self.rgb(0xD8EFFF), location: 0.47),
                .init(color: Self.rgb(0x75B9FF), location: 1),
            ])
            let bubble = Self.bubblePath
            context.fill(bubble, with: .linearGradient(glass, startPoint: CGPoint(x: 16, y: 17), endPoint: CGPoint(x: 73, y: 110)))
            context.stroke(bubble, with: .color(Self.rgb(0x4C91DA)), lineWidth: 2.6)
            context.stroke(
                Self.highlightPath,
                with: .color(Color.white.opacity(0.8)),
                style: StrokeStyle(lineWidth: 3, lineCap: .round)
            )
            let triangle = Path { path in
                path.move(to: CGPoint(x: 40, y: 64))
                path.addLine(to: CGPoint(x: 62, y: 40))
                path.addLine(to: CGPoint(x: 87, y: 64))
                path.closeSubpath()
            }
            context.fill(triangle, with: .color(Self.rgb(0x6BA6E9).opacity(0.26)))
            context.stroke(triangle, with: .color(Self.rgb(0x215CA3)), style: StrokeStyle(lineWidth: 3.7, lineJoin: .round))
            for center in [CGPoint(x: 40, y: 64), CGPoint(x: 62, y: 40), CGPoint(x: 87, y: 64)] {
                let node = Path(ellipseIn: CGRect(x: center.x - 6.5, y: center.y - 6.5, width: 13, height: 13))
                context.fill(node, with: .color(Self.rgb(0x15569E)))
                context.stroke(node, with: .color(Self.rgb(0xEFF9FF)), lineWidth: 2)
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }

    /// The speech bubble outline, in the 128-unit space of the design's vector.
    static let bubblePath = Path { path in
        path.move(to: CGPoint(x: 64, y: 17))
        path.addCurve(to: CGPoint(x: 111, y: 57), control1: CGPoint(x: 91, y: 17), control2: CGPoint(x: 111, y: 34))
        path.addCurve(to: CGPoint(x: 64, y: 98), control1: CGPoint(x: 111, y: 80), control2: CGPoint(x: 90, y: 98))
        path.addCurve(to: CGPoint(x: 52, y: 97), control1: CGPoint(x: 60, y: 98), control2: CGPoint(x: 56, y: 98))
        path.addLine(to: CGPoint(x: 28, y: 110))
        path.addLine(to: CGPoint(x: 33, y: 87))
        path.addCurve(to: CGPoint(x: 16, y: 57), control1: CGPoint(x: 21, y: 79), control2: CGPoint(x: 16, y: 69))
        path.addCurve(to: CGPoint(x: 64, y: 17), control1: CGPoint(x: 16, y: 34), control2: CGPoint(x: 37, y: 17))
        path.closeSubpath()
    }

    /// The glossy highlight along the top of the bubble.
    static let highlightPath = Path { path in
        path.move(to: CGPoint(x: 23, y: 51))
        path.addCurve(to: CGPoint(x: 63, y: 21), control1: CGPoint(x: 26, y: 35), control2: CGPoint(x: 43, y: 22))
        path.addCurve(to: CGPoint(x: 100, y: 33), control1: CGPoint(x: 79, y: 20), control2: CGPoint(x: 92, y: 25))
    }

    /// A color from a 24-bit RGB value; the mark keeps its colors in Light and Dark.
    private static func rgb(_ value: UInt32) -> Color {
        Color(
            red: Double((value >> 16) & 255) / 255,
            green: Double((value >> 8) & 255) / 255,
            blue: Double(value & 255) / 255
        )
    }
}

/// Where the mark sits on the public-name step, the first screen of the setup.
enum LaunchLayout {
    /// Side of the mark's square, in points.
    static let markSize: CGFloat = 72
    /// Distance from the top safe-area edge to the mark's square.
    static let markTop: CGFloat = 64
    /// Distance from the leading edge to the mark's square.
    static let markLeading: CGFloat = 25
}

/// The launch canvas, shown while the saved data loads: the first frame matches the static
/// launch screen (three dots on the `LaunchBackground` color), then on a cold launch the mark
/// animates for at most 980 ms (`LaunchMarkScene`). It is replaced as soon as the destination is
/// ready, whatever the time, so nothing waits for it. On a later reload in the same process,
/// and with Reduce Motion, it shows the resting frame. Hidden from VoiceOver.
struct LaunchCanvas: View {
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    /// When the animation started; nil shows the resting frame. Claimed once per process.
    @State private var start: Date? = LaunchPlayback.claim()
    /// A frame to hold instead, in milliseconds (`--screen launch-MS`, for screenshots).
    var frozenTime: Double?

    /// The theme's background under the launch scene.
    var body: some View {
        ZStack {
            MagHopSurface.background
                .ignoresSafeArea()
            if let frozenTime {
                LaunchMarkScene(time: frozenTime, theme: theme, dark: scheme == .dark)
            } else if let start {
                TimelineView(.animation) { context in
                    LaunchMarkScene(
                        time: context.date.timeIntervalSince(start) * 1000,
                        theme: theme,
                        dark: scheme == .dark
                    )
                }
            } else {
                LaunchMarkScene(time: LaunchPlayback.duration, theme: theme, dark: scheme == .dark)
            }
        }
        .accessibilityHidden(true)
        .task {
            guard start != nil else { return }
            // Stop the timeline once the animation has settled.
            try? await Task.sleep(nanoseconds: UInt64(LaunchPlayback.duration + 40) * 1_000_000)
            start = nil
        }
    }
}
