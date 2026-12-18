// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
#if canImport(CoreImage)
import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
#endif

/// The modules of a QR code, generated on the device, with the quiet zone that scanners need.
///
/// The symbol comes from CoreImage's `CIQRCodeGenerator`; the quiet zone is added here, so it
/// is exactly `quietZone` modules wide whatever CoreImage adds itself.
public struct QRCodeMatrix: Equatable, Sendable {
    /// Width of the light border around the symbol, in modules.
    public static let quietZone = 4

    /// Number of modules per side of the symbol, without the quiet zone.
    public let size: Int
    /// The dark modules of the symbol, row by row (`size * size` values).
    public let modules: [Bool]

    /// Creates a matrix from its modules; nil when the count is not `size * size`.
    public init?(size: Int, modules: [Bool]) {
        guard size > 0, modules.count == size * size else { return nil }
        self.size = size
        self.modules = modules
    }

    /// Number of modules per side including the quiet zone on both sides.
    public var paddedSize: Int {
        size + 2 * Self.quietZone
    }

    /// Whether the module at a position of the symbol (without the quiet zone) is dark.
    public func isDark(row: Int, column: Int) -> Bool {
        guard (0..<size).contains(row), (0..<size).contains(column) else { return false }
        return modules[row * size + column]
    }

    /// Whether the module at a position of the padded code (quiet zone included) is dark.
    public func isDarkPadded(row: Int, column: Int) -> Bool {
        isDark(row: row - Self.quietZone, column: column - Self.quietZone)
    }

    #if canImport(CoreImage)
    /// Encodes `text` (UTF-8, error correction level M); nil when CoreImage cannot encode it.
    public init?(encoding text: String) {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let extent = output.extent.integral
        let width = Int(extent.width)
        let height = Int(extent.height)
        guard width > 0, width == height, width < 1024 else { return nil }

        // One pixel per module, read back as 8-bit gray.
        let context = CIContext(options: [.useSoftwareRenderer: true])
        guard let image = context.createCGImage(output, from: extent) else { return nil }
        var pixels = [UInt8](repeating: 255, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let bitmap = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            bitmap.interpolationQuality = .none
            bitmap.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }

        // Crop CoreImage's own margin: keep the bounding box of the dark modules.
        let dark = pixels.map { $0 < 128 }
        var minRow = height, maxRow = -1, minColumn = width, maxColumn = -1
        for row in 0..<height {
            for column in 0..<width where dark[row * width + column] {
                minRow = min(minRow, row)
                maxRow = max(maxRow, row)
                minColumn = min(minColumn, column)
                maxColumn = max(maxColumn, column)
            }
        }
        let side = maxRow - minRow + 1
        guard maxRow >= 0, side == maxColumn - minColumn + 1 else { return nil }
        var modules: [Bool] = []
        modules.reserveCapacity(side * side)
        for row in minRow...maxRow {
            for column in minColumn...maxColumn {
                modules.append(dark[row * width + column])
            }
        }
        self.init(size: side, modules: modules)
    }

    /// An opaque gray image of the code with its quiet zone: dark modules on white, each module
    /// `pixelsPerModule` pixels wide, so the edges fall on whole pixels.
    public func image(pixelsPerModule: Int, dark: UInt8 = 0x11) -> CGImage? {
        guard pixelsPerModule > 0 else { return nil }
        let side = paddedSize * pixelsPerModule
        var pixels = [UInt8](repeating: 255, count: side * side)
        for row in 0..<paddedSize {
            for column in 0..<paddedSize where isDarkPadded(row: row, column: column) {
                for y in row * pixelsPerModule..<(row + 1) * pixelsPerModule {
                    let start = y * side + column * pixelsPerModule
                    for index in start..<start + pixelsPerModule {
                        pixels[index] = dark
                    }
                }
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(
            width: side,
            height: side,
            bitsPerComponent: 8,
            bitsPerPixel: 8,
            bytesPerRow: side,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }
    #endif
}
