// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// Carries the metadata of a movie over to a shortened or compressed copy of it.
///
/// The system writer stamps the time of the export into the headers, and for MP4 it drops items
/// it does not know. So the boxes with metadata are copied from the source byte for byte, and the
/// dates in the headers are the source's. Nothing is added that the source does not have.
///
/// A shortened copy leaves out what shows or names the parts that were cut away: preview pictures
/// that some cameras and shops embed, and chapter lists.
///
/// With Remove metadata on, nothing is carried over but what belongs to playing the movie: whether
/// a track is on, which tracks are alternatives, and their languages. `MovieCleaner` then writes
/// the file that is sent.
enum MovieMetadata {
    /// Replaces the metadata of the finished movie at `copy` with that of `source`.
    ///
    /// - Parameters:
    ///   - source: The structure of the source.
    ///   - sourceURL: The source.
    ///   - copy: The finished copy, changed in place.
    ///   - trackIndexes: For each track of the copy, in order, the index of its source track.
    ///   - isPart: Whether the copy holds a part of the source only.
    ///   - removes: Whether the metadata and the dates of the source are left out.
    /// - Throws: `VideoCheckFailure` when something cannot be carried over.
    static func transfer(
        from source: MovieFile, at sourceURL: URL, to copy: URL, trackIndexes: [Int], isPart: Bool, removes: Bool = false
    ) throws {
        let written = try MovieFile(contentsOf: copy)
        guard written.tracks.count == trackIndexes.count, trackIndexes.allSatisfy(source.tracks.indices.contains) else {
            throw VideoCheckFailure(check: .trackCount)
        }
        let outside = removes ? [] : try metadataOutsideMovie(of: source, at: sourceURL, isPart: isPart)
        let inside = removes ? [] : source.metadata + trackIndexes.flatMap { source.tracks[$0].metadata }
        guard inside.allSatisfy({ !pointsIntoFile($0, in: source.movie) }) else { throw VideoCheckFailure(check: .metadataOffsets) }
        guard outside.count + inside.reduce(0, { $0 + $1.range.count }) <= MovieFile.Limits.metadata else {
            throw VideoCheckFailure(check: .metadataSize)
        }

        var tracks = zip(written.tracks, trackIndexes).makeIterator()
        var movie: [UInt8] = []
        for box in try MovieFile.boxes(in: written.movie, headerLength(of: written.movie) ..< written.movie.count)
        where movieParts.contains(box.type) {
            if box.type == "trak", let (track, index) = tracks.next() {
                movie += try self.track(track, in: written.movie, from: source.tracks[index], of: source, isPart: isPart, removes: removes)
            } else if box.type == "mvhd" {
                movie += removes ? Array(written.movie[box.range]) : try withDates(of: source.movieHeader, in: source.movie, box, in: written.movie)
            }
        }
        for box in source.metadata where !removes { movie += kept(Array(source.movie[box.range]), isPart: isPart) }
        try replaceMovie(of: written, at: copy, with: boxed("moov", movie) + outside)
    }

    /// Checks the copy as it is on disk against the source: every metadata box and every date must
    /// be there, and no box, track or media beyond what belongs to the copy.
    ///
    /// - Parameters:
    ///   - length: The seconds the copy was made of.
    ///   - removes: Whether the copy must have no metadata instead. Its dates are not looked at:
    ///     `MovieCleaner` empties them.
    /// - Throws: `VideoCheckFailure`, which names the first difference.
    static func check(
        from source: MovieFile, at sourceURL: URL, in copy: URL, trackIndexes: [Int], isPart: Bool, length: Double, removes: Bool = false
    ) throws {
        let written = try MovieFile(contentsOf: copy)
        guard written.tracks.count == trackIndexes.count, trackIndexes.allSatisfy(source.tracks.indices.contains) else {
            throw VideoCheckFailure(check: .trackCount)
        }
        guard try hasOnlyKnownParts(written) else { throw VideoCheckFailure(check: .unknownBox) }
        if isPart, let long = written.tracks.first(where: { !ends($0, in: written.movie, before: length + 0.3) }) {
            throw VideoCheckFailure(check: .mediaAfterEnd, track: long.name)
        }
        if removes {
            guard written.metadata.isEmpty, !written.topLevel.contains(where: { MovieFile.metadataTypes.contains($0.type) }),
                  zip(written.tracks, trackIndexes).allSatisfy({ $0.metadata.isEmpty && $0.handler == source.tracks[$1].handler })
            else { throw VideoCheckFailure(check: .notClean) }
            return
        }
        /// The bytes of the boxes of the copy, one after the other.
        func bytes(_ boxes: [MovieFile.Box]) -> [UInt8] { boxes.flatMap { written.movie[$0.range] } }
        /// What the copy must have of the boxes of the source.
        func wanted(_ boxes: [MovieFile.Box]) -> [UInt8] { boxes.flatMap { kept(Array(source.movie[$0.range]), isPart: isPart) } }
        guard bytes(written.metadata) == wanted(source.metadata),
              dates(written.movieHeader, in: written.movie) == dates(source.movieHeader, in: source.movie)
        else { throw VideoCheckFailure(check: .movieMetadata) }
        guard try metadataOutsideMovie(of: written, at: copy, isPart: false)
            == metadataOutsideMovie(of: source, at: sourceURL, isPart: isPart) else { throw VideoCheckFailure(check: .outerMetadata) }
        for (track, index) in zip(written.tracks, trackIndexes) {
            let original = source.tracks[index]
            guard track.handler == original.handler, bytes(track.metadata) == wanted(original.metadata),
                  dates(track.header, in: written.movie) == dates(original.header, in: source.movie),
                  dates(track.mediaHeader, in: written.movie) == dates(original.mediaHeader, in: source.movie)
            else { throw VideoCheckFailure(check: .trackMetadata, track: original.name) }
        }
    }

    /// The boxes a copy may have next to its metadata.
    private static let fileParts: Set<String> = ["ftyp", "wide", "free", "skip", "mdat", "moov"]
    /// The boxes its movie box may have next to its metadata.
    private static let movieParts: Set<String> = ["mvhd", "trak"]
    /// The boxes its track boxes may have next to their metadata.
    private static let trackParts: Set<String> = ["tkhd", "tapt", "edts", "tref", "mdia"]

    /// Whether a copy has no boxes but the ones above and metadata.
    private static func hasOnlyKnownParts(_ file: MovieFile) throws -> Bool {
        /// Whether every box is one of `parts` or metadata.
        func areKnown(_ boxes: [MovieFile.Box], _ parts: Set<String>) -> Bool {
            boxes.allSatisfy { parts.contains($0.type) || MovieFile.metadataTypes.contains($0.type) }
        }
        let movie = try MovieFile.boxes(in: file.movie, headerLength(of: file.movie) ..< file.movie.count)
        return try areKnown(file.topLevel, fileParts) && areKnown(movie, movieParts)
            && file.tracks.allSatisfy { areKnown(try MovieFile.boxes(in: file.movie, $0.box.payload), trackParts) }
    }

    /// Whether the last sample that a track stores starts before `limit` seconds, whatever its edit
    /// list shows: a longer track would hide media.
    static func ends(_ track: MovieFile.Track, in bytes: [UInt8], before limit: Double) -> Bool {
        let start = track.mediaHeader.payload.lowerBound + (isLong(track.mediaHeader, in: bytes) ? 20 : 12)
        var range = track.box.payload
        for type in ["mdia", "minf", "stbl", "stts"] {
            guard let box = try? MovieFile.boxes(in: bytes, range).first(where: { $0.type == type }) else { return false }
            range = box.payload
        }
        guard let scale = MovieFile.uint32(bytes, start), scale > 0,
              let entries = MovieFile.uint32(bytes, range.lowerBound + 4) else { return false }
        var last = 0.0, total = 0.0
        for index in 0 ..< Int(entries) {
            guard let count = MovieFile.uint32(bytes, range.lowerBound + 8 + index * 8),
                  let duration = MovieFile.uint32(bytes, range.lowerBound + 12 + index * 8) else { return false }
            guard count > 0 else { continue }
            total += Double(count) * Double(duration)
            last = total - Double(duration)
        }
        return last / Double(scale) < limit
    }

    /// The creation and modification dates of a movie, track or media header, as stored.
    static func dates(_ box: MovieFile.Box, in bytes: [UInt8]) -> [UInt64]? {
        let start = box.payload.lowerBound + 4
        if isLong(box, in: bytes) {
            guard box.payload.count >= 20 else { return nil }
            return [MovieFile.uint64(bytes, start), MovieFile.uint64(bytes, start + 8)].compactMap(\.self)
        }
        guard box.payload.count >= 12 else { return nil }
        return [MovieFile.uint32(bytes, start), MovieFile.uint32(bytes, start + 4)].compactMap { $0.map(UInt64.init) }
    }

    // MARK: - Parts

    /// The boxes that hold other boxes with metadata.
    private static let listTypes: Set<String> = ["udta", "meta", "ilst"]
    /// The first bytes of a JPEG and a PNG picture, and the brands of HEIC and AVIF ones.
    private static let pictureStarts = [Data([0xFF, 0xD8, 0xFF]), Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])]
        + ["heic", "heix", "heim", "heis", "mif1", "msf1", "avif", "avis"].map { Data("ftyp\($0)".utf8) }

    /// A metadata box for the copy: as it is, or for a part of the source without the previews
    /// and chapter lists inside it. It is empty when nothing else is left.
    ///
    /// This is the one place that decides which metadata boxes go into a result that keeps them. A
    /// source that is sent unchanged does not pass it.
    static func kept(_ bytes: [UInt8], isPart: Bool, depth: Int = 0) -> [UInt8] {
        guard isPart else { return bytes }
        let start = headerLength(of: bytes), type = MovieFile.text(bytes, 4)
        guard bytes.count >= start, type != "chpl" else { return [] }
        let data = Data(bytes)
        // XMP keeps its previews as base64 text.
        let hasPicture = pictureStarts.contains { data.range(of: $0) != nil } || data.range(of: Data("xmpGImg:image".utf8)) != nil
        guard hasPicture || data.range(of: Data("chpl".utf8)) != nil else { return bytes }
        guard depth < 6, listTypes.contains(type), let (skip, items) = list(in: bytes, from: start) else { return hasPicture ? [] : bytes }
        let rest = items.flatMap { kept(Array(bytes[$0]), isPart: true, depth: depth + 1) }
        return boxed(type, Array(bytes[start ..< start + skip]) + rest)
    }

    /// The items of a list box, and the bytes before the first one: MP4 has a version there. The
    /// types are not read, because QuickTime numbers the items of "ilst".
    private static func list(in bytes: [UInt8], from start: Int) -> (skip: Int, items: [Range<Int>])? {
        for skip in [0, 4] where start + skip <= bytes.count {
            var items: [Range<Int>] = []
            var offset = start + skip
            while let length = MovieFile.uint32(bytes, offset), length >= 8, Int(length) <= bytes.count - offset {
                items.append(offset ..< offset + Int(length))
                offset += Int(length)
            }
            // A list may end with four zero bytes.
            if !items.isEmpty, bytes.count - offset < 8 { return (skip, items) }
        }
        return nil
    }

    // MARK: - Boxes

    /// The metadata some cameras put next to the movie box, as it is in the file.
    private static func metadataOutsideMovie(of file: MovieFile, at url: URL, isPart: Bool) throws -> [UInt8] {
        let boxes = file.topLevel.filter { MovieFile.metadataTypes.contains($0.type) }
        guard boxes.reduce(0, { $0 + $1.range.count }) <= MovieFile.Limits.metadata else { throw VideoCheckFailure(check: .metadataSize) }
        var result: [UInt8] = []
        for box in boxes {
            let bytes = try MovieFile.bytes(box.range, of: url)
            let local = MovieFile.Box(
                type: box.type, range: 0 ..< bytes.count, payload: box.payload.lowerBound - box.range.lowerBound ..< bytes.count
            )
            guard !pointsIntoFile(local, in: bytes) else { throw VideoCheckFailure(check: .metadataOffsets) }
            result += kept(bytes, isPart: isPart)
        }
        return result
    }

    /// Whether a "meta" box finds its items by their place in the file, which changes in a copy.
    private static func pointsIntoFile(_ box: MovieFile.Box, in bytes: [UInt8]) -> Bool {
        guard box.type == "meta" else { return false }
        // MP4 has a version before the first box, QuickTime has none.
        return [0, 4].contains { skip in
            guard box.payload.count >= skip else { return false }
            let children = try? MovieFile.boxes(in: bytes, box.payload.lowerBound + skip ..< box.payload.upperBound)
            return children?.contains { $0.type == "iloc" } ?? false
        }
    }

    /// The length of the header of the box that `bytes` starts with.
    private static func headerLength(of bytes: [UInt8]) -> Int {
        MovieFile.uint32(bytes, 0) == 1 ? 16 : 8
    }

    /// A box around a payload; every payload here is far below 4 GB.
    private static func boxed(_ type: String, _ payload: [UInt8]) -> [UInt8] {
        bigEndian(UInt32(clamping: payload.count + 8)) + Array(type.utf8) + payload
    }

    /// The bytes of a value, the highest first.
    private static func bigEndian(_ value: some FixedWidthInteger) -> [UInt8] {
        withUnsafeBytes(of: value.bigEndian) { Array($0) }
    }

    /// A track of the copy with the metadata, dates, language and role of its source track.
    private static func track(
        _ track: MovieFile.Track, in bytes: [UInt8], from original: MovieFile.Track, of source: MovieFile, isPart: Bool, removes: Bool
    ) throws -> [UInt8] {
        var result: [UInt8] = []
        for box in try MovieFile.boxes(in: bytes, track.box.payload) where trackParts.contains(box.type) {
            switch box.type {
            case "tkhd":
                var header = removes ? Array(bytes[box.range]) : try withDates(of: original.header, in: source.movie, box, in: bytes)
                copyRole(of: original.header, in: source.movie, to: &header)
                result += header
            case "mdia":
                var media: [UInt8] = []
                for part in try MovieFile.boxes(in: bytes, box.payload) {
                    guard part.type == "mdhd" else {
                        media += bytes[part.range]
                        continue
                    }
                    var header = removes ? Array(bytes[part.range]) : try withDates(of: original.mediaHeader, in: source.movie, part, in: bytes)
                    copyLanguage(of: original.mediaHeader, in: source.movie, to: &header)
                    media += header
                }
                result += boxed("mdia", media)
            default:
                result += bytes[box.range]
            }
        }
        for box in original.metadata where !removes { result += kept(Array(source.movie[box.range]), isPart: isPart) }
        return boxed("trak", result)
    }

    /// Whether a header has 64-bit values.
    private static func isLong(_ box: MovieFile.Box, in bytes: [UInt8]) -> Bool {
        !box.payload.isEmpty && bytes[box.payload.lowerBound] == 1
    }

    /// The header `box` of the copy with the dates of the source's header.
    private static func withDates(
        of original: MovieFile.Box, in source: [UInt8], _ box: MovieFile.Box, in bytes: [UInt8]
    ) throws -> [UInt8] {
        guard let dates = dates(original, in: source), self.dates(box, in: bytes) != nil else { throw VideoCheckFailure(check: .dates) }
        let stored: [UInt8]
        if isLong(box, in: bytes) {
            stored = dates.flatMap { bigEndian($0) }
        } else {
            let short = dates.compactMap { UInt32(exactly: $0) }
            guard short.count == dates.count else { throw VideoCheckFailure(check: .dates) }
            stored = short.flatMap { bigEndian($0) }
        }
        var result = Array(bytes[box.range])
        let start = box.payload.lowerBound - box.range.lowerBound + 4
        result.replaceSubrange(start ..< start + stored.count, with: stored)
        return result
    }

    /// Copies whether a track is on, and which tracks are alternatives of each other.
    private static func copyRole(of original: MovieFile.Box, in source: [UInt8], to header: inout [UInt8]) {
        let from = original.payload.lowerBound, to = headerLength(of: header)
        let fromGroup = from + (isLong(original, in: source) ? 46 : 34)
        let toGroup = to + (header.count > to && header[to] == 1 ? 46 : 34)
        guard fromGroup + 2 <= original.payload.upperBound, toGroup + 2 <= header.count else { return }
        header.replaceSubrange(to + 1 ..< to + 4, with: source[from + 1 ..< from + 4])
        header.replaceSubrange(toGroup ..< toGroup + 2, with: source[fromGroup ..< fromGroup + 2])
    }

    /// Copies the language of a media header.
    private static func copyLanguage(of original: MovieFile.Box, in source: [UInt8], to header: inout [UInt8]) {
        let from = original.payload.lowerBound + (isLong(original, in: source) ? 32 : 20)
        let start = headerLength(of: header)
        let to = start + (header.count > start && header[start] == 1 ? 32 : 20)
        guard from + 2 <= original.payload.upperBound, to + 2 <= header.count else { return }
        header.replaceSubrange(to ..< to + 2, with: source[from ..< from + 2])
    }

    /// Writes a new movie box at the end of the file. The media stays where it is, so its offsets
    /// stay valid.
    private static func replaceMovie(of written: MovieFile, at url: URL, with bytes: [UInt8]) throws {
        let handle = try FileHandle(forUpdating: url)
        defer { try? handle.close() }
        if written.topLevel.last?.type == "moov" {
            try handle.truncate(atOffset: UInt64(written.movieOffset))
        } else {
            try handle.seek(toOffset: UInt64(written.movieOffset + 4))
            try handle.write(contentsOf: Data("free".utf8))
        }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(bytes))
        try handle.synchronize()
    }
}
