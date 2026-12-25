// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CoreGraphics
import Foundation
import ImageIO
import MessengerCore
import RNSKit
import Testing
import UniformTypeIdentifiers

/// Whole photos in chat (RM-084): one uniform scale, the 280 pt width cap, the 336 pt or
/// half-window height cap, at most one pixel per pixel, and a 44 pt minimum target.
struct PhotoFitTests {
    /// Fits `width` × `height` on a 390 × 844 pt, 3× phone unless told otherwise.
    private func fit(_ width: Int, _ height: Int, scale: CGFloat = 3, column: CGFloat = 390, window: CGFloat = 844) -> PhotoFit? {
        PhotoFit.fit(PhotoGeometry(pixelWidth: width, pixelHeight: height), displayScale: scale, columnWidth: column, windowHeight: window)
    }

    /// Whether two sizes match within a hundredth of a point.
    private func close(_ size: CGSize?, _ width: CGFloat, _ height: CGFloat) -> Bool {
        guard let size else { return false }
        return abs(size.width - width) < 0.01 && abs(size.height - height) < 0.01
    }

    @Test func panoramaFillsTheWidthCap() {
        let result = fit(1600, 400)
        #expect(close(result?.imageSize, 280, 70))
        #expect(close(result?.targetSize, 280, 70))
    }

    @Test func panoramaInANarrowColumnKeepsItsRatio() {
        // 320 − 2 × 16 − 48 − 2 × 4 = 232 pt.
        let result = fit(4000, 1000, column: 320)
        #expect(close(result?.imageSize, 232, 58))
    }

    @Test func tallScreenshotHitsTheHeightCap() {
        let result = fit(390, 1170)
        #expect(close(result?.imageSize, 112, 336))
    }

    @Test func squareAndLandscapeMatchTheBoards() {
        #expect(close(fit(1254, 1254)?.imageSize, 280, 280))
        #expect(close(fit(1080, 720)?.imageSize, 280, 186.67))
    }

    @Test func tinyImageKeepsItsPixelsInsideAMinimumTarget() {
        let result = fit(72, 72)
        #expect(close(result?.imageSize, 24, 24))
        #expect(close(result?.targetSize, 44, 44))
        // A thin strip is only grown on its short axis.
        let strip = fit(600, 30)
        #expect(close(strip?.imageSize, 200, 10))
        #expect(close(strip?.targetSize, 200, 44))
    }

    @Test func halfWindowCapsTheHeightInLandscape() {
        // A 390 pt high window allows 195 pt.
        let result = fit(1000, 3000, window: 390)
        #expect(close(result?.imageSize, 65, 195))
        #expect(PhotoFit.maximumHeight(windowHeight: 390) == 195)
        #expect(PhotoFit.maximumHeight(windowHeight: 2000) == 336)
    }

    @Test func neverCropsOrDistorts() {
        for (width, height) in [(1600, 400), (390, 1170), (1254, 1254), (72, 72), (5000, 10), (10, 5000), (4032, 3024)] {
            guard let image = fit(width, height)?.imageSize else {
                Issue.record("No fit for \(width) × \(height)")
                continue
            }
            #expect(image.width <= 280.0001 && image.height <= 336.0001)
            let ratio = CGFloat(width) / CGFloat(height)
            #expect(abs(image.width / image.height - ratio) / ratio < 0.0001)
        }
    }

    @Test func waitsForPositiveInputs() {
        #expect(fit(0, 100) == nil)
        #expect(fit(100, 100, scale: 0) == nil)
        #expect(fit(100, 100, column: 0) == nil)
        #expect(fit(100, 100, window: 0) == nil)
    }

    @Test func targetPixelsFollowTheFittedSize() {
        let geometry = PhotoGeometry(pixelWidth: 1600, pixelHeight: 400)
        let result = PhotoFit.fit(geometry, displayScale: 3, columnWidth: 390, windowHeight: 844)
        let pixels = result?.targetPixels(displayScale: 3, source: geometry)
        #expect(pixels?.width == 840)
        #expect(pixels?.height == 210)
        // Never more than the source.
        let tiny = PhotoGeometry(pixelWidth: 72, pixelHeight: 72)
        let small = PhotoFit.fit(tiny, displayScale: 3, columnWidth: 390, windowHeight: 844)
        #expect(small?.targetPixels(displayScale: 3, source: tiny).width == 72)
    }

    @Test func exifOrientationSwapsSidesForQuarterTurns() throws {
        // Stored 300 × 100 with orientation 6 (rotate 90° clockwise): shown 100 × 300.
        let rotated = try #require(PhotoGeometry.read(Self.jpeg(width: 300, height: 100, orientation: 6)))
        #expect(rotated == PhotoGeometry(pixelWidth: 100, pixelHeight: 300, orientation: 6))
        // Mirrored quarter turn (5) swaps as well; a plain mirror (2) does not.
        let transposed = try #require(PhotoGeometry.read(Self.jpeg(width: 300, height: 100, orientation: 5)))
        #expect(transposed.pixelWidth == 100 && transposed.pixelHeight == 300)
        let mirrored = try #require(PhotoGeometry.read(Self.jpeg(width: 300, height: 100, orientation: 2)))
        #expect(mirrored.pixelWidth == 300 && mirrored.pixelHeight == 100)
        // The fit uses the upright size: a tall bubble, not a wide one.
        let result = PhotoFit.fit(rotated, displayScale: 1, columnWidth: 390, windowHeight: 844)
        #expect(close(result?.imageSize, 100, 300))
    }

    @Test func rejectsUnsafeDimensions() {
        #expect(PhotoGeometry.oriented(width: 0, height: 10, orientation: 1) == nil)
        #expect(PhotoGeometry.oriented(width: -5, height: 10, orientation: 1) == nil)
        #expect(PhotoGeometry.oriented(width: 10_000, height: 10_000, orientation: 1) == nil)
        #expect(PhotoGeometry.oriented(width: Int.max, height: 2, orientation: 1) == nil)
        #expect(PhotoGeometry.read(Data([0xFF, 0xD8, 0xFF])) == nil)
    }

    @Test func receivedAndSentPhotosKeepTheirGeometry() throws {
        var fields = LXMFAttachmentFields()
        fields.image = .init(format: "jpg", data: Self.jpeg(width: 300, height: 100, orientation: 6))
        let received = try #require(ReceivedAttachments.records(for: fields).first?.record)
        #expect(received.geometry == PhotoGeometry(pixelWidth: 100, pixelHeight: 300, orientation: 6))
        // Bytes that do not decode get no geometry.
        fields.image = .init(format: "jpg", data: Data(repeating: 0x42, count: 64))
        let broken = try #require(ReceivedAttachments.records(for: fields).first?.record)
        #expect(broken.usability == .unreadableImage)
        #expect(broken.geometry == nil)

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var outgoing = LXMFAttachmentFields()
        outgoing.image = .init(format: "jpg", data: Self.jpeg(width: 1600, height: 400, orientation: 1))
        let sent = try AttachmentFileStore(storeDirectory: folder).store(OutgoingAttachments(fields: outgoing), messageID: UUID())
        #expect(sent.first?.geometry == PhotoGeometry(pixelWidth: 1600, pixelHeight: 400, orientation: 1))
    }

    /// The small photo beside a caption covers its frame, and a very long one decodes few pixels.
    @Test func smallPhotoFillsItsFrame() throws {
        let size = CGSize(width: 84, height: 58)
        for geometry in [PhotoGeometry(pixelWidth: 4000, pixelHeight: 3000), PhotoGeometry(pixelWidth: 3000, pixelHeight: 4000)] {
            let fit = try #require(PhotoFit.fill(geometry, size: size))
            #expect(fit.targetSize == size)
            #expect(fit.imageSize.width >= 84 - 0.01 && fit.imageSize.height >= 58 - 0.01)
            #expect(min(fit.imageSize.width - 84, fit.imageSize.height - 58) < 0.01)
        }
        let long = PhotoGeometry(pixelWidth: 20000, pixelHeight: 100)
        #expect(try #require(PhotoFit.fill(long, size: size)).targetPixels(displayScale: 3, source: long).width <= 1008)
        #expect(PhotoFit.fill(long, size: .zero) == nil)
    }

    @Test func olderRecordsDecodeWithoutGeometry() throws {
        let record = StoredAttachment(kind: .image, name: "Photo.jpg", size: 10, format: "jpg")
        var json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as? [String: Any])
        json["pixelWidth"] = nil
        json["pixelHeight"] = nil
        json["orientation"] = nil
        let decoded = try JSONDecoder().decode(StoredAttachment.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(decoded.geometry == nil)
        #expect(decoded.id == record.id)
    }

    /// A small JPEG of `width` × `height` stored pixels with an EXIF `orientation`.
    static func jpeg(width: Int, height: Int, orientation: Int) -> Data {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        context.setFillColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let output = NSMutableData()
        let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        CGImageDestinationFinalize(destination)
        return output as Data
    }
}
