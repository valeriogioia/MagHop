// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CoreGraphics
import Testing
@testable import MessengerUI

/// The bars of a waveform, drawn as one shape.
@Suite struct VoiceWaveformBarsTests {
    private let bars: [Float] = [0, 0.5, 1, 0.33, 0.77]
    private let rect = CGRect(x: 0, y: 0, width: 201.3, height: 30)

    /// Every bar keeps the place it had in a stack: equally wide, 2 pt apart, centered and at
    /// least 3 pt tall, with its edges on whole pixels.
    @Test func barsStandOnWholePixels() {
        for scale in [CGFloat(1), 2, 3] {
            let width = (rect.width - 8) / 5
            for index in bars.indices {
                let frame = VoiceWaveformBars.frame(of: index, in: bars, rect: rect, scale: scale)
                for edge in [frame.minX, frame.maxX, frame.minY, frame.maxY] {
                    #expect(abs(edge * scale - (edge * scale).rounded()) < 0.001)
                }
                #expect(abs(frame.minX - CGFloat(index) * (width + 2)) <= 0.5 / scale + 0.001)
                #expect(abs(frame.width - width) <= 1 / scale + 0.001)
                #expect(abs(frame.height - max(3, 30 * CGFloat(bars[index]))) <= 1 / scale + 0.001)
                #expect(abs(frame.midY - 15) <= 0.5 / scale + 0.001)
            }
        }
    }

    /// The played and the other bars together cover the waveform, and no bars draw nothing.
    @Test func partsCoverTheWaveform() {
        let played = VoiceWaveformBars(bars: bars, shown: 0 ..< 2, scale: 2).path(in: rect).boundingRect
        let rest = VoiceWaveformBars(bars: bars, shown: 2 ..< 5, scale: 2).path(in: rect).boundingRect
        #expect(played.minX == 0 && played.maxX < rest.minX && abs(rest.maxX - rect.maxX) <= 0.25)
        #expect(VoiceWaveformBars(bars: bars, shown: 0 ..< 0, scale: 2).path(in: rect).isEmpty)
        #expect(VoiceWaveformBars(bars: [], shown: 0 ..< 0, scale: 2).path(in: rect).isEmpty)
    }
}
