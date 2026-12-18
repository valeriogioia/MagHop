// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// The animated launch mark (design/README.md → Launch motion, "With name"; the timing reference
// is design/kit/MagHop-Launch.svg). The static launch storyboard shows three 16 pt dots, 29 pt
// apart, centered in the full window. The first app frame draws the same dots on the same
// colors; on a cold launch the middle dot hops up, the others spread, the bubble forms (Pop:
// lime with a cobalt outline; Glass: the glass artwork fades in over 230–450 ms), the triangle
// is drawn, one highlight travels left → top → right, and the name rises, all within 980 ms.
// The scene is decorative and never delays navigation: the launch canvas is replaced as soon
// as the destination is ready, whatever the time.

/// The colors of the static launch screen (`LaunchBackground` and `LaunchDotColor` in the app's asset
/// catalog), which the first app frame matches before the saved theme takes over.
enum LaunchColors {
    /// Warm white in Light, ink in Dark.
    static func background(dark: Bool) -> Color {
        MagHopPalette.color(dark ? 0x101114 : 0xFAF9F5)
    }

    /// Cobalt in Light, periwinkle in Dark.
    static func dot(dark: Bool) -> Color {
        MagHopPalette.color(dark ? 0xA8BAFF : 0x0A32E5)
    }

    /// Pop's cobalt.
    static let cobalt = MagHopPalette.color(0x0A32E5)
    /// Pop's lime.
    static let lime = MagHopPalette.color(0xDDFF29)
}

/// Plays the launch animation at most once per process: on a cold launch, never on a resume
/// or a later reload, and never with Reduce Motion.
@MainActor
enum LaunchPlayback {
    /// Whether the animation was already started or skipped in this process.
    private static var claimed = false

    /// The start time of the animation if it may play now, else nil (the resting frame).
    static func claim() -> Date? {
        guard !claimed else { return nil }
        claimed = true
        #if canImport(UIKit)
        if UIAccessibility.isReduceMotionEnabled {
            return nil
        }
        #endif
        return Date()
    }

    /// The length of the animation, in milliseconds.
    static let duration: Double = 980
}

/// The launch scene: the launch colors under the 300 × 300 pt composition, centered in the full
/// window independently of the status bar. `time` is in milliseconds since the first frame;
/// `LaunchPlayback.duration` or more is the resting frame.
struct LaunchMarkScene: View {
    let time: Double
    let theme: MagHopTheme
    let dark: Bool

    /// The canvas, the glass artwork (Glass) and the vector layers.
    var body: some View {
        let glass = theme == .glass
        let t = min(max(time, 0), LaunchPlayback.duration)
        GeometryReader { geometry in
            ZStack {
                // Glass: the launch colors fade out over the theme's background.
                LaunchColors.background(dark: dark)
                    .opacity(glass ? LaunchTracks.glassCanvas.value(at: t)[0] : 1)
                ZStack {
                    if glass {
                        let pose = LaunchTracks.glassArt.value(at: t)
                        MagHopMark(style: .glass)
                            .frame(width: 252, height: 252)
                            .scaleEffect(pose[1])
                            .opacity(pose[0])
                            .position(x: 150, y: 142)
                    }
                    Canvas { context, _ in
                        LaunchMarkDrawing(time: t, glass: glass, dark: dark).draw(in: &context)
                    }
                    .frame(width: 300, height: 300)
                    nameView(t: t, glass: glass)
                }
                .frame(width: 300, height: 300)
                .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    /// The MagHop name under the bubble, rising into place.
    private func nameView(t: Double, glass: Bool) -> some View {
        let pose = LaunchTracks.name.value(at: t)
        let palette = theme.palette(for: dark ? .dark : .light)
        return Text(verbatim: "MagHop")
            .font(.system(size: glass ? 48 : 51, weight: glass ? .bold : .heavy))
            .tracking((glass ? 48 : 51) * -0.038)
            .foregroundStyle(palette.ink)
            .fixedSize()
            .opacity(pose[1])
            .position(x: 149, y: (glass ? 237.4 : 232) + pose[0])
    }
}

/// Pop's app mark: the resting frame of the Pop launch scene without the name (the lime bubble,
/// its cobalt outline and offset shadow, the two accent strokes, the triangle and the three
/// nodes), cropped to the square around the symbol and scaled to fit. `MagHopMark` shows it in
/// Pop, so the App Lock screens and the cover match the end of the launch animation.
struct PopLaunchMark: View {
    /// Whether the dark color scheme is active: the accent strokes turn lime.
    let dark: Bool

    /// The square of the 300-point scene around the bubble, its shadow and the accent strokes.
    static let crop = CGRect(x: 59.5, y: -5, width: 210, height: 210)

    /// The scaled drawing.
    var body: some View {
        let time = LaunchPlayback.duration
        let dark = dark
        let crop = Self.crop
        Canvas { context, size in
            let scale = min(size.width, size.height) / crop.width
            context.translateBy(x: (size.width - crop.width * scale) / 2, y: (size.height - crop.height * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -crop.minX, y: -crop.minY)
            LaunchMarkDrawing(time: time, glass: false, dark: dark).draw(in: &context)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// Draws the vector layers of the scene in its 300-point space.
private struct LaunchMarkDrawing {
    let time: Double
    let glass: Bool
    let dark: Bool

    /// Bubble (Pop), rays (Pop), route, nodes, highlight and its arrival ring.
    func draw(in context: inout GraphicsContext) {
        let t = time
        if !glass {
            drawShell(in: &context, t: t)
            drawRays(in: &context, t: t)
        }
        // The route and the nodes: the launch dot color turns cobalt; in Glass they fade out
        // into the artwork's own nodes.
        let ink = LaunchTracks.ink(glass: glass).value(at: t)
        let color = Self.inkColor(dark: dark, mix: ink[0])
        var inkLayer = context
        inkLayer.opacity = ink[1]
        let wire = LaunchTracks.wire.value(at: t)
        if wire[0] > 0 {
            var wireLayer = inkLayer
            wireLayer.opacity *= wire[0]
            let trimmed = LaunchPaths.triangle.trimmedPath(from: 0, to: 1 - wire[1])
            wireLayer.stroke(trimmed, with: .color(color),
                             style: StrokeStyle(lineWidth: 6.5, lineCap: .round, lineJoin: .round))
        }
        for node in LaunchTracks.nodes {
            let pose = node.track.value(at: t)
            let center = CGPoint(x: node.x + pose[0], y: node.y + pose[1])
            let radius = pose[2]
            inkLayer.fill(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius,
                                                 width: radius * 2, height: radius * 2)), with: .color(color))
        }
        // One highlight from left to top to right, then a ring where it arrives.
        let pulse = LaunchTracks.pulse.value(at: t)
        if pulse[0] > 0 {
            var layer = context
            layer.opacity = pulse[0]
            let center = CGPoint(x: pulse[1], y: pulse[2])
            layer.fill(Path(ellipseIn: CGRect(x: center.x - 8, y: center.y - 8, width: 16, height: 16)),
                       with: .color(.white.opacity(0.3)))
            layer.fill(Path(ellipseIn: CGRect(x: center.x - 4, y: center.y - 4, width: 8, height: 8)),
                       with: .color(.white))
        }
        let hit = LaunchTracks.hit.value(at: t)
        if hit[0] > 0 {
            var layer = context
            layer.opacity = hit[0]
            let radius = 15 * hit[1]
            layer.stroke(Path(ellipseIn: CGRect(x: 200 - radius, y: 122 - radius, width: radius * 2, height: radius * 2)),
                         with: .color(.white), lineWidth: 2 * hit[1])
        }
    }

    /// The node color: the launch dot color (cobalt or periwinkle) mixed toward cobalt.
    private static func inkColor(dark: Bool, mix: Double) -> Color {
        let start: [Double] = dark ? [0xA8, 0xBA, 0xFF] : [0x0A, 0x32, 0xE5]
        let end: [Double] = [0x0A, 0x32, 0xE5]
        var channels: [Double] = []
        for index in 0..<3 {
            let value: Double = start[index] + (end[index] - start[index]) * mix
            channels.append(value / 255)
        }
        return Color(.sRGB, red: channels[0], green: channels[1], blue: channels[2])
    }

    /// The lime bubble with its cobalt outline and offset shadow, turning into place.
    private func drawShell(in context: inout GraphicsContext, t: Double) {
        let pose = LaunchTracks.shell.value(at: t)
        guard pose[2] > 0 else { return }
        var layer = context
        layer.opacity = pose[2]
        layer.translateBy(x: 150, y: 112)
        layer.rotate(by: .degrees(pose[0]))
        layer.scaleBy(x: pose[1], y: pose[1])
        layer.translateBy(x: -150, y: -112)
        let outline = StrokeStyle(lineWidth: 5, lineJoin: .round)
        let shadow = LaunchPaths.bubble.offsetBy(dx: 2, dy: 8)
        layer.fill(shadow, with: .color(LaunchColors.cobalt))
        layer.stroke(shadow, with: .color(LaunchColors.cobalt), style: outline)
        layer.fill(LaunchPaths.bubble, with: .color(LaunchColors.lime))
        layer.stroke(LaunchPaths.bubble, with: .color(LaunchColors.cobalt), style: outline)
    }

    /// The two accent strokes at the top right: cobalt in Light, lime in Dark.
    private func drawRays(in context: inout GraphicsContext, t: Double) {
        let pose = LaunchTracks.rays.value(at: t)
        guard pose[3] > 0 else { return }
        var layer = context
        layer.opacity = pose[3]
        layer.translateBy(x: 218 + pose[0], y: 53 + pose[1])
        layer.scaleBy(x: pose[2], y: pose[2])
        layer.translateBy(x: -218, y: -53)
        let color = dark ? LaunchColors.lime : LaunchColors.cobalt
        layer.fill(LaunchPaths.rayOne, with: .color(color))
        layer.fill(LaunchPaths.rayTwo, with: .color(color))
    }
}

/// The vector paths of design/kit/MagHop-Launch.svg, in its 300-point space.
private enum LaunchPaths {
    /// The speech bubble.
    static let bubble = Path { path in
        path.move(to: CGPoint(x: 79, y: 142))
        path.addCurve(to: CGPoint(x: 75, y: 74), control1: CGPoint(x: 62, y: 123), control2: CGPoint(x: 61, y: 96))
        path.addCurve(to: CGPoint(x: 152, y: 39), control1: CGPoint(x: 89, y: 51), control2: CGPoint(x: 115, y: 42))
        path.addCurve(to: CGPoint(x: 236, y: 96), control1: CGPoint(x: 198, y: 35), control2: CGPoint(x: 232, y: 56))
        path.addCurve(to: CGPoint(x: 167, y: 167), control1: CGPoint(x: 240, y: 133), control2: CGPoint(x: 210, y: 163))
        path.addCurve(to: CGPoint(x: 121, y: 163), control1: CGPoint(x: 147, y: 169), control2: CGPoint(x: 135, y: 166))
        path.addLine(to: CGPoint(x: 82, y: 179))
        path.addQuadCurve(to: CGPoint(x: 74, y: 173), control: CGPoint(x: 72, y: 183))
        path.closeSubpath()
    }

    /// The route between the three nodes.
    static let triangle = Path { path in
        path.move(to: CGPoint(x: 106, y: 126))
        path.addLine(to: CGPoint(x: 157, y: 80))
        path.addLine(to: CGPoint(x: 200, y: 122))
        path.closeSubpath()
    }

    /// The upper accent stroke.
    static let rayOne = Path { path in
        path.move(to: CGPoint(x: 216, y: 39))
        path.addLine(to: CGPoint(x: 227, y: 13))
        path.addQuadCurve(to: CGPoint(x: 233, y: 11), control: CGPoint(x: 229, y: 9))
        path.addLine(to: CGPoint(x: 240, y: 15))
        path.addQuadCurve(to: CGPoint(x: 240, y: 21), control: CGPoint(x: 243, y: 17))
        path.addLine(to: CGPoint(x: 222, y: 43))
        path.addQuadCurve(to: CGPoint(x: 216, y: 39), control: CGPoint(x: 213, y: 48))
        path.closeSubpath()
    }

    /// The lower accent stroke.
    static let rayTwo = Path { path in
        path.move(to: CGPoint(x: 235, y: 50))
        path.addLine(to: CGPoint(x: 257, y: 38))
        path.addQuadCurve(to: CGPoint(x: 263, y: 40), control: CGPoint(x: 261, y: 36))
        path.addLine(to: CGPoint(x: 265, y: 46))
        path.addQuadCurve(to: CGPoint(x: 262, y: 51), control: CGPoint(x: 266, y: 50))
        path.addLine(to: CGPoint(x: 238, y: 57))
        path.addQuadCurve(to: CGPoint(x: 235, y: 50), control: CGPoint(x: 230, y: 57))
        path.closeSubpath()
    }
}

/// The keyframe tracks of the reference, in milliseconds.
enum LaunchTracks {
    /// The reference's default curve, `cubic-bezier(.22,.72,.28,1)`.
    static let standard = LaunchCurve(0.22, 0.72, 0.28, 1)
    /// The wind-up before a hop.
    static let windUp = LaunchCurve(0.25, 0, 0.2, 1)
    /// The fall after the apex of a hop.
    static let fall = LaunchCurve(0.5, 0, 0.68, 0.5)

    /// A node: its resting center, and a track of (dx, dy, radius). It starts as a 16 pt dot
    /// on the storyboard's row (y 150, x `start`).
    struct Node {
        let x: Double
        let y: Double
        let track: LaunchTrack
    }

    /// Top, left and right nodes, which hop at 30, 104 and 145 ms.
    static let nodes = [
        node(x: 157, y: 80, radius: 13, start: 150, apex: -12, at: 30),
        node(x: 106, y: 126, radius: 17, start: 121, apex: -6, at: 104),
        node(x: 200, y: 122, radius: 14, start: 179, apex: -6, at: 145),
    ]

    /// The track of a node that hops at `time`.
    private static func node(x: Double, y: Double, radius: Double, start: Double, apex: Double, at time: Double) -> Node {
        let initial = [start - x, 150 - y, 8]
        return Node(x: x, y: y, track: LaunchTrack([
            .init(0, initial),
            .init(time, initial, windUp),
            .init(time + 235, [0, apex, radius * 1.04], fall),
            .init(time + 328, [0, 2, radius * 0.98]),
            .init(time + 430, [0, 0, radius]),
        ]))
    }

    /// The route and nodes: (cobalt mix, opacity). Glass fades them out by 510 ms.
    static func ink(glass: Bool) -> LaunchTrack {
        LaunchTrack([
            .init(0, [0, 1]),
            .init(glass ? 350 : 240, [1, 1]),
            .init(510, [1, glass ? 0 : 1]),
        ])
    }

    /// The route: (opacity, remaining dash), drawn from 370 ms.
    static let wire = LaunchTrack([
        .init(0, [0, 1]),
        .init(370, [0, 1]),
        .init(402, [1, 0.88]),
        .init(685, [1, 0]),
    ])

    /// Pop's bubble: (rotation in degrees, scale, opacity), forming from 196 ms.
    static let shell = LaunchTrack([
        .init(0, [-10, 0.5, 0]),
        .init(196, [-10, 0.5, 0]),
        .init(312, [1, 0.98, 1]),
        .init(395, [2, 1.065, 1]),
        .init(575, [0, 1, 1]),
    ])

    /// Pop's accent strokes: (dx, dy, scale, opacity).
    static let rays = LaunchTrack([
        .init(0, [-8, 8, 0.25, 0]),
        .init(468, [-8, 8, 0.25, 0]),
        .init(615, [2, -2, 1.12, 1]),
        .init(790, [0, 0, 1, 1]),
    ])

    /// Glass: the opacity of the launch colors over the theme's background.
    static let glassCanvas = LaunchTrack([
        .init(0, [1]),
        .init(460, [0]),
    ])

    /// Glass: the artwork's (opacity, scale), fading in over 230–450 ms.
    static let glassArt = LaunchTrack([
        .init(0, [0, 0.88]),
        .init(230, [0, 0.88]),
        .init(450, [1, 1]),
    ])

    /// The highlight: (opacity, x, y).
    static let pulse = LaunchTrack([
        .init(0, [0, 106, 126]),
        .init(480, [0, 106, 126], .linear),
        .init(510, [1, 106, 126], .linear),
        .init(650, [1, 157, 80], .linear),
        .init(775, [1, 200, 122]),
        .init(880, [0, 200, 122]),
    ])

    /// The ring where the highlight arrives: (opacity, scale).
    static let hit = LaunchTrack([
        .init(0, [0, 0.5]),
        .init(746, [0, 0.5]),
        .init(788, [1, 0.85]),
        .init(980, [0, 1.75]),
    ])

    /// The name: (dy, opacity), rising from 372 ms with a 2 pt overshoot.
    static let name = LaunchTrack([
        .init(0, [14, 0]),
        .init(372, [14, 0]),
        .init(630, [-2, 1]),
        .init(795, [0, 1]),
    ])
}

/// A keyframe track of several values; like CSS, a keyframe's curve eases the segment that
/// starts at it, and the last keyframe holds.
struct LaunchTrack {
    /// One keyframe.
    struct Keyframe {
        let time: Double
        let values: [Double]
        let curve: LaunchCurve

        /// A keyframe at `time` ms, eased by `curve` toward the next one.
        init(_ time: Double, _ values: [Double], _ curve: LaunchCurve = LaunchTracks.standard) {
            self.time = time
            self.values = values
            self.curve = curve
        }
    }

    let keyframes: [Keyframe]

    /// A track of keyframes in increasing time.
    init(_ keyframes: [Keyframe]) {
        self.keyframes = keyframes
    }

    /// The values at `time` ms.
    func value(at time: Double) -> [Double] {
        guard let first = keyframes.first else { return [] }
        if time <= first.time { return first.values }
        for index in 1..<keyframes.count {
            let next = keyframes[index]
            guard time < next.time else { continue }
            let previous = keyframes[index - 1]
            let span = next.time - previous.time
            let progress = previous.curve.y(atX: span > 0 ? (time - previous.time) / span : 1)
            return zip(previous.values, next.values).map { $0 + ($1 - $0) * progress }
        }
        return keyframes[keyframes.count - 1].values
    }
}

/// A CSS `cubic-bezier` timing curve.
struct LaunchCurve {
    let x1, y1, x2, y2: Double

    /// The curve through (0, 0), (x1, y1), (x2, y2) and (1, 1).
    init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) {
        self.x1 = x1
        self.y1 = y1
        self.x2 = x2
        self.y2 = y2
    }

    /// The linear curve.
    static let linear = LaunchCurve(0, 0, 1, 1)

    /// The eased progress at `x` (0 to 1).
    func y(atX x: Double) -> Double {
        let x = min(max(x, 0), 1)
        // Solve bezierX(s) = x by bisection, which is monotonic for x1, x2 in 0...1.
        var low = 0.0
        var high = 1.0
        var s = x
        for _ in 0..<30 {
            let value = Self.bezier(s, x1, x2)
            if abs(value - x) < 1e-5 { break }
            if value < x { low = s } else { high = s }
            s = (low + high) / 2
        }
        return Self.bezier(s, y1, y2)
    }

    /// One coordinate of the curve at parameter `s`.
    private static func bezier(_ s: Double, _ p1: Double, _ p2: Double) -> Double {
        let inverse = 1 - s
        return 3 * inverse * inverse * s * p1 + 3 * inverse * s * s * p2 + s * s * s
    }
}
