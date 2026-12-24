// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if DEBUG
import AVFoundation
import CoreGraphics
import Foundation

/// Writes small sample movies for the tests and the demo mode: a drawn landscape with a moving
/// sun, a soft tone that rises every half second, and the metadata a camera would add. Nothing in them is a real recording.
public enum SampleVideo {
    /// A caption and when it shows.
    public struct Caption: Equatable, Sendable {
        /// The text.
        public var text: String
        /// Where it starts, in seconds.
        public var start: Double
        /// Where it ends, in seconds.
        public var end: Double

        /// Creates a caption.
        public init(_ text: String, start: Double, end: Double) {
            self.text = text
            self.start = start
            self.end = end
        }
    }

    /// A place, in degrees.
    public struct Place: Equatable, Sendable {
        /// The latitude.
        public var latitude: Double
        /// The longitude.
        public var longitude: Double

        /// Creates a place.
        public init(latitude: Double, longitude: Double) {
            self.latitude = latitude
            self.longitude = longitude
        }
    }

    /// What the movie holds.
    public struct Options: Sendable {
        /// The length in seconds.
        public var duration: Double
        /// The stored width, before the rotation.
        public var width: Int
        /// The stored height, before the rotation.
        public var height: Int
        /// The clockwise rotation a player applies: 0, 90, 180 or 270.
        public var rotation: Int
        /// The frames in a second.
        public var framesPerSecond: Int
        /// Whether it has a sound track.
        public var hasAudio: Bool
        /// The capture date, written as QuickTime metadata.
        public var captureDate: Date?
        /// The place, written as QuickTime metadata.
        public var place: Place?
        /// The captions; a subtitle track is added when there are any.
        public var captions: [Caption]
        /// Whether to add a timed metadata track, as cameras do.
        public var hasTimedMetadata: Bool
        /// Whether the picture is compressed with HEVC instead of H.264.
        public var usesHEVC: Bool
        /// The average video bit rate.
        public var bitRate: Int

        /// Creates the options.
        public init(
            duration: Double = 3, width: Int = 640, height: Int = 360, rotation: Int = 0, framesPerSecond: Int = 30,
            hasAudio: Bool = true, captureDate: Date? = nil, place: Place? = nil, captions: [Caption] = [],
            hasTimedMetadata: Bool = false, usesHEVC: Bool = false, bitRate: Int = 2_000_000
        ) {
            self.duration = duration
            self.width = width
            self.height = height
            self.rotation = rotation
            self.framesPerSecond = framesPerSecond
            self.hasAudio = hasAudio
            self.captureDate = captureDate
            self.place = place
            self.captions = captions
            self.hasTimedMetadata = hasTimedMetadata
            self.usesHEVC = usesHEVC
            self.bitRate = bitRate
        }
    }

    /// Why a sample could not be written.
    struct Failure: Error {}

    /// Writes a movie. The extension chooses the container: "mp4" or "m4v" for MP4, otherwise
    /// QuickTime. An existing file is replaced.
    public static func write(to url: URL, options: Options = Options()) async throws {
        try await withTaskExecutorPreference(MediaThread()) { try await writeMovie(to: url, options: options) }
    }

    /// Writes a movie on the thread of the caller.
    private static func writeMovie(to url: URL, options: Options) async throws {
        try? FileManager.default.removeItem(at: url)
        let isMP4 = ["mp4", "m4v"].contains(url.pathExtension.lowercased())
        let writer = try AVAssetWriter(outputURL: url, fileType: isMP4 ? .mp4 : .mov)
        writer.metadata = metadata(options)

        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: options.usesHEVC ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: options.width, AVVideoHeightKey: options.height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: options.bitRate, AVVideoMaxKeyFrameIntervalDurationKey: 1],
        ])
        video.transform = transform(options)
        let videoReceiver = writer.inputReceiver(for: video)
        var audioReceiver: AVAssetWriterInput.SampleBufferReceiver?
        if options.hasAudio {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64_000,
            ])
            audioReceiver = writer.inputReceiver(for: input)
        }
        var captionReceiver: AVAssetWriterInput.SampleBufferReceiver?
        if !options.captions.isEmpty {
            let input = AVAssetWriterInput(mediaType: .subtitle, outputSettings: nil, sourceFormatHint: try captionFormat())
            input.languageCode = "eng"
            captionReceiver = writer.inputReceiver(for: input)
        }
        var timedReceiver: AVAssetWriterInput.MetadataReceiver?
        if options.hasTimedMetadata {
            let input = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil, sourceFormatHint: try timedMetadataFormat())
            input.addTrackAssociation(withTrackOf: video, type: AVAssetTrack.AssociationType.metadataReferent.rawValue)
            timedReceiver = writer.inputMetadataReceiver(for: input)
        }

        try writer.start()
        writer.startSession(atSourceTime: .zero)
        async let videoDone: Void = appendVideo(to: videoReceiver, options: options)
        async let audioDone: Void = appendAudio(to: audioReceiver, options: options)
        async let captionsDone: Void = appendCaptions(to: captionReceiver, options: options)
        async let timedDone: Void = appendTimedMetadata(to: timedReceiver, options: options)
        _ = try await (videoDone, audioDone, captionsDone, timedDone)
        writer.endSession(atSourceTime: time(options.duration))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Failure() }
    }

    /// Seconds as a media time.
    private static func time(_ seconds: Double) -> CMTime {
        CMTime(seconds: seconds, preferredTimescale: 600)
    }

    /// The capture date, place and camera as QuickTime metadata.
    private static func metadata(_ options: Options) -> [AVMetadataItem] {
        var values: [(String, String)] = []
        if let date = options.captureDate {
            values.append(("com.apple.quicktime.creationdate", date.formatted(.iso8601)))
        }
        if let place = options.place {
            values.append(("com.apple.quicktime.location.ISO6709", iso6709(place)))
        }
        if !values.isEmpty {
            values.append(("com.apple.quicktime.make", "Sample"))
            values.append(("com.apple.quicktime.model", "Drawn landscape"))
        }
        return values.map { key, value in
            let item = AVMutableMetadataItem()
            item.keySpace = .quickTimeMetadata
            item.key = key as NSString
            item.value = value as NSString
            item.dataType = kCMMetadataBaseDataType_UTF8 as String
            return item
        }
    }

    /// A place as ISO 6709 text: "+45.0000+007.0000/".
    private static func iso6709(_ place: Place) -> String {
        /// Signed degrees with `digits` places before the point and four after it.
        func degrees(_ value: Double, digits: Int) -> String {
            let units = Int((abs(value) * 10_000).rounded())
            let whole = String(units / 10_000), part = String(units % 10_000)
            return (value < 0 ? "-" : "+") + String(repeating: "0", count: max(0, digits - whole.count)) + whole
                + "." + String(repeating: "0", count: 4 - part.count) + part
        }
        return degrees(place.latitude, digits: 2) + degrees(place.longitude, digits: 3) + "/"
    }

    /// The transform from the stored picture to the upright one.
    static func transform(_ options: Options) -> CGAffineTransform {
        let width = CGFloat(options.width), height = CGFloat(options.height)
        switch options.rotation {
        case 90: return CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: height, ty: 0)
        case 180: return CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: width, ty: height)
        case 270: return CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: width)
        default: return .identity
        }
    }

    // MARK: - Picture

    /// Draws and appends every frame.
    private static func appendVideo(to receiver: sending AVAssetWriterInput.SampleBufferReceiver, options: Options) async throws {
        let count = max(1, Int((options.duration * Double(options.framesPerSecond)).rounded()))
        for index in 0 ..< count {
            try Task.checkCancellation()
            try await receiver.append(try frame(index, of: count, options: options))
        }
        receiver.finish()
    }

    /// One frame of the landscape.
    private static func frame(
        _ index: Int, of count: Int, options: Options
    ) throws -> CMReadySampleBuffer<CMSampleBuffer.DynamicContent> {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, options.width, options.height, kCVPixelFormatType_32BGRA, [
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ] as CFDictionary, &made)
        guard let buffer = made else { throw Failure() }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer), width: options.width, height: options.height, bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { throw Failure() }
        // Draw upright, from the top left corner, into the stored orientation.
        context.translateBy(x: 0, y: CGFloat(options.height))
        context.scaleBy(x: 1, y: -1)
        context.concatenate(transform(options).inverted())
        let upright = CGRect(x: 0, y: 0, width: options.width, height: options.height).applying(transform(options))
        draw(in: context, size: upright.size, progress: Double(index) / Double(max(1, count - 1)))

        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: buffer, formatDescriptionOut: &format)
        guard let format else { throw Failure() }
        let scale = CMTimeScale(options.framesPerSecond)
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: scale), presentationTimeStamp: CMTime(value: CMTimeValue(index), timescale: scale),
            decodeTimeStamp: .invalid
        )
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: nil, imageBuffer: buffer, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample
        )
        guard let sample else { throw Failure() }
        // The frame is drawn and nothing else keeps it.
        nonisolated(unsafe) let finished = sample
        return CMReadySampleBuffer(unsafeBuffer: finished)
    }

    /// Draws the sky, the sun, three hills and a lake, upright.
    private static func draw(in context: CGContext, size: CGSize, progress: Double) {
        let width = size.width, height = size.height
        let bands: [(CGFloat, CGFloat, CGFloat)] = [
            (0.36, 0.56, 0.80), (0.47, 0.65, 0.84), (0.60, 0.74, 0.87), (0.74, 0.82, 0.88), (0.88, 0.87, 0.84), (0.96, 0.88, 0.76),
        ]
        for (index, color) in bands.enumerated() {
            context.setFillColor(red: color.0, green: color.1, blue: color.2, alpha: 1)
            let top = height * 0.62 * CGFloat(index) / CGFloat(bands.count)
            context.fill(CGRect(x: 0, y: top, width: width, height: height))
        }
        let radius = min(width, height) * 0.09
        context.setFillColor(red: 1, green: 0.93, blue: 0.70, alpha: 1)
        context.fillEllipse(in: CGRect(
            x: width * (0.12 + 0.66 * progress) - radius, y: height * (0.30 - 0.10 * sin(progress * .pi)) - radius,
            width: radius * 2, height: radius * 2
        ))
        let hills: [(base: CGFloat, rise: CGFloat, waves: CGFloat, shift: CGFloat, color: (CGFloat, CGFloat, CGFloat))] = [
            (0.58, 0.16, 1.6, 0.4, (0.49, 0.60, 0.68)), (0.66, 0.12, 2.3, 1.9, (0.33, 0.50, 0.50)), (0.74, 0.08, 3.1, 3.3, (0.20, 0.39, 0.33)),
        ]
        for hill in hills {
            context.setFillColor(red: hill.color.0, green: hill.color.1, blue: hill.color.2, alpha: 1)
            context.beginPath()
            context.move(to: CGPoint(x: 0, y: height))
            for step in 0 ... 48 {
                let x = CGFloat(step) / 48
                context.addLine(to: CGPoint(x: x * width, y: height * (hill.base - hill.rise * (0.5 + 0.5 * sin(x * hill.waves * .pi + hill.shift)))))
            }
            context.addLine(to: CGPoint(x: width, y: height))
            context.fillPath()
        }
        context.setFillColor(red: 0.38, green: 0.58, blue: 0.68, alpha: 1)
        context.fill(CGRect(x: 0, y: height * 0.82, width: width, height: height * 0.18))
        context.setFillColor(red: 0.70, green: 0.82, blue: 0.86, alpha: 1)
        for line in 0 ..< 5 {
            let shift = CGFloat((progress * 0.6 + Double(line) * 0.23).truncatingRemainder(dividingBy: 1))
            context.fill(CGRect(x: shift * width, y: height * (0.85 + 0.028 * CGFloat(line)), width: width * 0.16, height: max(1, height * 0.004)))
        }
    }

    // MARK: - Sound

    /// The pitch in hertz at a time: every half second has its own, so that a test can tell which
    /// part of a sample it hears.
    static func pitch(at seconds: Double) -> Double {
        300 + 100 * (seconds * 2).rounded(.down)
    }

    /// Appends a soft tone.
    private static func appendAudio(to receiver: sending AVAssetWriterInput.SampleBufferReceiver?, options: Options) async throws {
        guard let receiver else { return }
        let rate = 44_100
        var description = AudioStreamBasicDescription(
            mSampleRate: Double(rate), mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0
        )
        var made: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(
            allocator: nil, asbd: &description, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil,
            formatDescriptionOut: &made
        )
        guard let format = made else { throw Failure() }
        let total = Int(options.duration * Double(rate))
        var position = 0
        while position < total {
            try Task.checkCancellation()
            let count = min(4096, total - position)
            var data = Data(capacity: count * 2)
            for index in position ..< position + count {
                let seconds = Double(index) / Double(rate)
                let value = Int16(3000 * sin(2 * .pi * pitch(at: seconds) * seconds))
                withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
            }
            let block = try blockBuffer(data)
            var sample: CMSampleBuffer?
            CMAudioSampleBufferCreateReadyWithPacketDescriptions(
                allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: count,
                presentationTimeStamp: CMTime(value: CMTimeValue(position), timescale: CMTimeScale(rate)), packetDescriptions: nil,
                sampleBufferOut: &sample
            )
            guard let sample else { throw Failure() }
            try await receiver.append(CMReadySampleBuffer(unsafeBuffer: sample))
            position += count
        }
        receiver.finish()
    }

    // MARK: - Captions and timed metadata

    /// The description of a 3GPP timed text track ('tx3g').
    private static func captionFormat() throws -> CMFormatDescription {
        var data = Data()
        func append(_ value: UInt32) { withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) } }
        append(64)
        data.append(contentsOf: Array("tx3g".utf8))
        data.append(Data(count: 6))
        data.append(contentsOf: [0, 1])
        append(0)
        data.append(contentsOf: [1, 0xFF, 0, 0, 0, 0])
        data.append(Data(count: 8))
        data.append(contentsOf: [0, 0, 0, 0, 0, 1, 0, 18, 0xFF, 0xFF, 0xFF, 0xFF])
        append(18)
        data.append(contentsOf: Array("ftab".utf8))
        data.append(contentsOf: [0, 1, 0, 1, 5])
        data.append(contentsOf: Array("Arial".utf8))
        var format: CMTextFormatDescription?
        let status = data.withUnsafeBytes { bytes in
            CMTextFormatDescriptionCreateFromBigEndianTextDescriptionData(
                allocator: nil, bigEndianTextDescriptionData: bytes.bindMemory(to: UInt8.self).baseAddress!, size: data.count, flavor: nil,
                mediaType: kCMMediaType_Subtitle, formatDescriptionOut: &format
            )
        }
        guard status == noErr, let format else { throw Failure() }
        return format
    }

    /// Appends the captions, with empty samples between them.
    private static func appendCaptions(to receiver: sending AVAssetWriterInput.SampleBufferReceiver?, options: Options) async throws {
        guard let receiver else { return }
        let format = try captionFormat()
        var position = 0.0
        var samples: [Caption] = []
        for caption in options.captions.sorted(by: { $0.start < $1.start }) {
            if caption.start > position { samples.append(Caption("", start: position, end: caption.start)) }
            samples.append(caption)
            position = caption.end
        }
        if position < options.duration { samples.append(Caption("", start: position, end: options.duration)) }
        for caption in samples {
            let text = Data(caption.text.utf8.prefix(Int(UInt16.max)))
            var data = withUnsafeBytes(of: UInt16(text.count).bigEndian) { Data($0) }
            data.append(text)
            var timing = CMSampleTimingInfo(
                duration: time(caption.end) - time(caption.start), presentationTimeStamp: time(caption.start), decodeTimeStamp: .invalid
            )
            var size = data.count
            var sample: CMSampleBuffer?
            CMSampleBufferCreateReady(
                allocator: nil, dataBuffer: try blockBuffer(data), formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 1,
                sampleTimingArray: &timing, sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample
            )
            guard let sample else { throw Failure() }
            try await receiver.append(CMReadySampleBuffer(unsafeBuffer: sample))
        }
        receiver.finish()
    }

    /// The identifier of the values in the timed metadata track.
    private static let timedIdentifier = "mdta/com.apple.quicktime.video-orientation"

    /// The description of the timed metadata track.
    private static func timedMetadataFormat() throws -> CMFormatDescription {
        var format: CMMetadataFormatDescription?
        CMMetadataFormatDescriptionCreateWithMetadataSpecifications(
            allocator: nil, metadataType: kCMMetadataFormatType_Boxed, metadataSpecifications: [[
                kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier as String: timedIdentifier,
                kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType as String: kCMMetadataBaseDataType_SInt16 as String,
            ]] as CFArray, formatDescriptionOut: &format
        )
        guard let format else { throw Failure() }
        return format
    }

    /// Appends one value for each second.
    private static func appendTimedMetadata(to receiver: sending AVAssetWriterInput.MetadataReceiver?, options: Options) async throws {
        guard let receiver else { return }
        var start = 0.0
        while start < options.duration {
            let item = AVMutableMetadataItem()
            item.identifier = AVMetadataIdentifier(timedIdentifier)
            item.dataType = kCMMetadataBaseDataType_SInt16 as String
            item.value = NSNumber(value: Int16(start) + 1)
            let end = min(start + 1, options.duration)
            try await receiver.append(AVTimedMetadataGroup(items: [item], timeRange: CMTimeRange(start: time(start), end: time(end))))
            start = end
        }
        receiver.finish()
    }

    /// A block buffer with a copy of `data`.
    private static func blockBuffer(_ data: Data) throws -> CMBlockBuffer {
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: data.count, blockAllocator: nil, customBlockSource: nil, offsetToData: 0,
            dataLength: data.count, flags: 0, blockBufferOut: &block
        )
        guard let block else { throw Failure() }
        let status = data.withUnsafeBytes { bytes in
            CMBlockBufferReplaceDataBytes(with: bytes.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: data.count)
        }
        guard status == noErr else { throw Failure() }
        return block
    }
}
#endif
