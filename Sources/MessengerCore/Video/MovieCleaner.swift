// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// Writes a copy of a movie without date, location, camera details or any other metadata
/// (Settings → Privacy → Remove metadata). Picture, sound and captions are copied as they are, not
/// compressed again.
///
/// Nothing is taken out of the source: the copy is built from the parts that are needed to play
/// it, and from nothing else. So a kind of metadata this code does not know stays behind too:
///
/// - The media of the picture, the sound tracks and the captions is copied sample by sample. Timed
///   metadata, time codes, chapters, preview tracks and bytes that belong to no track are left out.
/// - Every header is written again from its known fields, with empty dates and names.
/// - Notes that a camera or an encoder put into the picture data itself (SEI messages with user
///   data) are left out of the samples.
///
/// The source is untrusted: every length is checked, and what is not understood throws. What a
/// track names as its samples must be media: inside a media box, and not also a part of another
/// track. Otherwise a wrong table could make the metadata of the source pass for picture or sound.
struct MovieCleaner {
    /// Why a movie cannot be copied this way. It may still be possible to compress it again.
    struct NeedsEncoding: Error {}

    /// The file being read.
    private let movie: MovieFile
    /// The parts to copy of each kept track, in the order of the file.
    private let tracks: [TrackPlan]
    /// Every kept chunk, in the order of the file.
    private let chunks: [Chunk]
    /// How many bytes of media the chunks have.
    private let mediaLength: Int

    /// What is copied of one track.
    private struct TrackPlan {
        /// The track.
        var track: MovieFile.Track
        /// The sample descriptions, rebuilt.
        var descriptions: [SampleDescription]
        /// The size of each sample in the source.
        var sizes: [Int]
        /// The sample description of each chunk.
        var chunkDescriptions: [Int]
        /// The boxes of the sample table that stay valid, rebuilt.
        var timing: [UInt8]
        /// The "stsc" box, rebuilt.
        var layout: [UInt8]
    }

    /// One run of samples of one track.
    private struct Chunk {
        /// The index of the track in `tracks`.
        var track: Int
        /// The number of the chunk in its track.
        var number: Int
        /// Where it starts in the source.
        var offset: Int
        /// Its samples.
        var samples: Range<Int>
    }

    // MARK: - Copying

    /// Writes the copy of `source` to `target`, which must not exist.
    ///
    /// - Parameter progress: Told the share done, from 0 to 1.
    /// - Throws: `NeedsEncoding` when the source has parts that cannot be copied without knowing
    ///   what they hold, `CancellationError`, or an error of the system.
    static func clean(_ source: URL, to target: URL, progress: (Double) -> Void = { _ in }) throws {
        do {
            try copy(source, to: target, progress: progress)
        } catch is MovieFile.Failure {
            throw NeedsEncoding()
        }
    }

    /// Writes the copy.
    private static func copy(_ source: URL, to target: URL, progress: (Double) -> Void) throws {
        let cleaner = try MovieCleaner(source)
        guard FileManager.default.createFile(atPath: target.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let output = try FileHandle(forWritingTo: target)
        defer { try? output.close() }
        let head = cleaner.fileType()
        try output.write(contentsOf: head + mediaHeader(0))
        var pending = Data()
        let (offsets, sizes, length) = try cleaner.copyMedia(from: source, startingAt: head.count + 16) { bytes, share in
            pending.append(bytes)
            guard pending.count >= 1 << 20 else { return }
            try output.write(contentsOf: pending)
            pending.removeAll(keepingCapacity: true)
            progress(share)
        }
        try output.write(contentsOf: pending)
        try output.write(contentsOf: cleaner.movieBox(offsets: offsets, sizes: sizes))
        try output.seek(toOffset: UInt64(head.count))
        try output.write(contentsOf: mediaHeader(length))
    }

    /// Whether the file at `url` is a copy as `clean` writes it, with nothing else in it.
    ///
    /// The file is read again from disk. It must have three boxes only, no metadata box, no date,
    /// no track or media beyond what is played, and it must be equal to its own clean copy.
    static func isClean(_ url: URL) throws -> Bool {
        let cleaner: MovieCleaner
        do { cleaner = try MovieCleaner(url) } catch is NeedsEncoding { return false }
        let movie = cleaner.movie, head = cleaner.fileType()
        guard !movie.isTruncated, movie.topLevel.map(\.type) == ["ftyp", "mdat", "moov"],
              movie.metadata.isEmpty, movie.tracks.count == cleaner.tracks.count,
              hasNoDates(movie.movieHeader, in: movie.movie),
              movie.tracks.allSatisfy({ track in
                  track.metadata.isEmpty && hasNoDates(track.header, in: movie.movie) && hasNoDates(track.mediaHeader, in: movie.movie)
              }),
              try MovieFile.bytes(0 ..< movie.topLevel[1].payload.lowerBound, of: url) == head + mediaHeader(cleaner.mediaLength),
              movie.topLevel[1].payload.count == cleaner.mediaLength else { return false }
        let (offsets, sizes, length) = try cleaner.copyMedia(from: url, startingAt: head.count + 16) { _, _ in }
        return length == cleaner.mediaLength && cleaner.movieBox(offsets: offsets, sizes: sizes) == movie.movie
    }

    /// Whether the dates of a header are there and empty.
    private static func hasNoDates(_ header: MovieFile.Box, in bytes: [UInt8]) -> Bool {
        MovieMetadata.dates(header, in: bytes) == [0, 0]
    }

    /// Hands every kept sample to `write` in the order of the file, without the notes in it.
    ///
    /// - Returns: The new offset of each chunk and size of each sample by track, and the length of
    ///   all media.
    private func copyMedia(
        from url: URL, startingAt start: Int, _ write: (Data, Double) throws -> Void
    ) throws -> (offsets: [[Int]], sizes: [[Int]], length: Int) {
        var reader = try SampleReader(url)
        var offsets = tracks.map { [Int](repeating: 0, count: $0.chunkDescriptions.count) }
        var sizes = tracks.map(\.sizes)
        var length = 0, done = 0
        for chunk in chunks {
            try Task.checkCancellation()
            let plan = tracks[chunk.track]
            let filter = plan.descriptions[plan.chunkDescriptions[chunk.number]].filter
            offsets[chunk.track][chunk.number] = start + length
            var position = chunk.offset
            for index in chunk.samples {
                try autoreleasepool {
                    let size = plan.sizes[index]
                    var sample = try reader.bytes(position ..< position + size)
                    position += size
                    done += size
                    if let filter, size > 0 {
                        guard let cleaned = filter.sample(sample), !cleaned.isEmpty else { throw NeedsEncoding() }
                        sample = cleaned
                    }
                    sizes[chunk.track][index] = sample.count
                    length += sample.count
                    try write(sample, Double(done) / Double(max(1, mediaLength)))
                }
            }
        }
        return (offsets, sizes, length)
    }

    /// Reads samples through a window, as most follow each other.
    private struct SampleReader {
        private let handle: FileHandle
        private var window = Data()
        private var start = 0

        /// Opens the file.
        init(_ url: URL) throws { handle = try FileHandle(forReadingFrom: url) }

        /// The bytes of the file in `range`.
        mutating func bytes(_ range: Range<Int>) throws -> Data {
            if range.lowerBound < start || range.upperBound > start + window.count {
                try handle.seek(toOffset: UInt64(range.lowerBound))
                window = try handle.read(upToCount: max(range.count, 1 << 20)) ?? Data()
                start = range.lowerBound
                guard window.count >= range.count else { throw MovieFile.Failure.damaged }
            }
            let first = window.startIndex + range.lowerBound - start
            return window[first ..< first + range.count]
        }
    }

    // MARK: - Choosing

    /// The kinds of tracks with captions.
    static let captionHandlers: Set<String> = ["sbtl", "subt", "clcp", "text"]
    /// The picture formats whose samples are known in full: H.264 and HEVC, also with Dolby Vision.
    private static let pictureFormats: Set<String> = ["avc1", "avc2", "avc3", "avc4", "hvc1", "hev1", "dvh1", "dvhe", "dva1", "dvav"]
    /// The sound formats that are copied. Uncompressed sound counts its samples in other ways.
    private static let soundFormats: Set<String> = ["mp4a", "alac", "ac-3", "ec-3", "apac", "fLaC", "Opus", "samr", "sawb"]
    /// The caption formats.
    private static let captionFormats: Set<String> = ["tx3g", "text", "wvtt", "c608", "c708"]

    /// Reads a movie and decides what to copy of it.
    private init(_ url: URL) throws {
        let movie = try MovieFile(contentsOf: url)
        self.movie = movie
        let bytes = movie.movie
        // A movie in fragments has media this code does not see.
        let children = try MovieFile.boxes(in: bytes, movie.contents)
        guard !movie.isTruncated, !movie.tracks.contains(where: \.refersOutside), !children.contains(where: { $0.type == "mvex" }),
              !movie.topLevel.contains(where: { $0.type == "moof" }), Self.isWhole(movie.movieHeader, in: bytes, short: 100, long: 112),
              movie.tracks.allSatisfy({ track in
                  Self.isWhole(track.header, in: bytes, short: 84, long: 96) && Self.isWhole(track.mediaHeader, in: bytes, short: 24, long: 36)
              }) else { throw NeedsEncoding() }
        let chapters = movie.chapterTracks
        /// Whether a track is on.
        func isOn(_ track: MovieFile.Track) -> Bool {
            bytes[track.header.payload.lowerBound + 3] & 1 == 1
        }
        let candidates = movie.tracks.filter { !chapters.contains($0.id) }
        // Only the picture that is played: another one may be a preview.
        guard let picture = candidates.first(where: { $0.handler == "vide" && isOn($0) }) else { throw NeedsEncoding() }
        let kept = candidates.filter { $0.id == picture.id || $0.handler == "soun" || Self.captionHandlers.contains($0.handler) }
        guard try Self.haveOwnMedia(kept.map(\.id), in: movie) else { throw NeedsEncoding() }

        var plans: [TrackPlan] = [], chunks: [Chunk] = [], length = 0
        for track in kept {
            let (plan, offsets, counts) = try Self.plan(track, in: movie)
            var first = 0
            for (number, (offset, count)) in zip(offsets, counts).enumerated() {
                chunks.append(Chunk(track: plans.count, number: number, offset: offset, samples: first ..< first + count))
                first += count
            }
            length += plan.sizes.reduce(0, +)
            guard length <= movie.size else { throw NeedsEncoding() }
            plans.append(plan)
        }
        tracks = plans
        self.chunks = chunks.sorted { ($0.offset, $0.track, $0.number) < ($1.offset, $1.track, $1.number) }
        mediaLength = length
    }

    /// Whether every sample of the tracks `ids` is media of that track alone: it lies in one media
    /// box, and no other sample of the movie, of any track, has a byte of it.
    ///
    /// Bytes in a media box that no track names cannot be told from samples when a table points
    /// there.
    ///
    /// - Throws: `NeedsEncoding` when the tables of a track cannot be read.
    static func haveOwnMedia(_ ids: [Int32], in movie: MovieFile) throws -> Bool {
        let media = movie.topLevel.filter { $0.type == "mdat" }.map(\.payload)
        var runs: [(range: Range<Int>, isKept: Bool)] = []
        for track in movie.tracks where !track.isEmpty {
            let isKept = ids.contains(track.id), places = try places(of: track, in: movie)
            var first = 0
            for (offset, count) in zip(places.offsets, places.counts) {
                let length = places.sizes[first ..< first + count].reduce(0, +)
                first += count
                guard length > 0 else { continue }
                guard offset <= movie.size, length <= movie.size else { throw NeedsEncoding() }
                let range = offset ..< offset + length
                if isKept, !media.contains(where: { $0.lowerBound <= range.lowerBound && range.upperBound <= $0.upperBound }) { return false }
                runs.append((range, isKept))
            }
        }
        runs.sort { $0.range.lowerBound < $1.range.lowerBound }
        // How far the runs before reach: of any track, and of the kept ones.
        var end = 0, keptEnd = 0
        for run in runs {
            if run.range.lowerBound < (run.isKept ? end : keptEnd) { return false }
            end = max(end, run.range.upperBound)
            if run.isKept { keptEnd = max(keptEnd, run.range.upperBound) }
        }
        return true
    }

    /// Where the samples of a track are.
    private struct Places {
        /// The size of each sample.
        var sizes: [Int]
        /// Where each chunk starts in the file.
        var offsets: [Int]
        /// How many samples each chunk has.
        var counts: [Int]
        /// The sample description of each chunk.
        var descriptions: [Int]
    }

    /// Reads where the samples of a track are from its tables.
    private static func places(of track: MovieFile.Track, in movie: MovieFile) throws -> Places {
        let bytes = movie.movie
        let table = try child("stbl", of: child("minf", of: child("mdia", of: track.box, in: bytes), in: bytes), in: bytes)
        let parts = try MovieFile.boxes(in: bytes, table.payload)
        /// The part of a type.
        func part(_ type: String) -> MovieFile.Box? { parts.first { $0.type == type } }
        guard let sizeBox = part("stsz"), let layoutBox = part("stsc"), let offsetBox = part("stco") ?? part("co64") else { throw NeedsEncoding() }
        // The lengths were checked against the box when the file was read.
        guard let common = MovieFile.uint32(bytes, sizeBox.payload.lowerBound + 4),
              let samples = MovieFile.uint32(bytes, sizeBox.payload.lowerBound + 8), Int(samples) <= movie.size,
              common == 0 || Int(samples) <= movie.size / Int(common) else { throw NeedsEncoding() }
        let sizes = (0 ..< Int(samples)).map { index in
            common != 0 ? Int(common) : Int(MovieFile.uint32(bytes, sizeBox.payload.lowerBound + 12 + index * 4) ?? 0)
        }
        // Checked before the sum, which must not overflow.
        guard sizes.allSatisfy({ $0 <= movie.size }) else { throw NeedsEncoding() }

        let isLong = offsetBox.type == "co64"
        let offsets = (0 ..< count(of: offsetBox, in: bytes)).compactMap { index in
            isLong ? MovieFile.uint64(bytes, offsetBox.payload.lowerBound + 8 + index * 8).flatMap { Int(exactly: $0) }
                : MovieFile.uint32(bytes, offsetBox.payload.lowerBound + 8 + index * 4).map(Int.init)
        }
        var counts: [Int] = [], used: [Int] = [], remaining = sizes.count
        let runs = (0 ..< count(of: layoutBox, in: bytes)).map { index in
            (0 ..< 3).map { Int(MovieFile.uint32(bytes, layoutBox.payload.lowerBound + 8 + index * 12 + $0 * 4) ?? 0) }
        }
        for (index, run) in runs.enumerated() {
            let end = index + 1 < runs.count ? runs[index + 1][0] : offsets.count + 1
            guard run[0] == counts.count + 1, end > run[0], end <= offsets.count + 1, track.formats.indices.contains(run[2] - 1) else {
                throw NeedsEncoding()
            }
            for _ in run[0] ..< end {
                guard run[1] <= remaining else { throw NeedsEncoding() }
                counts.append(run[1])
                used.append(run[2] - 1)
                remaining -= run[1]
            }
        }
        guard remaining == 0, counts.count == offsets.count else { throw NeedsEncoding() }
        return Places(sizes: sizes, offsets: offsets, counts: counts, descriptions: used)
    }

    /// What to copy of a track, with the source offset and the number of samples of each chunk.
    private static func plan(_ track: MovieFile.Track, in movie: MovieFile) throws -> (TrackPlan, offsets: [Int], counts: [Int]) {
        let bytes = movie.movie
        let table = try child("stbl", of: child("minf", of: child("mdia", of: track.box, in: bytes), in: bytes), in: bytes)
        let parts = try MovieFile.boxes(in: bytes, table.payload)
        /// The part of a type.
        func part(_ type: String) -> MovieFile.Box? { parts.first { $0.type == type } }
        guard let formats = part("stsd"), let layoutBox = part("stsc") else { throw NeedsEncoding() }

        let descriptions = try MovieFile.boxes(in: bytes, formats.payload.dropping(8)).map {
            try description($0, in: bytes, handler: track.handler, isQuickTime: movie.container == .quickTime)
        }
        guard !descriptions.isEmpty else { throw NeedsEncoding() }
        let places = try places(of: track, in: movie)
        var timing: [UInt8] = []
        for type in ["stts", "ctts", "cslg", "stss", "stps", "sdtp"] {
            guard let box = part(type) else { continue }
            timing += try timingBox(box, in: bytes, samples: places.sizes.count)
        }
        timing += preRoll(parts, in: bytes)
        let layout = boxed("stsc", listed(layoutBox, in: bytes, entry: 12))
        let plan = TrackPlan(
            track: track, descriptions: descriptions, sizes: places.sizes, chunkDescriptions: places.descriptions, timing: timing, layout: layout
        )
        return (plan, places.offsets, places.counts)
    }

    /// The first box of a type inside another one.
    private static func child(_ type: String, of box: MovieFile.Box, in bytes: [UInt8]) throws -> MovieFile.Box {
        guard let found = try MovieFile.boxes(in: bytes, box.payload).first(where: { $0.type == type }) else { throw NeedsEncoding() }
        return found
    }

    /// The number of entries a list box announces, at most as many as `MovieFile` found room for.
    private static func count(of box: MovieFile.Box, in bytes: [UInt8]) -> Int {
        Int(MovieFile.uint32(bytes, box.payload.lowerBound + 4) ?? 0)
    }

    // MARK: - Sample tables

    /// The payload of a list box with exactly the entries it announces.
    private static func listed(_ box: MovieFile.Box, in bytes: [UInt8], entry: Int) -> [UInt8] {
        let count = min(count(of: box, in: bytes), max(0, box.payload.count - 8) / entry)
        let start = box.payload.lowerBound
        return [bytes[start], 0, 0, 0] + bigEndian(UInt32(count)) + bytes[start + 8 ..< start + 8 + count * entry]
    }

    /// A box with the times or the kinds of the samples, without anything after its entries.
    private static func timingBox(_ box: MovieFile.Box, in bytes: [UInt8], samples: Int) throws -> [UInt8] {
        let payload = box.payload
        switch box.type {
        case "stts", "ctts", "stss", "stps":
            guard payload.count >= 8 else { throw NeedsEncoding() }
            return boxed(box.type, listed(box, in: bytes, entry: box.type == "stts" || box.type == "ctts" ? 8 : 4))
        case "sdtp":
            // One byte for each sample.
            guard payload.count >= 4 + samples else { return [] }
            return boxed("sdtp", [0, 0, 0, 0] + bytes[payload.lowerBound + 4 ..< payload.lowerBound + 4 + samples])
        default:
            // Five times, with 32 or 64 bits.
            guard payload.count >= 4 else { return [] }
            let length = bytes[payload.lowerBound] == 1 ? 44 : 24
            guard payload.count == length else { return [] }
            return boxed(box.type, [bytes[payload.lowerBound], 0, 0, 0] + bytes[payload.dropping(4)])
        }
    }

    /// How many packets of sound a player decodes before the first one it plays: the sample groups
    /// "roll" and "prol". Other groups are left out, and so are these when their length is not
    /// what they announce.
    private static func preRoll(_ parts: [MovieFile.Box], in bytes: [UInt8]) -> [UInt8] {
        var result: [UInt8] = []
        for kind in ["roll", "prol"] {
            let boxes = parts.filter { ["sgpd", "sbgp"].contains($0.type) && MovieFile.text(bytes, $0.payload.lowerBound + 4) == kind }
            guard boxes.count == 2, let groups = boxes.first(where: { $0.type == "sgpd" }), let map = boxes.first(where: { $0.type == "sbgp" }),
                  groups.payload.count >= 16, bytes[groups.payload.lowerBound] == 1, map.payload.count >= 12, bytes[map.payload.lowerBound] == 0,
                  MovieFile.uint32(bytes, groups.payload.lowerBound + 8) == 2,
                  let descriptions = MovieFile.uint32(bytes, groups.payload.lowerBound + 12), groups.payload.count == 16 + Int(descriptions) * 2,
                  let runs = MovieFile.uint32(bytes, map.payload.lowerBound + 8), map.payload.count == 12 + Int(runs) * 8 else { continue }
            result += boxed("sgpd", Array(bytes[groups.payload])) + boxed("sbgp", Array(bytes[map.payload]))
        }
        return result
    }

    // MARK: - Sample descriptions

    /// How the samples of a chunk are stored.
    private struct SampleDescription {
        /// The box, rebuilt.
        var box: [UInt8]
        /// Takes the notes out of a picture; nil for sound and captions.
        var filter: PictureNotes?
    }

    /// What a picture needs to be shown: the setup of the decoder, the shape of the pixels, the
    /// color and brightness, and for spatial video how the two views belong together.
    private static let pictureParts: Set<String> = [
        "avcC", "hvcC", "lhvC", "dvcC", "dvvC", "dvwC", "hvcE", "colr", "pasp", "clap", "fiel", "gama", "chrm", "btrt", "mdcv", "clli",
        "cclv", "amve", "vexu", "hfov",
    ]
    /// What a sound needs to be played.
    private static let soundParts: Set<String> = [
        "esds", "chan", "chnl", "alac", "dac3", "dec3", "dapa", "dfLa", "dOps", "damr", "btrt", "srat", "wave",
    ]
    /// The parts of a "wave" box, which QuickTime puts around some of them.
    private static let waveParts: Set<String> = ["frma", "mp4a", "enda", "esds", "alac", "dac3", "dec3"]
    /// The largest of these parts.
    private static let maximumPart = 256 << 10

    /// A sample description from its known fields: without the name of the encoder and its maker,
    /// and without parts of another kind.
    private static func description(
        _ box: MovieFile.Box, in bytes: [UInt8], handler: String, isQuickTime: Bool
    ) throws -> SampleDescription {
        if captionHandlers.contains(handler) {
            guard captionFormats.contains(box.type), box.payload.count >= 8, box.payload.count <= maximumPart else { throw NeedsEncoding() }
            return SampleDescription(box: boxed(box.type, [0, 0, 0, 0, 0, 0, 0, 1] + bytes[box.payload.dropping(8)]))
        }
        let isPicture = handler == "vide"
        guard (isPicture ? pictureFormats : soundFormats).contains(box.type) else { throw NeedsEncoding() }
        var length = isPicture ? 78 : 28
        guard box.payload.count >= length else { throw NeedsEncoding() }
        var fields = Array(bytes[box.payload.lowerBound ..< box.payload.lowerBound + length])
        fields.replaceSubrange(0 ..< 8, with: [0, 0, 0, 0, 0, 0, 0, 1])
        if isPicture {
            // Version, revision and maker, then the name of the encoder.
            for index in Array(8 ..< 16) + Array(42 ..< 74) { fields[index] = 0 }
        } else {
            for index in 10 ..< 16 { fields[index] = 0 }
            // QuickTime has longer descriptions for sound.
            let longer = isQuickTime ? [1: 16, 2: 36][Int(fields[8]) << 8 | Int(fields[9])] ?? 0 : 0
            guard box.payload.count >= length + longer else { throw NeedsEncoding() }
            fields += bytes[box.payload.lowerBound + length ..< box.payload.lowerBound + length + longer]
            length += longer
        }
        var filter: PictureNotes?
        for part in try MovieFile.boxes(in: bytes, box.payload.dropping(length)) {
            guard part.range.count <= maximumPart else { throw NeedsEncoding() }
            let payload = Array(bytes[part.payload])
            switch part.type {
            case "avcC" where isPicture:
                guard payload.count >= 7 else { throw NeedsEncoding() }
                filter = PictureNotes(isHEVC: false, lengthSize: Int(payload[4] & 3) + 1)
                fields += boxed(part.type, payload)
            case "hvcC" where isPicture:
                guard payload.count >= 23 else { throw NeedsEncoding() }
                let notes = PictureNotes(isHEVC: true, lengthSize: Int(payload[21] & 3) + 1)
                guard let setup = notes.decoderSetup(payload) else { throw NeedsEncoding() }
                filter = notes
                fields += boxed(part.type, setup)
            case "wave" where !isPicture:
                fields += boxed("wave", try wave(part, in: bytes))
            case let type where (isPicture ? pictureParts : soundParts).contains(type):
                fields += boxed(type, payload)
            default:
                // Not needed for the picture, which is decoded once more afterwards. A sound is not.
                guard isPicture else { throw NeedsEncoding() }
            }
        }
        if isPicture, filter == nil { throw NeedsEncoding() }
        return SampleDescription(box: boxed(box.type, fields), filter: filter)
    }

    /// The known parts of a "wave" box, with the empty one that ends it.
    private static func wave(_ box: MovieFile.Box, in bytes: [UInt8]) throws -> [UInt8] {
        let end: [UInt8] = [0, 0, 0, 8, 0, 0, 0, 0]
        var range = box.payload
        if bytes[range].suffix(8) == end[...] { range = range.lowerBound ..< range.upperBound - 8 }
        let parts = try MovieFile.boxes(in: bytes, range)
        guard parts.allSatisfy({ waveParts.contains($0.type) }) else { throw NeedsEncoding() }
        return parts.flatMap { boxed($0.type, Array(bytes[$0.payload])) } + end
    }

    // MARK: - Writing

    /// The brands every player knows. Some cameras write one of their own.
    private static let brands: Set<String> = [
        "qt  ", "isom", "iso2", "iso3", "iso4", "iso5", "iso6", "iso7", "iso8", "iso9", "mp41", "mp42", "avc1", "hvc1", "dby1", "M4V ",
        "M4VH", "M4VP", "3gp4", "3gp5", "3gp6", "3g2a",
    ]

    /// The "ftyp" box, with the known brands of the source.
    private func fileType() -> [UInt8] {
        let names = movie.brands
        let fallback = movie.container == .quickTime ? "qt  " : "mp42"
        let major = names.first.flatMap { Self.brands.contains($0) ? $0 : nil } ?? fallback
        var compatible: [String] = []
        for name in names.dropFirst() where Self.brands.contains(name) && !compatible.contains(name) { compatible.append(name) }
        if !compatible.contains(major) { compatible.insert(major, at: 0) }
        return Self.boxed("ftyp", Array(major.utf8) + [0, 0, 0, 0] + compatible.flatMap { Array($0.utf8) })
    }

    /// The header of a media box of `length` bytes, with a 64-bit length.
    private static func mediaHeader(_ length: Int) -> [UInt8] {
        bigEndian(UInt32(1)) + Array("mdat".utf8) + bigEndian(UInt64(length + 16))
    }

    /// The movie box for media at new places.
    private func movieBox(offsets: [[Int]], sizes: [[Int]]) -> [UInt8] {
        let bytes = movie.movie, kept = Set(tracks.map(\.track.id))
        var header = Self.header(movie.movieHeader, in: bytes, short: 100, long: 112)
        // QuickTime keeps the times of a preview, a poster and a selection here.
        let selection = header.count - 28
        for index in selection ..< selection + 24 { header[index] = 0 }
        var result = Self.boxed("mvhd", header)
        for (index, plan) in tracks.enumerated() { result += trackBox(plan, keeping: kept, offsets: offsets[index], sizes: sizes[index]) }
        return Self.boxed("moov", result)
    }

    /// One track box.
    private func trackBox(_ plan: TrackPlan, keeping kept: Set<Int32>, offsets: [Int], sizes: [Int]) -> [UInt8] {
        let bytes = movie.movie, track = plan.track
        /// The boxes inside another one; the source was read with them already.
        func parts(_ box: MovieFile.Box?) -> [MovieFile.Box] { box.flatMap { try? MovieFile.boxes(in: bytes, $0.payload) } ?? [] }
        var result = Self.boxed("tkhd", Self.header(track.header, in: bytes, short: 84, long: 96))
        for box in parts(track.box) {
            switch box.type {
            case "tapt":
                let sizes = parts(box).filter { ["clef", "prof", "enof"].contains($0.type) && $0.payload.count == 12 }
                result += Self.boxed("tapt", sizes.flatMap { Self.boxed($0.type, Array(bytes[$0.payload])) })
            case "edts":
                guard let list = parts(box).first(where: { $0.type == "elst" }), list.payload.count >= 8 else { continue }
                let entry = bytes[list.payload.lowerBound] == 1 ? 20 : 12
                result += Self.boxed("edts", Self.boxed("elst", Self.listed(list, in: bytes, entry: entry)))
            case "tref":
                // Which captions belong to which, and which sound replaces another.
                let references = parts(box).filter { ["folw", "forc", "fall", "subt"].contains($0.type) }.flatMap { reference -> [UInt8] in
                    let ids = MovieFile.trackIDs(reference, in: bytes).filter(kept.contains)
                    return ids.isEmpty ? [] : Self.boxed(reference.type, ids.flatMap { Self.bigEndian($0) })
                }
                if !references.isEmpty { result += Self.boxed("tref", references) }
            default:
                break
            }
        }
        return Self.boxed("trak", result + mediaBox(plan, offsets: offsets, sizes: sizes))
    }

    /// The media box of a track.
    private func mediaBox(_ plan: TrackPlan, offsets: [Int], sizes: [Int]) -> [UInt8] {
        let bytes = movie.movie, isQuickTime = movie.container == .quickTime
        let media = (try? MovieFile.boxes(in: bytes, plan.track.box.payload))?.first { $0.type == "mdia" }
        let parts = media.flatMap { try? MovieFile.boxes(in: bytes, $0.payload) } ?? []
        let information = parts.first { $0.type == "minf" }.flatMap { try? MovieFile.boxes(in: bytes, $0.payload) } ?? []
        /// A handler box, without the maker and the name of the software that QuickTime adds.
        func handler(_ component: String, _ type: String) -> [UInt8] {
            Self.boxed("hdlr", [0, 0, 0, 0] + (isQuickTime ? Array(component.utf8) : [0, 0, 0, 0])
                + type.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) } + [UInt8](repeating: 0, count: 13))
        }
        var result = Self.boxed("mdhd", Self.header(plan.track.mediaHeader, in: bytes, short: 24, long: 36))
        if let language = parts.first(where: { $0.type == "elng" }) {
            let tag = bytes[language.payload].dropFirst(4).prefix { $0 != 0 }
            // "en-US": letters, digits and "-".
            let letters: [ClosedRange<UInt8>] = [0x2D ... 0x2D, 0x30 ... 0x39, 0x41 ... 0x5A, 0x61 ... 0x7A]
            let isTag = tag.allSatisfy { byte in letters.contains { $0.contains(byte) } }
            if isTag, (1 ... 35).contains(tag.count) { result += Self.boxed("elng", [0, 0, 0, 0] + tag + [0]) }
        }
        result += handler("mhlr", plan.track.handler)

        var minf: [UInt8] = []
        for box in information {
            switch (box.type, box.payload.count) {
            case ("vmhd", 12), ("smhd", 8), ("nmhd", 4), ("sthd", 4):
                minf += Self.boxed(box.type, Array(bytes[box.payload]))
            case ("gmhd", _):
                // How a caption is placed.
                let known = ((try? MovieFile.boxes(in: bytes, box.payload)) ?? []).filter {
                    ($0.type == "gmin" && $0.payload.count == 16) || ($0.type == "text" && $0.payload.count == 36)
                }
                minf += Self.boxed("gmhd", known.flatMap { Self.boxed($0.type, Array(bytes[$0.payload])) })
            default:
                break
            }
        }
        if isQuickTime { minf += handler("dhlr", "url ") }
        // The media is in this file.
        minf += Self.boxed("dinf", Self.boxed("dref", [0, 0, 0, 0] + Self.bigEndian(UInt32(1)) + Self.boxed("url ", [0, 0, 0, 1])))

        var table = Self.boxed("stsd", [0, 0, 0, 0] + Self.bigEndian(UInt32(plan.descriptions.count)) + plan.descriptions.flatMap(\.box))
        table += plan.timing + plan.layout
        var sizeList = [UInt8](repeating: 0, count: 8) + Self.bigEndian(UInt32(sizes.count))
        sizeList.reserveCapacity(12 + sizes.count * 4)
        for size in sizes { sizeList += Self.bigEndian(UInt32(clamping: size)) }
        table += Self.boxed("stsz", sizeList)
        let isLong = offsets.contains { $0 > Int(UInt32.max) }
        var offsetList: [UInt8] = [0, 0, 0, 0] + Self.bigEndian(UInt32(offsets.count))
        for offset in offsets { offsetList += isLong ? Self.bigEndian(UInt64(offset)) : Self.bigEndian(UInt32(offset)) }
        table += Self.boxed(isLong ? "co64" : "stco", offsetList)
        return Self.boxed("mdia", result + Self.boxed("minf", minf + Self.boxed("stbl", table)))
    }

    /// Whether a header has all of its fields: `short` bytes, or `long` with 64-bit values.
    private static func isWhole(_ box: MovieFile.Box, in bytes: [UInt8], short: Int, long: Int) -> Bool {
        !box.payload.isEmpty && box.payload.count >= (bytes[box.payload.lowerBound] == 1 ? long : short)
    }

    /// The fields of a movie, track or media header without its dates, `short` bytes long, or `long`
    /// with 64-bit values.
    private static func header(_ box: MovieFile.Box, in bytes: [UInt8], short: Int, long: Int) -> [UInt8] {
        let isLong = bytes[box.payload.lowerBound] == 1
        var result = Array(bytes[box.payload].prefix(isLong ? long : short))
        for index in 4 ..< (isLong ? 20 : 12) { result[index] = 0 }
        return result
    }

    /// A box around a payload.
    private static func boxed(_ type: String, _ payload: [UInt8]) -> [UInt8] {
        bigEndian(UInt32(clamping: payload.count + 8)) + type.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) } + payload
    }

    /// The bytes of a value, the highest first.
    private static func bigEndian(_ value: some FixedWidthInteger) -> [UInt8] {
        withUnsafeBytes(of: value.bigEndian) { Array($0) }
    }
}

extension Range where Bound == Int {
    /// The range without its first `count` numbers; empty when it has fewer.
    fileprivate func dropping(_ count: Int) -> Range<Int> {
        Swift.min(lowerBound + count, upperBound) ..< upperBound
    }
}
