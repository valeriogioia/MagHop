// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import AVFoundation
import Foundation
import Testing
@testable import MessengerCore

/// A shortened video must not hold anything of the parts that were cut away, also not hidden by
/// an edit list. So these tests take the edit lists out of the result before they look at it.
@Suite("Nothing outside the chosen part")
struct VideoCutTests {
    /// The chosen part. It starts between two key frames, which are one second apart, inside a
    /// caption and just before a frame.
    private static let part = VideoRange(start: 1.5317, end: 2.9)

    @Test("Pictures, sound, captions and timed values are only from the part", arguments: PhotoQuality.allCases, ["clip.mov", "clip.mp4"])
    func contents(quality: PhotoQuality, name: String) async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        let preparer = VideoPreparer(directory: folder.url.appendingPathComponent("work"))
        let source = try await preparer.importVideo(from: try await folder.sample(name, .init(
            duration: 5, width: 640, height: 360,
            captions: [.init("before", start: 0.2, end: 1), .init("across", start: 1.2, end: 1.8), .init("inside", start: 2, end: 2.4),
                       .init("after", start: 3.5, end: 4)],
            hasTimedMetadata: name.hasSuffix("mov"), bitRate: 3_000_000
        )), name: name)
        let result = try await preparer.prepare(.init(source: source, range: Self.part, quality: quality)) { _ in }
        let bare = try withoutEditLists(result.url, in: folder)

        // Every stored picture looks like a source picture of the part.
        let originals = try await pictures(of: source.url), found = try await pictures(of: bare)
        let stored = try storedPictures(of: result.url)
        #expect(found.count == stored)
        #expect((40 ... 43).contains(stored))
        for picture in found {
            let differences = originals.map { difference($0.pixels, picture.pixels) }
            let match = originals[try #require(differences.indices.min { differences[$0] < differences[$1] })]
            #expect(match.time > Self.part.start - 1.0 / 30 && match.time < Self.part.end)
        }
        // Every stored sound has the pitch of a half second that the part touches.
        let sound = try await samples(of: bare)
        let window = 4_410
        var heard: Set<Int> = []
        for start in stride(from: 0, to: sound.count - window, by: window) {
            let piece = sound[start ..< start + window]
            let levels = (0 ..< 10).map { strength(SampleVideo.pitch(at: Double($0) / 2), in: piece) }
            for (index, level) in levels.enumerated() where level > 0.02 { heard.insert(index) }
        }
        #expect(heard == [3, 4, 5])

        // Captions and timed values, read from the bytes of the file.
        let bytes = try Data(contentsOf: result.url)
        for text in ["across", "inside"] { #expect(bytes.range(of: Data(text.utf8)) != nil) }
        for text in ["before", "after"] { #expect(bytes.range(of: Data(text.utf8)) == nil) }
        if name.hasSuffix("mov") { #expect(try await timedValues(of: bare) == [2, 3]) }
    }

    @Test("Preview pictures and chapter lists of the whole clip are left out of a part only")
    func previews() async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        let preparer = VideoPreparer(directory: folder.url.appendingPathComponent("work"))
        let jpeg: [UInt8] = [0xFF, 0xD8, 0xFF, 0xE0] + Array("PREVIEW".utf8) + Array(repeating: 7, count: 300)
        let clip = try await folder.sample("clip.mp4", .init(duration: 3))
        // As cameras and shops write them: a thumbnail, a cover inside the item list, chapters, a note.
        let heic = box("ftyp", Array("heic".utf8) + [0, 0, 0, 0] + Array("mif1heic".utf8)) + box("mdat", Array("HIDDEN".utf8))
        let items = box("covr", box("data", jpeg)) + box("desc", box("data", Array("My trip".utf8))) + box("snal", box("data", heic))
        let list = box("meta", [0, 0, 0, 0] + box("hdlr", Array(repeating: 0, count: 24)) + box("ilst", items))
        let notes = box("chpl", Array("Chapter one".utf8)) + box("auth", Array("Maya".utf8))
        try addMetadata(box("udta", box("thmb", jpeg) + list + notes), to: clip)
        let source = try await preparer.importVideo(from: clip, name: "clip.mp4")

        let request = VideoPreparationRequest(source: source, range: .init(start: 1, end: 2), quality: .small)
        let part = try Data(contentsOf: try await preparer.prepare(request) { _ in }.url)
        for text in ["PREVIEW", "HIDDEN", "Chapter one"] { #expect(part.range(of: Data(text.utf8)) == nil) }
        for text in ["My trip", "Maya"] { #expect(part.range(of: Data(text.utf8)) != nil) }
        let whole = try Data(contentsOf: try await preparer.prepare(.init(source: source, quality: .original)) { _ in }.url)
        #expect(whole == (try Data(contentsOf: clip)))
    }

    @Test("A list that lies about its lengths is left out when it has a picture, and never ends the app")
    func damagedPreviews() {
        let jpeg: [UInt8] = [0xFF, 0xD8, 0xFF, 0xE0]
        let lying: [UInt8] = [0, 0, 0, 20] + Array("udta".utf8) + [0xFF, 0xFF, 0xFF, 0xFF] + Array("thmb".utf8) + jpeg
        #expect(MovieMetadata.kept(lying, isPart: true).isEmpty)
        #expect(MovieMetadata.kept(lying, isPart: false) == lying)
        #expect(MovieMetadata.kept([], isPart: true).isEmpty)
        var deep = box("thmb", jpeg)
        for _ in 0 ..< 200 { deep = box("udta", deep) }
        #expect(!MovieMetadata.kept(deep, isPart: true).contains(0xD8))
        let plain = box("udta", box("auth", Array("Maya".utf8)) + [0, 0, 0, 0])
        #expect(MovieMetadata.kept(plain, isPart: true) == plain)
    }

    @Test("A copy that stores more than its part, or a box of its own, is refused")
    func surplus() async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        let clip = try await folder.sample("clip.mov", .init(duration: 3))
        let movie = try MovieFile(contentsOf: clip)
        let all = Array(movie.tracks.indices)
        /// Whether the clip passes as a copy of itself with this length.
        func isKept(_ copy: URL, length: Double) throws -> Bool {
            do {
                try MovieMetadata.check(from: movie, at: clip, in: copy, trackIndexes: all, isPart: true, length: length)
                return true
            } catch is VideoCheckFailure {
                return false
            }
        }
        // The first round makes the boxes those of a copy.
        try MovieMetadata.transfer(from: movie, at: clip, to: clip, trackIndexes: all, isPart: true)
        #expect(try isKept(clip, length: 3))
        // Three seconds of media for a part of one second: an edit list would only hide the rest.
        #expect(try !isKept(clip, length: 1))
        let extra = folder.url.appendingPathComponent("extra.mov")
        try FileManager.default.copyItem(at: clip, to: extra)
        try addMetadata(box("junk", Array("From outside".utf8)), to: extra)
        #expect(try !isKept(extra, length: 3))
    }

    // MARK: - Files

    /// A box around a payload.
    private func box(_ type: String, _ payload: [UInt8]) -> [UInt8] {
        withUnsafeBytes(of: UInt32(payload.count + 8).bigEndian) { Array($0) } + Array(type.utf8) + payload
    }

    /// Adds a metadata box at the end of the movie box, which must be the last box of the file.
    private func addMetadata(_ metadata: [UInt8], to url: URL) throws {
        let movie = try MovieFile(contentsOf: url)
        try #require(movie.topLevel.last?.type == "moov")
        let data = try Data(contentsOf: url)
        try (data.prefix(movie.movieOffset) + Data(box("moov", Array(movie.movie.dropFirst(8)) + metadata))).write(to: url)
    }

    /// A copy of a movie that shows and plays everything stored in it: without edit lists, and
    /// with twice the length, because the pictures of an MP4 then start later and would end after it.
    private func withoutEditLists(_ url: URL, in folder: VideoTestFolder) throws -> URL {
        var data = try Data(contentsOf: url)
        let movie = try MovieFile(contentsOf: url)
        /// Doubles the length in a header, which is `position` bytes into it, or `wide` with 64 bits.
        func stretch(_ header: MovieFile.Box, position: Int, wide: Int) {
            let isWide = movie.movie[header.payload.lowerBound] == 1
            let start = header.payload.lowerBound + (isWide ? wide : position), length = isWide ? 8 : 4
            let value = movie.movie[start ..< start + length].reduce(UInt64(0)) { $0 << 8 | UInt64($1) } * 2
            let bytes = withUnsafeBytes(of: value.bigEndian) { Array($0) }
            let offset = movie.movieOffset + start
            data.replaceSubrange(offset ..< offset + length, with: bytes.suffix(length))
        }
        let children = try MovieFile.boxes(in: movie.movie, 8 ..< movie.movie.count)
        for box in children where box.type == "mvhd" { stretch(box, position: 16, wide: 24) }
        for track in movie.tracks {
            for part in try MovieFile.boxes(in: movie.movie, track.box.payload) {
                switch part.type {
                case "edts":
                    let type = movie.movieOffset + part.range.lowerBound + 4
                    data.replaceSubrange(type ..< type + 4, with: Data("free".utf8))
                case "tkhd":
                    stretch(part, position: 20, wide: 28)
                case "mdia":
                    for box in try MovieFile.boxes(in: movie.movie, part.payload) where box.type == "mdhd" {
                        stretch(box, position: 16, wide: 24)
                    }
                default:
                    break
                }
            }
        }
        let bare = folder.url.appendingPathComponent("bare-" + url.lastPathComponent)
        try data.write(to: bare)
        return bare
    }

    /// How many pictures the first picture track of a movie stores.
    private func storedPictures(of url: URL) throws -> Int {
        let movie = try MovieFile(contentsOf: url)
        var range = try #require(movie.tracks.first { $0.handler == "vide" }).box.payload
        for type in ["mdia", "minf", "stbl", "stsz"] {
            range = try #require(try MovieFile.boxes(in: movie.movie, range).first { $0.type == type }).payload
        }
        return movie.movie[range.lowerBound + 8 ..< range.lowerBound + 12].reduce(0) { $0 << 8 | Int($1) }
    }

    // MARK: - Content

    /// A decoded picture, small and gray.
    private struct Picture {
        /// Its time in seconds.
        var time: Double
        /// Its brightness, row by row.
        var pixels: [UInt8]
    }

    /// The sum of the differences of two pictures. Written for a debug build, where thousands of
    /// pairs are compared.
    private func difference(_ first: [UInt8], _ second: [UInt8]) -> Int {
        first.withUnsafeBufferPointer { first in
            second.withUnsafeBufferPointer { second in
                var sum = 0, index = 0
                let count = min(first.count, second.count)
                while index < count {
                    sum &+= abs(Int(first[index]) &- Int(second[index]))
                    index &+= 1
                }
                return sum
            }
        }
    }

    /// Every picture of a movie.
    private func pictures(of url: URL) async throws -> [Picture] {
        let width = 80, height = 46
        var result: [Picture] = []
        try await read(.video, of: url, settings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ]) { sample in
            guard let image = sample.imageBuffer else { return }
            CVPixelBufferLockBaseAddress(image, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddressOfPlane(image, 0) else { return }
            let row = CVPixelBufferGetBytesPerRowOfPlane(image, 0)
            let pixels = (0 ..< height).flatMap { Array(UnsafeRawBufferPointer(start: base + $0 * row, count: width)) }
            result.append(Picture(time: sample.outputPresentationTimeStamp.seconds, pixels: pixels))
        }
        return result
    }

    /// All sound of a movie, in mono at 44,100 samples a second, from -1 to 1.
    private func samples(of url: URL) async throws -> [Float] {
        var result: [Float] = []
        try await read(.audio, of: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ]) { sample in
            guard let data = try? sample.dataBuffer?.dataBytes() else { return }
            data.withUnsafeBytes { bytes in
                for value in bytes.bindMemory(to: Int16.self) { result.append(Float(Int16(littleEndian: value)) / 32_768) }
            }
        }
        return result
    }

    /// The numbers in the timed metadata track.
    private func timedValues(of url: URL) async throws -> [Int] {
        var items: [AVMetadataItem] = []
        try await read(.metadata, of: url, settings: nil) { sample in
            items += AVTimedMetadataGroup(sampleBuffer: sample)?.items ?? []
        }
        var result: [Int] = []
        for item in items {
            if let value = try await item.load(.numberValue) { result.append(value.intValue) }
        }
        return result
    }

    /// Reads every sample of the first track of a kind, on a thread of its own.
    private func read(_ kind: AVMediaType, of url: URL, settings: [String: Any]?, _ use: (CMSampleBuffer) -> Void) async throws {
        try await withTaskExecutorPreference(MediaThread()) {
            let asset = AVURLAsset(url: url)
            let track = try #require(try await asset.loadTracks(withMediaType: kind).first)
            let reader = try AVAssetReader(asset: asset)
            let provider = reader.outputProvider(for: AVAssetReaderTrackOutput(track: track, outputSettings: settings))
            try reader.start()
            while let sample = try await provider.next() { sample.withUnsafeSampleBuffer { use($0) } }
            #expect(reader.status != .failed)
        }
    }

    /// How strong a pitch is in a piece of sound: about 0.09 for the tone of a sample video.
    private func strength(_ pitch: Double, in piece: ArraySlice<Float>) -> Double {
        var real = 0.0, imaginary = 0.0
        for (index, value) in piece.enumerated() {
            let angle = 2 * Double.pi * pitch * Double(index) / 44_100
            // A window that fades at both ends keeps the other pitches out.
            let fade = 1 - cos(2 * Double.pi * Double(index) / Double(piece.count))
            real += Double(value) * fade * cos(angle)
            imaginary += Double(value) * fade * sin(angle)
        }
        return 2 * (real * real + imaginary * imaginary).squareRoot() / Double(piece.count)
    }
}
