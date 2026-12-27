// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import AVFoundation
import Foundation
import Testing
@testable import MessengerCore

/// Adds to a sample movie every kind of detail a camera or an editor leaves, each with a mark that
/// can be searched for in the bytes.
enum MarkedMovie {
    /// The mark.
    static let mark = Array("SECRET+46.6000+012.2000/".utf8)
    /// The mark of bytes in a media box that no track names. A damaged table can point there, and
    /// nothing tells them from samples then.
    static let strayMark = Array("STRAYS+46.6000+012.2000/".utf8)
    /// A date in the headers: seconds since 1904.
    static let date: UInt32 = 3_800_000_000

    /// A box around a payload.
    static func box(_ type: String, _ payload: [UInt8]) -> [UInt8] {
        number(UInt32(payload.count + 8)) + type.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) } + payload
    }

    /// The bytes of a number.
    static func number(_ value: UInt32) -> [UInt8] {
        withUnsafeBytes(of: value.bigEndian) { Array($0) }
    }

    /// The bytes with the payload of every box at `path` changed. Boxes on the way get new lengths.
    static func edit(_ bytes: [UInt8], _ path: [String], _ change: ([UInt8]) -> [UInt8]) throws -> [UInt8] {
        try MovieFile.boxes(in: bytes, 0 ..< bytes.count).flatMap { part -> [UInt8] in
            guard part.type == path[0] else { return Array(bytes[part.range]) }
            let payload = Array(bytes[part.payload])
            return box(part.type, path.count == 1 ? change(payload) : try edit(payload, Array(path.dropFirst()), change))
        }
    }

    /// Writes the marks into the movie at `url`, whose movie box is behind the media.
    static func add(to url: URL) throws {
        var bytes = [UInt8](try Data(contentsOf: url))
        let top = try MovieFile.boxes(in: bytes, 0 ..< bytes.count)
        try #require(top.last { $0.type == "moov" }!.range.lowerBound > top.first { $0.type == "mdat" }!.range.lowerBound)
        // A place of a phone, a list of a shop, and a packet of XMP.
        let place = box("\u{A9}xyz", [0, UInt8(mark.count), 0x15, 0xC7] + mark)
        let details = box("udta", place + box("loci", [0, 0, 0, 0] + mark) + box("CNTH", mark)) + box("uuid", [UInt8](repeating: 7, count: 16) + mark)
            + box("free", mark)
        for path in [["moov"], ["moov", "trak"], ["moov", "trak", "mdia"], ["moov", "trak", "mdia", "minf"]] {
            bytes = try edit(bytes, path) { $0 + (path.count < 3 ? details : box("free", mark)) }
        }
        for path in [["moov", "mvhd"], ["moov", "trak", "tkhd"], ["moov", "trak", "mdia", "mdhd"]] {
            bytes = try edit(bytes, path) { payload in
                let dates = number(date) + number(date)
                return payload[0] == 1 ? Array(payload[..<4]) + [0, 0, 0, 0] + dates[..<4] + [0, 0, 0, 0] + dates[4...] + payload[20...]
                    : Array(payload[..<4]) + dates + payload[12...]
            }
        }
        bytes = try markPicture(bytes)
        // Outside the movie box, and media that no track names.
        bytes += box("uuid", [UInt8](repeating: 9, count: 16) + mark) + box("free", mark) + box("mdat", strayMark) + box("GPS ", mark)
        try Data(bytes).write(to: url)
    }

    /// Puts a note into the first picture: its chunk is copied to the end with the note in front.
    private static func markPicture(_ bytes: [UInt8]) throws -> [UInt8] {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(bytes).write(to: url)
        let movie = try MovieFile(contentsOf: url)
        let track = try #require(movie.tracks.firstIndex { $0.handler == "vide" })
        let isHEVC = movie.tracks[track].formats.first?.hasPrefix("h") == true
        var note: [UInt8] = (isHEVC ? [0x4E, 0x01] : [0x06]) + [5, UInt8(16 + mark.count)]
        note += [UInt8](repeating: 0xAB, count: 16) + mark + [0x80]
        note = number(UInt32(note.count)) + note

        var result = bytes, index = -1, chunk: [UInt8] = [], samples = 0, length = 0
        result = try edit(result, ["moov", "trak"]) { trak in
            index += 1
            guard index == track else { return trak }
            _ = try? edit(trak, ["mdia", "minf", "stbl", "stsc"]) { samples = Int(MovieFile.uint32($0, 12) ?? 0); return $0 }
            let changed = try? edit(trak, ["mdia", "minf", "stbl", "stsz"]) { payload in
                guard MovieFile.uint32(payload, 4) == 0, let first = MovieFile.uint32(payload, 12) else { return payload }
                length = (0 ..< samples).reduce(0) { $0 + Int(MovieFile.uint32(payload, 12 + $1 * 4) ?? 0) }
                return Array(payload[..<12]) + number(first + UInt32(note.count)) + payload[16...]
            }
            return (try? edit(changed ?? trak, ["mdia", "minf", "stbl", "stco"]) { payload in
                guard let offset = MovieFile.uint32(payload, 8) else { return payload }
                chunk = Array(bytes[Int(offset) ..< Int(offset) + length])
                return Array(payload[..<8]) + number(UInt32(bytes.count + 8)) + payload[12...]
            }) ?? trak
        }
        try #require(!chunk.isEmpty && result.count == bytes.count)
        return result + box("mdat", note + chunk)
    }

    /// Whether one of the marks is somewhere in the file.
    static func isMarked(_ url: URL) throws -> Bool {
        let bytes = try Data(contentsOf: url)
        return [mark, strayMark].contains { bytes.range(of: Data($0[..<6])) != nil }
    }
}

@Suite("Remove metadata from videos")
struct MovieCleanerTests {
    /// How a video is prepared.
    enum Way: CaseIterable {
        case original, small, trimmedOriginal, trimmedSmall
        /// The quality.
        var quality: PhotoQuality { self == .original || self == .trimmedOriginal ? .original : .small }
        /// The part.
        var range: VideoRange? { self == .original || self == .small ? nil : .init(start: 1.1, end: 2.6) }
    }

    /// The decoded pictures or the packets of sound of a movie.
    private func samples(_ kind: AVMediaType, of url: URL) async throws -> [Data] {
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: kind).first)
        let reader = try AVAssetReader(asset: asset)
        let settings: [String: Any]? = kind == .video ? [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA] : nil
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        reader.add(output)
        #expect(reader.startReading())
        var result: [Data] = []
        while let sample = output.copyNextSampleBuffer() {
            if let picture = sample.imageBuffer {
                CVPixelBufferLockBaseAddress(picture, .readOnly)
                defer { CVPixelBufferUnlockBaseAddress(picture, .readOnly) }
                let length = CVPixelBufferGetBytesPerRow(picture) * CVPixelBufferGetHeight(picture)
                result.append(Data(bytes: CVPixelBufferGetBaseAddress(picture)!, count: length))
            } else if let block = sample.dataBuffer {
                result.append(try block.dataBytes())
            }
        }
        #expect(reader.status == .completed)
        return result
    }

    /// Expects a movie with nothing but what is played.
    private func expectClean(_ url: URL) async throws {
        #expect(try !MarkedMovie.isMarked(url))
        #expect(try MovieCleaner.isClean(url))
        let movie = try MovieFile(contentsOf: url)
        #expect(movie.topLevel.map(\.type) == ["ftyp", "mdat", "moov"])
        #expect(movie.metadata.isEmpty && movie.tracks.allSatisfy(\.metadata.isEmpty))
        #expect(movie.tracks.map(\.handler).allSatisfy { ["vide", "soun", "sbtl", "text"].contains($0) })
        for header in [movie.movieHeader] + movie.tracks.flatMap({ [$0.header, $0.mediaHeader] }) {
            #expect(MovieMetadata.dates(header, in: movie.movie) == [0, 0])
        }
        let asset = AVURLAsset(url: url)
        let (metadata, date) = try await asset.load(.metadata, .creationDate)
        #expect(metadata.isEmpty && date == nil)
    }

    @Test("Date, place, camera and every other mark are gone, whichever way it is prepared", arguments: ["clip.mov", "clip.mp4"], Way.allCases)
    func removed(name: String, way: Way) async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        let preparer = VideoPreparer(directory: folder.url.appendingPathComponent("work"))
        var options = VideoPreparerTests.large
        options.rotation = 90
        options.hasTimedMetadata = name.hasSuffix("mov")
        let file = try await folder.sample(name, options)
        try MarkedMovie.add(to: file)
        let before = try Data(contentsOf: file)
        #expect(try MarkedMovie.isMarked(file) && !MovieCleaner.isClean(file))
        let source = try await preparer.importVideo(from: file, name: name)
        let request = VideoPreparationRequest(source: source, range: way.range, quality: way.quality, removesMetadata: true)
        let result = try await preparer.prepare(request) { _ in }

        try await expectClean(result.url)
        #expect(result.url != source.url && result.name == name)
        #expect(result.facts.size == (try Data(contentsOf: result.url)).count)
        #expect(result.facts.hasAudio && result.facts.hasCaptions)
        #expect(result.facts.geometry == PhotoGeometry(pixelWidth: way.quality == .small ? 720 : 1080, pixelHeight: way.quality == .small ? 1280 : 1920))
        #expect(abs((result.facts.duration ?? 0) - (way.range?.duration ?? 3)) < 0.05)
        let captions = try await VideoPreparerTests().captions(in: result.url)
        #expect(captions.map(\.text) == ["The bridge", "The lake"])
        for (caption, expected) in zip(captions, way.range == nil ? [(0.5, 1.5), (2, 2.8)] : [(0, 0.4), (0.9, 1.5)]) {
            #expect(abs(caption.start - expected.0) < 0.01 && abs(caption.end - expected.1) < 0.01)
        }
        // The source and the working copy stay as they are, and no work file stays.
        #expect(try Data(contentsOf: file) == before && Data(contentsOf: source.url) == before)
        #expect(try FileManager.default.contentsOfDirectory(atPath: source.url.deletingLastPathComponent().path).count == 2)
    }

    @Test("With the switch off, Original is the same file")
    func kept() async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        let preparer = VideoPreparer(directory: folder.url.appendingPathComponent("work"))
        let file = try await folder.sample("clip.mov", VideoPreparerTests.large)
        try MarkedMovie.add(to: file)
        let source = try await preparer.importVideo(from: file, name: "clip.mov")
        let result = try await preparer.prepare(.init(source: source, quality: .original)) { _ in }
        #expect(try Data(contentsOf: result.url) == Data(contentsOf: file))
        #expect(try MarkedMovie.isMarked(result.url))
    }

    @Test("Original keeps every picture, every packet of sound and their times", arguments: [false, true])
    func sameMedia(usesHEVC: Bool) async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        let file = try await folder.sample("clip.mov", .init(duration: 1.5, hasTimedMetadata: true, usesHEVC: usesHEVC))
        try MarkedMovie.add(to: file)
        let copy = folder.url.appendingPathComponent("copy.mov")
        try MovieCleaner.clean(file, to: copy)
        try await expectClean(copy)
        for kind in [AVMediaType.video, .audio] {
            let (old, new) = (try await samples(kind, of: file), try await samples(kind, of: copy))
            #expect(!old.isEmpty && (kind == .video ? old == new : Data(old.joined()) == Data(new.joined())), "\(kind.rawValue)")
        }
        let (old, new) = (AVURLAsset(url: file), AVURLAsset(url: copy))
        #expect(try await old.load(.duration) == new.load(.duration))
        for kind in [AVMediaType.video, .audio] {
            let (first, second) = (try await old.loadTracks(withMediaType: kind)[0], try await new.loadTracks(withMediaType: kind)[0])
            #expect(try await first.load(.timeRange) == second.load(.timeRange))
            #expect(try await first.load(.preferredTransform) == second.load(.preferredTransform))
        }
    }

    @Test("A clip that is small already is copied without its details, not compressed")
    func smallAlready() async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        let preparer = VideoPreparer(directory: folder.url.appendingPathComponent("work"))
        let file = try await folder.sample("clip.mov", .init(duration: 2, captureDate: Date(timeIntervalSince1970: 1_717_230_030), bitRate: 300_000))
        let source = try await preparer.importVideo(from: file, name: "clip.mov")
        let result = try await preparer.prepare(.init(source: source, quality: .small, removesMetadata: true)) { _ in }
        #expect(result.url != source.url && result.facts.size <= source.facts.size)
        try await expectClean(result.url)
        #expect(Data(try await samples(.audio, of: result.url).joined()) == Data(try await samples(.audio, of: file).joined()))
    }

    @Test("A movie with a part nobody knows is compressed again at Original instead of copied")
    func unknownPart() async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        let preparer = VideoPreparer(directory: folder.url.appendingPathComponent("work"))
        let file = try await folder.sample("clip.mov", .init(duration: 1))
        let marked = try MarkedMovie.edit([UInt8](try Data(contentsOf: file)), ["moov", "trak", "mdia", "minf", "stbl", "stsd"]) { payload in
            let entry = Array(payload[8...])
            guard String(decoding: entry[4 ..< 8], as: UTF8.self) == "mp4a" else { return payload }
            return Array(payload[..<8]) + MarkedMovie.box("mp4a", Array(entry[8...]) + MarkedMovie.box("abcd", MarkedMovie.mark))
        }
        try Data(marked).write(to: file)
        #expect(throws: MovieCleaner.NeedsEncoding.self) { try MovieCleaner.clean(file, to: folder.url.appendingPathComponent("copy.mov")) }
        let source = try await preparer.importVideo(from: file, name: "clip.mov")
        let result = try await preparer.prepare(.init(source: source, quality: .original, removesMetadata: true)) { _ in }
        try await expectClean(result.url)
        #expect(result.facts.geometry == source.facts.geometry && result.facts.hasAudio)
    }

    @Test("Anything left in a file is found")
    func leftovers() async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        let file = try await folder.sample("clip.mov", .init(duration: 1))
        let copy = folder.url.appendingPathComponent("copy.mov")
        try MovieCleaner.clean(file, to: copy)
        let clean = [UInt8](try Data(contentsOf: copy))
        #expect(try MovieCleaner.isClean(copy))
        let mark = MarkedMovie.mark
        let changes: [([UInt8]) throws -> [UInt8]] = [
            { $0 + MarkedMovie.box("free", mark) },
            { try MarkedMovie.edit($0, ["moov"]) { $0 + MarkedMovie.box("udta", mark) } },
            { try MarkedMovie.edit($0, ["moov", "trak"]) { $0 + MarkedMovie.box("abcd", mark) } },
            { try MarkedMovie.edit($0, ["moov", "mvhd"]) { $0[..<4] + [1, 2, 3, 4] + $0[8...] } },
            { try MarkedMovie.edit($0, ["moov", "trak", "mdia", "mdhd"]) { $0[..<8] + [1, 2, 3, 4] + $0[12...] } },
            { try MarkedMovie.edit($0, ["moov", "trak", "mdia", "hdlr"]) { $0.dropLast() + mark + [0] } },
        ]
        for (index, change) in changes.enumerated() {
            try Data(try change(clean)).write(to: copy)
            #expect(try !MovieCleaner.isClean(copy), "change \(index)")
        }
    }

    /// Random numbers that are the same for the same seed (SplitMix64).
    private struct SeededNumbers: RandomNumberGenerator {
        /// The state.
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var value = state
            value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
            value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
            return value ^ (value >> 31)
        }
    }

    /// The boxes around a byte of the source, from the outside in: where a mark came from, or what
    /// was damaged.
    private func path(to offset: Int, in bytes: [UInt8]) -> String {
        var names: [String] = [], range = 0 ..< bytes.count
        while let box = try? MovieFile.boxes(in: bytes, range).first(where: { $0.range.contains(offset) }) {
            names.append(box.type)
            guard ["moov", "trak", "mdia", "minf", "stbl", "udta"].contains(box.type) else { break }
            range = box.payload
        }
        return names.joined(separator: "/")
    }

    /// The rounds of the damage test. `MAGHOP_ROUNDS` ("0-50000") chooses others.
    static let rounds: Range<Int> = {
        let limits = (ProcessInfo.processInfo.environment["MAGHOP_ROUNDS"] ?? "").split(separator: "-").compactMap { Int($0) }
        return limits.count == 2 && limits[0] < limits[1] ? limits[0] ..< limits[1] : 0 ..< 400
    }()

    @Test("A damaged movie throws and never crashes")
    func damaged() async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        let file = try await folder.sample("clip.mov", .init(duration: 0.5, captions: [.init("Hi", start: 0, end: 0.5)]))
        try MarkedMovie.add(to: file)
        let bytes = [UInt8](try Data(contentsOf: file))
        let movie = try MovieFile(contentsOf: file)
        let workers = ProcessInfo.processInfo.activeProcessorCount
        let copied = try await withThrowingTaskGroup(of: Int.self) { group in
            for worker in 0 ..< workers {
                group.addTask {
                    let damaged = folder.url.appendingPathComponent("damaged\(worker).mov"), copy = folder.url.appendingPathComponent("copy\(worker).mov")
                    var copied = 0
                    // The number of the round is its seed.
                    for round in Self.rounds where round % workers == worker {
                        var random = SeededNumbers(state: UInt64(round))
                        var changed = bytes, places: [Int] = []
                        for _ in 0 ... round % 4 {
                            let place = Int.random(in: movie.movieOffset ..< movie.movieOffset + movie.movie.count, using: &random)
                            changed[place] = .random(in: 0 ... 255, using: &random)
                            places.append(place)
                        }
                        try Data(changed).write(to: damaged)
                        try? FileManager.default.removeItem(at: copy)
                        guard (try? MovieCleaner.clean(damaged, to: copy)) != nil, (try? MovieCleaner.isClean(copy)) == true else { continue }
                        copied += 1
                        let result = try Data(contentsOf: copy)
                        // The mark of bytes no track names is not looked for: a damaged table may point there.
                        guard let mark = result.range(of: Data(MarkedMovie.mark[..<6])) else { continue }
                        let around = result[max(0, mark.lowerBound - 12) ..< mark.upperBound]
                        let origin = Data(changed).range(of: around).map { path(to: $0.upperBound - 1, in: bytes) + " @\($0.upperBound)" } ?? "?"
                        let damage = places.map { "\(path(to: $0, in: bytes)) @\($0): \(bytes[$0])->\(changed[$0])" }.joined(separator: ", ")
                        Issue.record("round \(round): the mark of \(origin) is in \(path(to: mark.lowerBound, in: [UInt8](result))); damaged: \(damage)")
                    }
                    return copied
                }
            }
            return try await group.reduce(0, +)
        }
        print("DAMAGED: \(copied) of \(Self.rounds.count) could be copied")
        #expect(copied > 0)
    }

    /// Points the first chunk of the first track of a kind to `offset`.
    private func moved(_ bytes: [UInt8], _ kind: String, to offset: Int) throws -> [UInt8] {
        try CameraVideo.editTracks(bytes) { handler, index, trak in
            guard handler == kind, index == 0 else { return trak }
            return try MarkedMovie.edit(trak, ["mdia", "minf", "stbl", "stco"]) { Array($0[..<8]) + MarkedMovie.number(UInt32(offset)) + $0[12...] }
        }
    }

    @Test("Metadata that a table passes off as media is not copied, by any way", arguments: ["vide", "soun", "sbtl"], Way.allCases)
    func disguised(kind: String, way: Way) async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        var options = VideoPreparerTests.large
        options.captions = [.init(String(repeating: "Hello ", count: 60), start: 0, end: 3)]
        let file = try await folder.sample("clip.mov", options)
        try MarkedMovie.add(to: file)
        let bytes = [UInt8](try Data(contentsOf: file)), mark = Data(MarkedMovie.mark)
        let movie = try MovieFile(contentsOf: file)
        // Into the movie box, and into the notes of a picture, which are media of another track.
        let boxed = movie.movieOffset + (try #require(Data(movie.movie).range(of: mark))).lowerBound
        let note = try #require(Data(bytes).range(of: mark, in: (movie.topLevel.last { $0.type == "moov" }!.range.upperBound) ..< bytes.count)).lowerBound
        for place in kind == "vide" ? [boxed] : [boxed, note] {
            let changed = folder.url.appendingPathComponent("changed.mov"), copy = folder.url.appendingPathComponent("copy.mov")
            try Data(try moved(bytes, kind, to: place)).write(to: changed)
            #expect(throws: MovieCleaner.NeedsEncoding.self) { try MovieCleaner.clean(changed, to: copy) }
            // It may be refused, or prepared without the mark.
            let preparer = VideoPreparer(directory: folder.url.appendingPathComponent("work"))
            guard let source = try? await preparer.importVideo(from: changed, name: "clip.mov") else { continue }
            let request = VideoPreparationRequest(source: source, range: way.range, quality: way.quality, removesMetadata: true)
            if kind == "sbtl" {
                await #expect(throws: VideoPreparationError.metadataNotRemoved) { _ = try await preparer.prepare(request) { _ in } }
            } else if let result = try? await preparer.prepare(request, progress: { _ in }) {
                #expect(try !MarkedMovie.isMarked(result.url))
            }
        }
    }

    // MARK: Notes in pictures

    @Test("Notes leave a picture, captions and HDR values stay")
    func notes() {
        let picture: [UInt8] = [0x65, 1, 2, 3]
        let own: [UInt8] = [5, 20] + [UInt8](repeating: 1, count: 20)
        let captions: [UInt8] = [4, 6, 0xB5, 0x00, 0x31, 0x47, 0x41, 0x39]
        let maker: [UInt8] = [4, 4, 0xB5, 0x12, 0x34, 9]
        let light: [UInt8] = [144, 4, 0, 1, 0, 2]
        /// A sample of units with 4 bytes of length.
        func sample(_ units: [[UInt8]]) -> Data { Data(units.flatMap { MarkedMovie.number(UInt32($0.count)) + $0 }) }
        let notes = PictureNotes(isHEVC: false, lengthSize: 4)
        #expect(notes.sample(sample([[6] + own + [0x80], picture])) == sample([picture]))
        #expect(notes.sample(sample([[6] + maker + own + captions + light + [0x80], picture])) == sample([[6] + captions + light + [0x80], picture]))
        let untouched = sample([[9, 0x10], [6] + captions + [0x80], picture])
        #expect(notes.sample(untouched) == untouched)
        // Units of a maker, filler that says nothing stays, and damaged lengths are refused.
        #expect(notes.sample(sample([[24, 1], [0, 1], [28, 1], picture])) == sample([[28, 1], picture]))
        #expect(notes.sample(sample([picture]) + [0, 0, 0, 9, 1]) == nil)
        #expect(notes.sample(sample([picture]) + [0]) == nil)
        // Zeros get their 3 again.
        let zeros: [UInt8] = [6, 144, 5, 0, 0, 3, 0, 1, 2]
        #expect(notes.sample(sample([zeros + own + [0x80], picture])) == sample([zeros + [0x80], picture]))
        let hevc = PictureNotes(isHEVC: true, lengthSize: 4)
        #expect(hevc.sample(sample([[0x4E, 1] + own + light + [0x80], [0x26, 1, 7], [0x60, 1, 7], [0x7C, 1, 7]]))
            == sample([[0x4E, 1] + light + [0x80], [0x26, 1, 7], [0x7C, 1, 7]]))
    }
}
