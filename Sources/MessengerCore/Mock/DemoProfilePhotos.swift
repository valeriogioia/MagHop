// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

// The scripted demo network exists in debug builds only (screenshots, previews and tests);
// release builds compile it out, so they carry neither the mock engine nor its sample data.
#if DEBUG
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Fictional portraits for the demo network and screenshots, drawn with Core Graphics: a
/// stylized person in front of a lake and mountains. No real person is shown.
public enum DemoProfilePhotos {
    /// Colors of one portrait.
    struct Palette {
        let sky: (CGFloat, CGFloat, CGFloat)
        let skin: (CGFloat, CGFloat, CGFloat)
        let hair: (CGFloat, CGFloat, CGFloat)
        let jacket: (CGFloat, CGFloat, CGFloat)
    }

    /// The owner's sample photo, as a picked JPEG of 1600 × 1200 pixels.
    public static func ownerSource() -> Data {
        portrait(width: 1600, height: 1200, palette: Palette(
            sky: (0.62, 0.78, 0.93), skin: (0.93, 0.76, 0.64), hair: (0.12, 0.09, 0.08), jacket: (0.05, 0.45, 0.5)
        ))
    }

    /// A peer's photo as its app would send it: a 256-pixel square JPEG. `seed` picks the colors.
    public static func peer(seed: Int) -> Data {
        let palettes = [
            Palette(sky: (0.55, 0.72, 0.9), skin: (0.78, 0.56, 0.42), hair: (0.2, 0.13, 0.08), jacket: (0.72, 0.3, 0.2)),
            Palette(sky: (0.85, 0.75, 0.6), skin: (0.96, 0.82, 0.7), hair: (0.55, 0.35, 0.15), jacket: (0.2, 0.3, 0.55)),
            Palette(sky: (0.6, 0.8, 0.7), skin: (0.6, 0.42, 0.3), hair: (0.05, 0.05, 0.05), jacket: (0.35, 0.5, 0.25)),
        ]
        return portrait(width: 256, height: 256, palette: palettes[abs(seed) % palettes.count])
    }

    /// Draws a portrait and encodes it as JPEG.
    static func portrait(width: Int, height: Int, palette: Palette) -> Data {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else { return Data() }
        let w = CGFloat(width)
        let h = CGFloat(height)
        let unit = min(w, h)
        func color(_ c: (CGFloat, CGFloat, CGFloat), _ shade: CGFloat = 1) -> CGColor {
            CGColor(srgbRed: c.0 * shade, green: c.1 * shade, blue: c.2 * shade, alpha: 1)
        }
        // Sky, mountains, lake (Core Graphics draws from the bottom up).
        context.setFillColor(color(palette.sky))
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        context.setFillColor(color((0.42, 0.5, 0.58)))
        context.move(to: CGPoint(x: 0, y: h * 0.45))
        context.addLine(to: CGPoint(x: w * 0.22, y: h * 0.78))
        context.addLine(to: CGPoint(x: w * 0.4, y: h * 0.55))
        context.addLine(to: CGPoint(x: w * 0.62, y: h * 0.85))
        context.addLine(to: CGPoint(x: w, y: h * 0.5))
        context.addLine(to: CGPoint(x: w, y: 0))
        context.addLine(to: CGPoint(x: 0, y: 0))
        context.fillPath()
        context.setFillColor(color((0.3, 0.52, 0.62)))
        context.fill(CGRect(x: 0, y: 0, width: w, height: h * 0.4))
        // Shoulders, neck, head, hair.
        let center = w / 2
        context.setFillColor(color(palette.jacket))
        context.fillEllipse(in: CGRect(x: center - unit * 0.42, y: -unit * 0.28, width: unit * 0.84, height: unit * 0.62))
        context.setFillColor(color(palette.skin, 0.9))
        context.fill(CGRect(x: center - unit * 0.07, y: unit * 0.26, width: unit * 0.14, height: unit * 0.14))
        context.setFillColor(color(palette.hair))
        context.fillEllipse(in: CGRect(x: center - unit * 0.2, y: unit * 0.36, width: unit * 0.4, height: unit * 0.46))
        context.setFillColor(color(palette.skin))
        context.fillEllipse(in: CGRect(x: center - unit * 0.155, y: unit * 0.35, width: unit * 0.31, height: unit * 0.38))
        context.setFillColor(color(palette.hair))
        context.fillEllipse(in: CGRect(x: center - unit * 0.17, y: unit * 0.6, width: unit * 0.34, height: unit * 0.16))
        // Eyes and smile.
        context.setFillColor(color((0.15, 0.12, 0.1)))
        context.fillEllipse(in: CGRect(x: center - unit * 0.075, y: unit * 0.53, width: unit * 0.03, height: unit * 0.03))
        context.fillEllipse(in: CGRect(x: center + unit * 0.045, y: unit * 0.53, width: unit * 0.03, height: unit * 0.03))
        context.setStrokeColor(color((0.6, 0.25, 0.25)))
        context.setLineWidth(max(1, unit * 0.012))
        context.addArc(center: CGPoint(x: center, y: unit * 0.48), radius: unit * 0.05, startAngle: .pi * 1.15, endAngle: .pi * 1.85, clockwise: false)
        context.strokePath()
        guard let image = context.makeImage() else { return Data() }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else { return Data() }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        CGImageDestinationFinalize(destination)
        return output as Data
    }
}
#endif
