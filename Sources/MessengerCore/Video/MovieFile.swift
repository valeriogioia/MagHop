// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// The structure of a QuickTime or MP4 file: its boxes, tracks and metadata, without its media.
///
/// The file is untrusted. Only box headers and the movie box are read, within `Limits`, every
/// length is checked before it is used, and damaged input throws. Offsets of the movie box and
/// of everything inside it refer to `movie`.
struct MovieFile: Sendable {
    /// What a file may hold to be read at all.
    enum Limits {
        /// The largest movie box, which is held in memory. An hour of video needs a few megabytes.
        static let movieBox = 64 << 20
        /// The most boxes in one level.
        static let boxes = 20_000
        /// The most tracks.
        static let tracks = 32
        /// The most metadata outside the media, which a shortened or compressed copy repeats.
        static let metadata = 8 << 20
    }

    /// Why a file could not be read as a movie.
    enum Failure: Error, Equatable {
        /// It has no movie box this code can read.
        case notMovie
        /// Its boxes contradict themselves or the size of the file.
        case damaged
        /// It is outside `Limits`.
        case tooComplex
    }

    /// The two families of the format.
    enum Container: Equatable, Sendable {
        /// QuickTime.
        case quickTime
        /// MP4 and its relatives (M4V, 3GP).
        case mpeg4
    }

    /// One box: a length, a type of four letters, and a payload.
    struct Box: Equatable, Sendable {
        /// The type, "moov" for example.
        var type: String
        /// The whole box.
        var range: Range<Int>
        /// The box without its header.
        var payload: Range<Int>
    }

    /// One track of the movie box.
    struct Track: Sendable {
        /// The media handler: "vide", "soun", "sbtl", "text", "clcp", "meta", "tmcd" or another.
        var handler: String
        /// The number of the track in the movie.
        var id: Int32
        /// The track box.
        var box: Box
        /// The track header.
        var header: Box
        /// The media header.
        var mediaHeader: Box
        /// The boxes with metadata of this track.
        var metadata: [Box]
        /// The sample formats, "avc1" for example.
        var formats: [String]
        /// Whether its media is in another file or on the network.
        var refersOutside: Bool
        /// Whether it has no sample at all, as a camera leaves a track it had no use for.
        var isEmpty: Bool

        /// The kind and the first format, for the activity log: "meta/mebx" for example. Other
        /// characters than letters and digits, which only a damaged file has, become "?".
        var name: String {
            [handler, formats.first ?? "none"].map { text in
                String(text.unicodeScalars.map { $0.isASCII && $0.properties.isAlphabetic || ("0" ... "9").contains($0) ? Character($0) : "?" })
            }.joined(separator: "/")
        }
    }

    /// The size of the file in bytes.
    let size: Int
    /// The family, from the major brand; QuickTime when there is none.
    let container: Container
    /// The major brand and the compatible ones, at most 32; empty when there are none.
    let brands: [String]
    /// The boxes of the file, as offsets in the file.
    let topLevel: [Box]
    /// Whether the last box is longer than the file, as in a copy that was cut off.
    let isTruncated: Bool
    /// The whole movie box.
    let movie: [UInt8]
    /// The offset of the movie box in the file.
    let movieOffset: Int
    /// The movie header.
    let movieHeader: Box
    /// The tracks, in order.
    let tracks: [Track]
    /// The boxes with metadata of the whole movie.
    let metadata: [Box]

    /// The types of the boxes that hold metadata.
    static let metadataTypes: Set<String> = ["udta", "meta", "uuid"]

    /// Whether it has a picture track.
    var hasVideo: Bool {
        tracks.contains { $0.handler == "vide" }
    }

    /// The part of `movie` with the boxes inside the movie box.
    var contents: Range<Int> {
        (Self.uint32(movie, 0) == 1 ? 16 : 8) ..< movie.count
    }

    /// The tracks that another one names as its chapters: their titles or their pictures.
    var chapterTracks: Set<Int32> {
        var result: Set<Int32> = []
        for track in tracks {
            let parts = (try? Self.boxes(in: movie, track.box.payload)) ?? []
            for list in parts where list.type == "tref" {
                let references = (try? Self.boxes(in: movie, list.payload)) ?? []
                for reference in references where reference.type == "chap" { result.formUnion(Self.trackIDs(reference, in: movie)) }
            }
        }
        return result
    }

    /// The tracks a reference names.
    static func trackIDs(_ reference: Box, in bytes: [UInt8]) -> [Int32] {
        stride(from: reference.payload.lowerBound, to: reference.payload.upperBound - 3, by: 4).compactMap { offset in
            uint32(bytes, offset).map { Int32(bitPattern: $0) }
        }
    }

    /// Reads the structure of the file at `url`.
    init(contentsOf url: URL) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let size = Int(clamping: try handle.seekToEnd())
        self.size = size

        var boxes: [Box] = []
        var offset = 0
        var isTruncated = false
        while offset + 8 <= size {
            guard boxes.count < Limits.boxes else { throw Failure.tooComplex }
            let bytes = try Self.read(handle, offset ..< min(offset + 16, size))
            guard let box = Self.header(in: bytes, at: 0, limit: size - offset) else {
                guard !boxes.isEmpty, let type = Self.type(in: bytes, at: 4) else { break }
                // The last box runs past the end of the file.
                isTruncated = true
                boxes.append(Box(type: type, range: offset ..< size, payload: offset + 8 ..< size))
                break
            }
            boxes.append(Box(type: box.type, range: box.range.shifted(by: offset), payload: box.payload.shifted(by: offset)))
            offset += box.range.count
        }
        topLevel = boxes
        self.isTruncated = isTruncated
        if let brand = boxes.first, brand.type == "ftyp", brand.payload.count >= 4 {
            let start = brand.payload.lowerBound
            let bytes = try Self.read(handle, start ..< start + min(brand.payload.count, 136))
            // The second one is a version.
            brands = stride(from: 0, to: bytes.count - 3, by: 4).filter { $0 != 4 }.map { Self.text(bytes, $0) }
            container = brands.first == "qt  " ? .quickTime : .mpeg4
        } else {
            brands = []
            container = .quickTime
        }

        guard let movieBox = boxes.first(where: { $0.type == "moov" }) else { throw Failure.notMovie }
        guard movieBox.range.count <= Limits.movieBox else { throw Failure.tooComplex }
        if isTruncated, movieBox == boxes.last { throw Failure.damaged }
        let movie = try Self.read(handle, movieBox.range)
        self.movie = movie
        movieOffset = movieBox.range.lowerBound
        let children = try Self.boxes(in: movie, movieBox.payload.shifted(by: -movieOffset))
        guard let header = children.first(where: { $0.type == "mvhd" }) else { throw Failure.notMovie }
        movieHeader = header
        metadata = children.filter { Self.metadataTypes.contains($0.type) }
        let trackBoxes = children.filter { $0.type == "trak" }
        guard trackBoxes.count <= Limits.tracks else { throw Failure.tooComplex }
        tracks = try trackBoxes.map { try Self.track($0, in: movie, fileSize: size) }
    }

    /// The bytes `range` of the file at `url`.
    static func bytes(_ range: Range<Int>, of url: URL) throws -> [UInt8] {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try read(handle, range)
    }

    /// The bytes `range` of an open file; throws when it is shorter.
    private static func read(_ handle: FileHandle, _ range: Range<Int>) throws -> [UInt8] {
        guard range.lowerBound >= 0 else { throw Failure.damaged }
        guard !range.isEmpty else { return [] }
        try handle.seek(toOffset: UInt64(range.lowerBound))
        let data = try handle.read(upToCount: range.count) ?? Data()
        guard data.count == range.count else { throw Failure.damaged }
        return [UInt8](data)
    }

    // MARK: - Boxes

    /// The box whose header starts at `offset`, or nil when it is not one or does not fit into
    /// `limit` bytes.
    private static func header(in bytes: [UInt8], at offset: Int, limit: Int) -> Box? {
        guard limit >= 8, let short = uint32(bytes, offset), let type = type(in: bytes, at: offset + 4) else { return nil }
        var length = Int(short), headerLength = 8
        if short == 1 {
            guard let long = uint64(bytes, offset + 8), let exact = Int(exactly: long) else { return nil }
            length = exact
            headerLength = 16
        } else if short == 0 {
            length = limit
        }
        guard length >= headerLength, length <= limit else { return nil }
        return Box(type: type, range: offset ..< offset + length, payload: offset + headerLength ..< offset + length)
    }

    /// The boxes in `range` of `bytes`. A list may end with less than a header, or with zeros.
    static func boxes(in bytes: [UInt8], _ range: Range<Int>) throws -> [Box] {
        guard range.lowerBound >= 0, range.upperBound <= bytes.count else { throw Failure.damaged }
        var boxes: [Box] = []
        var offset = range.lowerBound
        while offset + 8 <= range.upperBound {
            guard boxes.count < Limits.boxes else { throw Failure.tooComplex }
            if bytes[offset ..< offset + 8].allSatisfy({ $0 == 0 }) { break }
            guard let box = header(in: bytes, at: offset, limit: range.upperBound - offset) else { throw Failure.damaged }
            boxes.append(box)
            offset = box.range.upperBound
        }
        return boxes
    }

    /// Reads one track and checks its tables against their boxes and the file.
    private static func track(_ box: Box, in bytes: [UInt8], fileSize: Int) throws -> Track {
        let children = try boxes(in: bytes, box.payload)
        guard let header = children.first(where: { $0.type == "tkhd" }), let media = children.first(where: { $0.type == "mdia" }) else {
            throw Failure.damaged
        }
        let mediaChildren = try boxes(in: bytes, media.payload)
        guard let mediaHeader = mediaChildren.first(where: { $0.type == "mdhd" }),
              let handlerBox = mediaChildren.first(where: { $0.type == "hdlr" }), handlerBox.payload.count >= 12,
              let information = mediaChildren.first(where: { $0.type == "minf" }) else { throw Failure.damaged }
        let informationChildren = try boxes(in: bytes, information.payload)
        guard let table = informationChildren.first(where: { $0.type == "stbl" }) else { throw Failure.damaged }
        let isLong = !header.payload.isEmpty && bytes[header.payload.lowerBound] == 1
        guard let id = uint32(bytes, header.payload.lowerBound + (isLong ? 20 : 12)) else { throw Failure.damaged }

        var refersOutside = false
        for data in informationChildren where data.type == "dinf" {
            for reference in try boxes(in: bytes, data.payload) where reference.type == "dref" {
                for entry in try boxes(in: bytes, try entries(of: reference)) {
                    // Flag 1 says that the media is in this file.
                    guard entry.payload.count >= 4 else { throw Failure.damaged }
                    if bytes[entry.payload.lowerBound + 3] & 1 == 0 { refersOutside = true }
                }
            }
        }
        var formats: [String] = []
        var isEmpty = false
        for part in try boxes(in: bytes, table.payload) {
            if part.type == "stsd" {
                formats = try boxes(in: bytes, try entries(of: part)).map(\.type)
            } else {
                try checkTable(part, in: bytes, fileSize: fileSize)
                if part.type == "stsz" { isEmpty = uint32(bytes, part.payload.lowerBound + 8) == 0 }
            }
        }
        return Track(
            handler: text(bytes, handlerBox.payload.lowerBound + 8), id: Int32(bitPattern: id), box: box, header: header, mediaHeader: mediaHeader,
            metadata: children.filter { metadataTypes.contains($0.type) }, formats: formats, refersOutside: refersOutside,
            isEmpty: isEmpty
        )
    }

    /// The part of a box after its version, flags and number of entries.
    private static func entries(of box: Box) throws -> Range<Int> {
        guard box.payload.count >= 8 else { throw Failure.damaged }
        return box.payload.lowerBound + 8 ..< box.payload.upperBound
    }

    /// The sample tables with a plain list, and the size of one entry.
    private static let entrySizes = ["stts": 8, "ctts": 8, "stss": 4, "stsc": 12, "stco": 4, "co64": 8]

    /// Checks that a sample table holds the entries it announces, and that its media is inside
    /// the file.
    private static func checkTable(_ box: Box, in bytes: [UInt8], fileSize: Int) throws {
        let start = box.payload.lowerBound
        if let entrySize = entrySizes[box.type] {
            guard box.payload.count >= 8, let count = uint32(bytes, start + 4),
                  Int(count) <= (box.payload.count - 8) / entrySize else { throw Failure.damaged }
            guard box.type == "stco" || box.type == "co64" else { return }
            for index in 0 ..< Int(count) {
                let position = start + 8 + index * entrySize
                let offset = box.type == "stco" ? uint32(bytes, position).map(UInt64.init) : uint64(bytes, position)
                guard let offset, offset <= UInt64(fileSize) else { throw Failure.damaged }
            }
        } else if box.type == "stsz" {
            guard box.payload.count >= 12, let common = uint32(bytes, start + 4), let count = uint32(bytes, start + 8),
                  common != 0 || Int(count) <= (box.payload.count - 12) / 4 else { throw Failure.damaged }
        }
    }

    // MARK: - Values

    /// The big-endian 32-bit value at `offset`, or nil past the end.
    static func uint32(_ bytes: [UInt8], _ offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= bytes.count else { return nil }
        return (0 ..< 4).reduce(0) { $0 << 8 | UInt32(bytes[offset + $1]) }
    }

    /// The big-endian 64-bit value at `offset`, or nil past the end.
    static func uint64(_ bytes: [UInt8], _ offset: Int) -> UInt64? {
        guard offset >= 0, offset + 8 <= bytes.count else { return nil }
        return (0 ..< 8).reduce(0) { $0 << 8 | UInt64(bytes[offset + $1]) }
    }

    /// Four bytes as text, one letter each; empty past the end.
    static func text(_ bytes: [UInt8], _ offset: Int) -> String {
        guard offset >= 0, offset + 4 <= bytes.count else { return "" }
        var scalars = String.UnicodeScalarView()
        for byte in bytes[offset ..< offset + 4] { scalars.append(Unicode.Scalar(byte)) }
        return String(scalars)
    }

    /// The type of a box at `offset`, or nil when it is not made of printable letters. Some
    /// QuickTime types start with "©".
    private static func type(in bytes: [UInt8], at offset: Int) -> String? {
        guard offset + 4 <= bytes.count, bytes[offset ..< offset + 4].allSatisfy({ (0x20 ... 0x7E).contains($0) || $0 == 0xA9 }) else {
            return nil
        }
        return text(bytes, offset)
    }
}

extension Range where Bound == Int {
    /// The range moved by `offset`.
    fileprivate func shifted(by offset: Int) -> Range<Int> {
        lowerBound + offset ..< upperBound + offset
    }
}
