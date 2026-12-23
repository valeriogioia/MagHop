// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import AVFoundation
import Foundation
import Testing
@testable import MessengerCore

/// A private folder for the files of one test, removed with `remove()`.
struct VideoTestFolder {
    /// The folder.
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("VideoTests-" + UUID().uuidString, isDirectory: true)

    /// Creates the folder.
    init() throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    /// Writes a sample movie into the folder.
    func sample(_ name: String = "clip.mov", _ options: SampleVideo.Options = .init()) async throws -> URL {
        let file = url.appendingPathComponent(name)
        try await SampleVideo.write(to: file, options: options)
        return file
    }

    /// Removes the folder.
    func remove() {
        try? FileManager.default.removeItem(at: url)
    }
}

@Suite("Sample videos")
struct SampleVideoTests {
    @Test("A sample has the length, tracks, date and place that were asked for", arguments: ["clip.mov", "clip.mp4"])
    func contents(name: String) async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        let isMovie = name.hasSuffix("mov")
        let url = try await folder.sample(name, .init(
            duration: 2, captureDate: Date(timeIntervalSince1970: 1_717_230_030), place: .init(latitude: 45, longitude: -7.5),
            captions: [.init("Hello", start: 0.5, end: 1.5)], hasTimedMetadata: isMovie
        ))
        let asset = AVURLAsset(url: url)
        let (duration, tracks, metadata) = try await asset.load(.duration, .tracks, .metadata)
        #expect(abs(duration.seconds - 2) < 0.05)
        #expect(Set(tracks.map(\.mediaType)) == (isMovie ? [.video, .audio, .subtitle, .metadata] : [.video, .audio, .subtitle]))
        if isMovie {
            var values: [String] = []
            for item in metadata { values.append(try await item.load(.stringValue) ?? "") }
            #expect(values.contains("2024-06-01T08:20:30Z"))
            #expect(values.contains("+45.0000-007.5000/"))
        }
    }

    @Test("A rotated sample is upright for a player", arguments: [0, 90, 180, 270])
    func rotation(degrees: Int) async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        let url = try await folder.sample("clip.mov", .init(duration: 0.5, rotation: degrees, hasAudio: false))
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        let image = try await generator.image(at: .zero).image
        #expect((image.width > image.height) == (degrees % 180 == 0))
        // The sky is at the top and brighter in blue than the hills at the bottom.
        let top = try #require(averageColor(of: image, row: 0.05)), bottom = try #require(averageColor(of: image, row: 0.78))
        #expect(top.blue > bottom.blue + 40)
    }

    /// The average color of one row of `image`, from 0 at the top to 1 at the bottom.
    private func averageColor(of image: CGImage, row: Double) -> (red: Int, green: Int, blue: Int)? {
        let y = min(image.height - 1, Int(Double(image.height) * row))
        guard let line = image.cropping(to: CGRect(x: 0, y: y, width: image.width, height: 1)) else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .medium
        context.draw(line, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (Int(pixel[0]), Int(pixel[1]), Int(pixel[2]))
    }
}
