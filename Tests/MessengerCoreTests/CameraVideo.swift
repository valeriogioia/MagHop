// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import AVFoundation
import Foundation
import Testing
import VideoToolbox
import os
@testable import MessengerCore

/// Writes generated movies that are built like the recordings of a phone: HEVC with 10 bits and HLG,
/// turned, stereo sound, several timed metadata tracks, and QuickTime metadata.
enum CameraVideo {
    /// One group of timed values.
    struct Group {
        /// Where it starts, in seconds after the first picture; it may be negative.
        var start: Double
        /// How long it applies.
        var duration: Double
        /// Whether it has values.
        var isEmpty = false
    }

    /// A kind of timed metadata track.
    enum Kind: String, CaseIterable {
        case orientation, faces, illumination, stillImage, framing

        /// The identifiers of its values with their types.
        var values: [(identifier: String, type: CFString, value: NSCopying & NSObjectProtocol)] {
            let float = NSNumber(value: Float(0.25)), rect = NSValue(rect: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4))
            return switch self {
            case .orientation: [("mdta/com.apple.quicktime.video-orientation", kCMMetadataBaseDataType_SInt16, NSNumber(value: Int16(6)))]
            case .faces: [
                ("mdta/com.apple.quicktime.detected-face.bounds", kCMMetadataBaseDataType_RectF32, rect),
                ("mdta/com.apple.quicktime.detected-face.face-id", kCMMetadataBaseDataType_SInt32, NSNumber(value: Int32(7))),
                ("mdta/com.apple.quicktime.detected-face.roll-angle", kCMMetadataBaseDataType_Float32, float),
            ]
            case .illumination: [("mdta/com.apple.quicktime.scene-illumination", kCMMetadataBaseDataType_SInt32, NSNumber(value: Int32(40)))]
            case .stillImage: [("mdta/com.apple.quicktime.still-image-time", kCMMetadataBaseDataType_SInt8, NSNumber(value: Int8(0)))]
            case .framing: [("mdta/com.apple.quicktime.camera-framing-data", kCMMetadataBaseDataType_RawData, Data(repeating: 9, count: 300) as NSData)]
            }
        }
    }

    /// A timed metadata track.
    struct Track {
        /// What it says.
        var kind: Kind
        /// Its groups.
        var groups: [Group]
        /// Units in a second of its times.
        var timescale: CMTimeScale = 600
        /// Whether it names the picture it describes.
        var describesPicture = true
    }

    /// What the movie holds.
    struct Options {
        /// The length in seconds.
        var duration = 2.0
        /// The stored width.
        var width = 1920
        /// The stored height.
        var height = 1080
        /// Pictures in a second.
        var rate: Int32 = 30
        /// The clock time of the first picture: a camera counts from when the phone was started.
        var clock = 81_234.567_891_2
        /// The timed metadata.
        var tracks: [Track] = []
        /// Whether there is a second sound track that no device decodes, as an alternative.
        var hasUnknownSound = false
        /// Changes the movie box afterwards.
        var patch: (([UInt8]) throws -> [UInt8])?
    }

    /// Groups of `length` seconds one after the other.
    static func run(from start: Double = 0, to end: Double, every length: Double, emptyEach: Int = 0) -> [Group] {
        stride(from: start, to: end - 0.0001, by: length).enumerated().map { index, time in
            Group(start: time, duration: min(length, end - time), isEmpty: emptyEach > 0 && index % emptyEach == 0)
        }
    }

    /// Why a movie could not be written.
    struct Failure: Error {}

    /// Writes a movie on a thread of its own.
    static func write(to url: URL, _ options: Options) async throws {
        nonisolated(unsafe) let options = options
        try await withTaskExecutorPreference(MediaThread()) { try await writeMovie(to: url, options) }
    }

    /// Writes a movie.
    private static func writeMovie(to url: URL, _ options: Options) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        writer.metadata = [
            ("creationdate", "2026-05-01T10:20:30+0200"), ("location.ISO6709", "+45.0000+007.0000+100.000/"), ("location.accuracy.horizontal", "5.0"),
            ("make", "Sample"), ("model", "Drawn camera"), ("software", "1.0"),
        ].map { key, value in
            let item = AVMutableMetadataItem()
            item.keySpace = .quickTimeMetadata
            item.key = "com.apple.quicktime.\(key)" as NSString
            item.value = value as NSString
            item.dataType = kCMMetadataBaseDataType_UTF8 as String
            return item
        }
        let color = [
            AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
            AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020,
        ]
        let picture = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: options.width, AVVideoHeightKey: options.height, AVVideoColorPropertiesKey: color,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 20_000_000, AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main10_AutoLevel as String,
                AVVideoExpectedSourceFrameRateKey: options.rate,
                // Not needed here, and VideoToolbox crashed in it with thirty encoders at once.
                kVTCompressionPropertyKey_HDRMetadataInsertionMode as String: kVTHDRMetadataInsertionMode_None as String,
            ] as [String: Any],
        ])
        picture.transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: CGFloat(options.height), ty: 0)
        picture.mediaTimeScale = 600
        writer.add(picture)
        let sounds = (0 ..< (options.hasUnknownSound ? 2 : 1)).map { _ in
            AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128_000,
            ])
        }
        sounds.forEach(writer.add)
        var timed: [(AVAssetWriterInput, AVAssetWriterInputMetadataAdaptor, [AVTimedMetadataGroup])] = []
        for track in options.tracks {
            var format: CMMetadataFormatDescription?
            CMMetadataFormatDescriptionCreateWithMetadataSpecifications(
                allocator: nil, metadataType: kCMMetadataFormatType_Boxed, metadataSpecifications: track.kind.values.map {
                    [kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier as String: $0.identifier,
                     kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType as String: $0.type as String]
                } as CFArray, formatDescriptionOut: &format
            )
            let input = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil, sourceFormatHint: format)
            input.mediaTimeScale = track.timescale
            if track.describesPicture { input.addTrackAssociation(withTrackOf: picture, type: AVAssetTrack.AssociationType.metadataReferent.rawValue) }
            let adaptor = AVAssetWriterInputMetadataAdaptor(assetWriterInput: input)
            writer.add(input)
            timed.append((input, adaptor, track.groups.map { group in
                let items: [AVMetadataItem] = group.isEmpty ? [] : track.kind.values.map { value in
                    let item = AVMutableMetadataItem()
                    item.identifier = AVMetadataIdentifier(value.identifier)
                    item.dataType = value.type as String
                    item.value = value.value
                    return item
                }
                let range = CMTimeRange(
                    start: time(options.clock + group.start), duration: CMTime(seconds: group.duration, preferredTimescale: 1_000_000_000)
                )
                return AVTimedMetadataGroup(items: items, timeRange: range)
            }))
        }
        guard writer.startWriting() else { throw writer.error ?? Failure() }
        writer.startSession(atSourceTime: time(options.clock))

        var pending: [(AVAssetWriterInput, () throws -> Bool)] = []
        var frame = 0
        let frames = Int(options.duration * Double(options.rate))
        pending.append((picture, {
            guard frame < frames else { return false }
            guard picture.append(try self.frame(frame, options)) else { throw writer.error ?? Failure() }
            frame += 1
            return true
        }))
        for sound in sounds {
            var position = 0
            let total = Int(options.duration * 48_000)
            pending.append((sound, {
                guard position < total else { return false }
                let count = min(4096, total - position)
                guard sound.append(try self.sound(position, count, options)) else { throw writer.error ?? Failure() }
                position += count
                return true
            }))
        }
        for (input, adaptor, groups) in timed {
            var next = 0
            pending.append((input, {
                guard next < groups.count else { return false }
                guard adaptor.append(groups[next]) else { throw writer.error ?? Failure() }
                next += 1
                return true
            }))
        }
        while !pending.isEmpty {
            for index in pending.indices.reversed() where pending[index].0.isReadyForMoreMediaData {
                if try !pending[index].1() {
                    pending[index].0.markAsFinished()
                    pending.remove(at: index)
                }
            }
            if writer.status == .failed { throw writer.error ?? Failure() }
            usleep(500)
        }
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Failure() }
        if options.hasUnknownSound || options.patch != nil {
            var bytes = [UInt8](try Data(contentsOf: url))
            if options.hasUnknownSound { bytes = try hideSecondSound(bytes) }
            if let patch = options.patch { bytes = try patch(bytes) }
            try Data(bytes).write(to: url)
        }
    }

    /// A time of the camera's clock.
    private static func time(_ seconds: Double) -> CMTime {
        CMTime(seconds: seconds, preferredTimescale: 1_000_000_000)
    }

    /// One picture: bright bars that move, with 10 bits.
    private static func frame(_ index: Int, _ options: Options) throws -> CMSampleBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, options.width, options.height, kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, [
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ] as CFDictionary, &made)
        guard let buffer = made else { throw Failure() }
        CVPixelBufferLockBaseAddress(buffer, [])
        for plane in 0 ..< 2 {
            let base = CVPixelBufferGetBaseAddressOfPlane(buffer, plane)!, row = CVPixelBufferGetBytesPerRowOfPlane(buffer, plane)
            let height = CVPixelBufferGetHeightOfPlane(buffer, plane)
            for line in 0 ..< height {
                let level = UInt16(plane == 1 ? 512 : 64 + ((line / 8 + index * 3) % 100) * 8) << 6
                memset_pattern4(base + line * row, [level, level], row)
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_2020, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_2100_HLG, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_2020, .shouldPropagate)
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: buffer, formatDescriptionOut: &format)
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: options.rate), presentationTimeStamp: time(options.clock + Double(index) / Double(options.rate)),
            decodeTimeStamp: .invalid
        )
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: nil, imageBuffer: buffer, formatDescription: format!, sampleTiming: &timing, sampleBufferOut: &sample
        )
        guard let sample else { throw Failure() }
        return sample
    }

    /// A soft tone in stereo.
    private static func sound(_ position: Int, _ count: Int, _ options: Options) throws -> CMSampleBuffer {
        var description = AudioStreamBasicDescription(
            mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 2, mBitsPerChannel: 16, mReserved: 0
        )
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(
            allocator: nil, asbd: &description, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil,
            formatDescriptionOut: &format
        )
        let data = (position ..< position + count).flatMap { index -> [Int16] in
            let value = Int16(3000 * sin(Double(index) * 0.05))
            return [value, value]
        }
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: count * 4, blockAllocator: nil, customBlockSource: nil, offsetToData: 0,
            dataLength: count * 4, flags: 0, blockBufferOut: &block
        )
        CMBlockBufferReplaceDataBytes(with: data, blockBuffer: block!, offsetIntoDestination: 0, dataLength: count * 4)
        var sample: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: block!, formatDescription: format!, sampleCount: count,
            presentationTimeStamp: time(options.clock + Double(position) / 48_000), packetDescriptions: nil, sampleBufferOut: &sample
        )
        guard let sample else { throw Failure() }
        return sample
    }

    // MARK: - Changing the movie box

    /// The movie with each track changed by `change`, which gets the handler and the number of
    /// tracks with the same one before it. The movie box must be behind the media.
    static func editTracks(_ bytes: [UInt8], _ change: (String, Int, [UInt8]) throws -> [UInt8]) throws -> [UInt8] {
        var seen: [String: Int] = [:], failure: (any Error)?
        let result = try MarkedMovie.edit(bytes, ["moov", "trak"]) { (trak: [UInt8]) -> [UInt8] in
            var handler = ""
            _ = try? MarkedMovie.edit(trak, ["mdia", "hdlr"]) { handler = MovieFile.text($0, 8); return $0 }
            defer { seen[handler, default: 0] += 1 }
            do { return try change(handler, seen[handler, default: 0], trak) } catch { failure = error; return trak }
        }
        if let failure { throw failure }
        return result
    }

    /// Gives the second sound track a format no device knows, and turns it off.
    private static func hideSecondSound(_ bytes: [UInt8]) throws -> [UInt8] {
        try editTracks(bytes) { handler, index, trak in
            guard handler == "soun", index == 1 else { return trak }
            let changed = try MarkedMovie.edit(trak, ["mdia", "minf", "stbl", "stsd"]) { Array($0[..<12]) + Array("zzzz".utf8) + $0[16...] }
            return try MarkedMovie.edit(changed, ["tkhd"]) { payload in
                var payload = payload
                payload[3] &= 0xFE
                return payload
            }
        }
    }

    /// Takes every sample out of the tables of the timed metadata track `number`.
    static func emptied(_ number: Int) -> ([UInt8]) throws -> [UInt8] {
        { bytes in
            try editTracks(bytes) { handler, index, trak in
                guard handler == "meta", index == number else { return trak }
                var trak = trak
                for (type, length) in [("stts", 4), ("stsc", 4), ("stco", 4), ("stsz", 8)] {
                    trak = try MarkedMovie.edit(trak, ["mdia", "minf", "stbl", type]) { Array($0[..<length]) + MarkedMovie.number(0) }
                }
                trak = try MarkedMovie.edit(trak, ["mdia", "mdhd"]) { Array($0[..<16]) + MarkedMovie.number(0) + $0[20...] }
                return try MarkedMovie.edit(trak, ["tkhd"]) { Array($0[..<20]) + MarkedMovie.number(0) + $0[24...] }
            }
        }
    }

    /// Replaces the edit list of track `number` of a kind: length and media time, in units of
    /// 1/600 s, at a speed.
    static func edits(
        _ number: Int, of kind: String = "meta", _ list: [(length: Int32, start: Int32)], speed: UInt8 = 1
    ) -> ([UInt8]) throws -> [UInt8] {
        { bytes in
            var scale: UInt32 = 600
            _ = try MarkedMovie.edit(bytes, ["moov", "mvhd"]) { payload in
                scale = MovieFile.uint32(payload, 12) ?? 600
                return payload
            }
            let list = list.map { (length: Int32(Int64($0.length) * Int64(scale) / 600), start: $0.start) }
            return try editTracks(bytes) { handler, index, trak in
                guard handler == kind, index == number else { return trak }
                let entries = list.flatMap { edit -> [UInt8] in
                    MarkedMovie.number(UInt32(bitPattern: edit.length)) + MarkedMovie.number(UInt32(bitPattern: edit.start)) + [0, speed, 0, 0]
                }
                let head: [UInt8] = [0, 0, 0, 0] + MarkedMovie.number(UInt32(list.count))
                let box = MarkedMovie.box("edts", MarkedMovie.box("elst", head + entries))
                let parts = try MovieFile.boxes(in: trak, 0 ..< trak.count)
                return parts.flatMap { part -> [UInt8] in
                    let bytes = Array(trak[part.range])
                    return part.type == "edts" ? [] : part.type == "tkhd" ? bytes + box : bytes
                }
            }
        }
    }

    /// Gives the headers 64-bit times, and the movie and every track metadata of their own.
    static func longHeaders(_ bytes: [UInt8]) throws -> [UInt8] {
        /// The payload with the four numbers from `start` in 64 bits, but for those in `short`.
        func long(_ payload: [UInt8], count: Int, short: Set<Int>) -> [UInt8] {
            let numbers = (0 ..< count).flatMap { index -> [UInt8] in
                let value = Array(payload[4 + index * 4 ..< 8 + index * 4])
                return short.contains(index) ? value : [0, 0, 0, 0] + value
            }
            return [1] + Array(payload[1 ..< 4]) + numbers + Array(payload[(4 + count * 4)...])
        }
        let place = MarkedMovie.box("udta", MarkedMovie.box("\u{A9}xyz", [0, UInt8(MarkedMovie.mark.count), 0x15, 0xC7] + MarkedMovie.mark))
        var bytes = try MarkedMovie.edit(bytes, ["moov", "mvhd"]) { long($0, count: 4, short: [2]) }
        bytes = try MarkedMovie.edit(bytes, ["moov", "trak", "tkhd"]) { long($0, count: 5, short: [2, 3]) }
        bytes = try MarkedMovie.edit(bytes, ["moov", "trak", "mdia", "mdhd"]) { long($0, count: 4, short: [2]) }
        bytes = try MarkedMovie.edit(bytes, ["moov", "trak"]) { $0 + place }
        return try MarkedMovie.edit(bytes, ["moov"]) { $0 + place }
    }

    // MARK: - Shapes

    /// The shapes of timed metadata that recordings have, by name.
    static func shapes() -> [String: Options] {
        let length = 2.0, frame = 1 / 30.0
        let plain = Track(kind: .orientation, groups: [Group(start: 0, duration: length)])
        /// A movie with the track that says how the phone is held, and another one.
        func with(_ track: Track, patch: (([UInt8]) throws -> [UInt8])? = nil) -> Options { Options(tracks: [plain, track], patch: patch) }
        return [
            "none": Options(),
            "unknown sound": Options(hasUnknownSound: true),
            "one long value": Options(tracks: [plain]),
            "value before the start": Options(tracks: [Track(kind: .orientation, groups: [Group(start: -0.21, duration: length + 0.21)])]),
            "value longer than the picture": Options(tracks: [Track(kind: .orientation, groups: [Group(start: 0, duration: length + 0.7)])]),
            "every picture": with(Track(kind: .illumination, groups: run(to: length, every: frame))),
            "every picture, before and after": with(Track(kind: .illumination, groups: run(from: -0.2, to: length + 0.3, every: frame))),
            "odd lengths": with(Track(kind: .illumination, groups: run(to: length, every: 0.123_456_7), timescale: 1_000_000)),
            "tiny lengths": with(Track(kind: .illumination, groups: run(to: length, every: 0.004))),
            "gaps": with(Track(kind: .faces, groups: [Group(start: 0.4, duration: 0.2), Group(start: 0.9, duration: 0.1), Group(start: 1.5, duration: 0.2)])),
            "empty groups": with(Track(kind: .faces, groups: run(to: length, every: frame, emptyEach: 3))),
            "first groups empty": with(Track(kind: .faces, groups: [Group(start: 0, duration: 0.5, isEmpty: true)] + run(from: 0.5, to: length, every: frame))),
            "only an empty group": with(Track(kind: .faces, groups: [Group(start: 0, duration: length, isEmpty: true)])),
            "starts late": with(Track(kind: .faces, groups: run(from: 0.8, to: length, every: frame))),
            "ends early": with(Track(kind: .faces, groups: run(to: 0.9, every: frame))),
            "outlasts the picture": with(Track(kind: .illumination, groups: run(to: length + 0.8, every: 0.25))),
            "one moment": with(Track(kind: .stillImage, groups: [Group(start: 1, duration: 1 / 600)])),
            "no length": with(Track(kind: .stillImage, groups: [Group(start: 1, duration: 0)])),
            "no groups": with(Track(kind: .faces, groups: [])),
            "no samples": with(Track(kind: .faces, groups: run(to: length, every: 0.5)), patch: emptied(1)),
            "large values": with(Track(kind: .framing, groups: run(to: length, every: frame))),
            "no picture named": with(Track(kind: .illumination, groups: run(to: length, every: frame), describesPicture: false)),
            "edit list with a gap": with(Track(kind: .illumination, groups: run(to: length, every: 0.25)), patch: edits(1, [(300, -1), (900, 0)])),
            "edit list with an offset": with(Track(kind: .illumination, groups: run(to: length, every: 0.25)), patch: edits(1, [(900, 200)])),
            "edit list in two parts": with(Track(kind: .illumination, groups: run(to: length, every: 0.25)), patch: edits(1, [(400, 0), (500, 700)])),
            "another speed": with(Track(kind: .illumination, groups: run(to: length, every: 0.25)), patch: edits(1, [(600, 0)], speed: 2)),
            "long headers": Options(tracks: [Track(kind: .illumination, groups: run(from: -0.2, to: length, every: 0.1))], patch: longHeaders),
            "4K, 60 pictures": Options(duration: 1, width: 3840, height: 2160, rate: 60, tracks: [
                Track(kind: .orientation, groups: [Group(start: -0.3, duration: 1.4)]),
                Track(kind: .illumination, groups: run(from: -0.25, to: 1.1, every: 1 / 60.0)),
            ]),
            "five tracks": Options(tracks: [
                plain, Track(kind: .faces, groups: run(to: length, every: frame, emptyEach: 4)),
                Track(kind: .illumination, groups: run(from: -0.1, to: length + 0.1, every: 0.1)),
                Track(kind: .stillImage, groups: [Group(start: 0.7, duration: 1 / 600)]), Track(kind: .framing, groups: run(to: length, every: frame)),
            ], hasUnknownSound: true),
        ]
    }
}

@Suite("Videos of a phone", .serialized)
struct CameraVideoTests {
    /// The names of the shapes.
    static let names = CameraVideo.shapes().keys.sorted()
    /// The shapes whose second timed track no copy can have.
    static let leftOut: Set<String> = ["no samples", "no groups", "another speed"]

    /// When each value of the timed track `number` shows, in seconds, as the system says.
    private func times(_ url: URL, _ kind: AVMediaType, _ number: Int = 0) async throws -> [(start: Double, end: Double)] {
        let asset = AVURLAsset(url: url)
        let track = try await asset.loadTracks(withMediaType: kind)[number]
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        #expect(reader.startReading())
        var result: [(start: Double, end: Double)] = []
        while let sample = output.copyNextSampleBuffer() {
            guard sample.numSamples > 0, sample.totalSampleSize > 8 else { continue }
            let start = sample.outputPresentationTimeStamp.seconds
            result.append((start, start + sample.outputDuration.seconds))
        }
        return result
    }

    @Test("Every shape is prepared, whole and shortened: with its date and place, or with nothing", arguments: names)
    func shapes(name: String) async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        let options = try #require(CameraVideo.shapes()[name])
        let file = folder.url.appendingPathComponent("clip.mov")
        try await CameraVideo.write(to: file, options)
        let notes = VideoNotes()
        let preparer = VideoPreparer(directory: folder.url.appendingPathComponent("work"), report: notes.add)
        let source = try await preparer.importVideo(from: file, name: "clip.mov")
        let place = Data("+45.0000+007.0000".utf8), camera = Data("com.apple.quicktime".utf8)
        for (quality, range) in [(PhotoQuality.small, nil), (.small, VideoRange(start: 0.46, end: 1.4)), (.original, VideoRange(start: 0.1, end: 0.9))] {
            let result = try await preparer.prepare(.init(source: source, range: range, quality: quality)) { _ in }
            try VideoPreparerTests().expectSameMetadata(result.url, source.url)
            #expect(try Data(contentsOf: result.url).range(of: place) != nil)
            let timed = try MovieFile(contentsOf: result.url).tracks.count { $0.handler == "meta" }
            #expect(timed == (name == "another speed" ? 0 : options.tracks.count - (Self.leftOut.contains(name) ? 1 : 0)))
            #expect(notes.take().isEmpty == (name != "another speed"))

            let clean = try await preparer.prepare(.init(source: source, range: range, quality: quality, removesMetadata: true)) { _ in }
            let bytes = try Data(contentsOf: clean.url), movie = try MovieFile(contentsOf: clean.url)
            #expect(try MovieCleaner.isClean(clean.url) && !MarkedMovie.isMarked(clean.url))
            #expect(bytes.range(of: place) == nil && bytes.range(of: camera) == nil && bytes.range(of: Data("mebx".utf8)) == nil)
            #expect(movie.tracks.allSatisfy { ["vide", "soun"].contains($0.handler) })
            #expect(clean.facts.geometry == result.facts.geometry && clean.facts.hasAudio)
        }
    }

    @Test("Values that begin before the first picture keep their place in the movie")
    func times() async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        let file = folder.url.appendingPathComponent("clip.mov")
        let groups = CameraVideo.run(from: -0.25, to: 2.2, every: 0.1)
        try await CameraVideo.write(to: file, .init(tracks: [.init(kind: .illumination, groups: groups)]))
        let preparer = VideoPreparer(directory: folder.url.appendingPathComponent("work"))
        let source = try await preparer.importVideo(from: file, name: "clip.mov")
        for range in [nil, VideoRange(start: 0.52, end: 1.5)] {
            let result = try await preparer.prepare(.init(source: source, range: range)) { _ in }
            let start = range?.start ?? 0, length = try #require(range?.duration ?? source.facts.duration)
            let expected = groups.map { (max(0, $0.start - start), min(length, $0.start + $0.duration - start)) }.filter { $1 - $0 > 0.01 }
            let found = try await times(result.url, .metadata).filter { $0.end - $0.start > 0.01 }
            #expect(found.count == expected.count, "\(found) \(expected)")
            for (value, wanted) in zip(found, expected) { #expect(abs(value.start - wanted.0) < 0.01 && abs(value.end - wanted.1) < 0.01) }
        }
    }

    @Test("Captions that an edit list moves keep their time; captions that cannot be kept still stop the video")
    func captions() async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        var options = VideoPreparerTests.large
        options.captions = [.init("The bridge", start: 0, end: 1), .init("The lake", start: 1, end: 2)]
        let plain = [UInt8](try Data(contentsOf: try await folder.sample("plain.mov", options)))
        let notes = VideoNotes()
        let preparer = VideoPreparer(directory: folder.url.appendingPathComponent("work"), report: notes.add)
        let moved = folder.url.appendingPathComponent("moved.mov"), fast = folder.url.appendingPathComponent("fast.mov")
        // Half a second later, and from half a second on.
        try Data(CameraVideo.edits(0, of: "sbtl", [(300, -1), (900, 300)])(plain)).write(to: moved)
        let source = try await preparer.importVideo(from: moved, name: "moved.mov")
        let result = try await preparer.prepare(.init(source: source)) { _ in }
        let found = try await times(result.url, .subtitle)
        #expect(found.count == 2)
        for (value, wanted) in zip(found, [(0.5, 1.0), (1.0, 2.0)]) { #expect(abs(value.start - wanted.0) < 0.01 && abs(value.end - wanted.1) < 0.01) }

        try Data(CameraVideo.edits(0, of: "sbtl", [(600, 0)], speed: 2)(plain)).write(to: fast)
        let other = try await preparer.importVideo(from: fast, name: "fast.mov")
        await #expect(throws: VideoPreparationError.metadataNotKept) { _ = try await preparer.prepare(.init(source: other)) { _ in } }
        #expect(notes.take() == " [VIDEO not prepared: timed-values (sbtl)]")
    }

    @Test("The activity log names the check, and nothing of the video")
    func log() throws {
        let failure = VideoCheckFailure(check: .timedValues, track: "meta/mebx")
        let line = VideoPreparer.logLine(for: failure)
        #expect(line == "VIDEO not prepared: timed-values (meta/mebx)")
        let event = try #require(ActivityClassifier.classify(line))
        #expect(event.category == .messages && event.severity == .warning && event.sensitive.isEmpty)
        #expect(event.summary == "Video couldn’t be prepared (timed-values (meta/mebx))")
        let left = try #require(ActivityClassifier.classify(VideoPreparer.logLine(for: failure, isLeftOut: true)))
        #expect(left.severity == .info && left.summary == "Video prepared without the camera’s timed data (timed-values (meta/mebx))")
        // An error of the system names the file.
        let system = NSError(domain: AVFoundationErrorDomain, code: -11_800, userInfo: [
            NSFilePathErrorKey: "/Users/maya/IMG_1.mov", NSUnderlyingErrorKey: NSError(domain: NSOSStatusErrorDomain, code: -12_842),
        ])
        #expect(VideoPreparer.logLine(for: system) == "VIDEO not prepared: system (media -11800, status -12842)")
        #expect(VideoPreparer.logLine(for: VideoPreparationError.interrupted) == "VIDEO not prepared: interrupted")
    }
}

/// Tries every quality, whole and shortened, with the switch off and on, and prints the results.
///
/// With `MAGHOP_VIDEO` set to the path of a movie it runs on that file:
///
///     MAGHOP_VIDEO=/path/clip.mov swift test --filter CameraVideoReport
@Suite("Camera video report")
struct CameraVideoReport {
    /// One line for each way to prepare the file.
    static func lines(_ file: URL, name: String, qualities: [PhotoQuality] = [.small, .medium, .original]) async throws -> [String] {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        let notes = VideoNotes()
        let preparer = VideoPreparer(directory: folder.url.appendingPathComponent("work"), report: notes.add)
        let source: VideoSource
        do { source = try await preparer.importVideo(from: file, name: "clip.mov") } catch { return ["\(name): import \(error)"] }
        let length = source.facts.duration ?? 1
        var lines: [String] = []
        for removes in [false, true] {
            for quality in qualities {
                for range in [nil, VideoRange(start: length * 0.23, end: length * 0.77)] {
                    let way = "\(name): \(quality)\(range == nil ? "" : ", part")\(removes ? ", remove" : "")"
                    do {
                        let result = try await preparer.prepare(.init(source: source, range: range, quality: quality, removesMetadata: removes)) { _ in }
                        let handlers = try MovieFile(contentsOf: result.url).tracks.map(\.handler).joined(separator: " ")
                        lines.append("OK    \(way): \(result.facts.size) bytes, \(handlers)\(notes.take())")
                    } catch {
                        lines.append("FAIL  \(way): \(error)\(notes.take())")
                    }
                }
            }
        }
        return lines
    }

    @Test("A given file, prepared in every way", .enabled(if: ProcessInfo.processInfo.environment["MAGHOP_VIDEO"] != nil))
    func givenFile() async throws {
        let file = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MAGHOP_VIDEO"] ?? "")
        for line in try await Self.lines(file, name: "file") {
            print(line)
            #expect(line.hasPrefix("OK"))
        }
    }
}

/// Collects the lines a preparer reports.
final class VideoNotes: Sendable {
    private let lines = OSAllocatedUnfairLock(initialState: [String]())

    /// Keeps a line.
    @Sendable func add(_ line: String) { lines.withLock { $0.append(line) } }

    /// The lines since the last call.
    func take() -> String {
        lines.withLock { lines in
            defer { lines = [] }
            return lines.map { " [\($0)]" }.joined()
        }
    }
}
