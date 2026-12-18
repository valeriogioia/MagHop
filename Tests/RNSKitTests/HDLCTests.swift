// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit
import Testing

@Suite("HDLC framing")
struct HDLCTests {
    /// Feeds `stream` to a new deframer in the given chunks and returns every frame.
    private func deframe(_ chunks: [Data]) -> [Data] {
        var deframer = HDLC.Deframer()
        var frames: [Data] = []
        for chunk in chunks {
            frames.append(contentsOf: deframer.feed(chunk))
        }
        return frames
    }

    /// Returns the reference payloads that a receiver must deliver, in order.
    /// The empty payload is framed as two flags and carries nothing.
    private func deliverablePayloads(_ vectors: Vectors) throws -> [Data] {
        try vectors.hdlc.map { try bytes($0.payload) }.filter { !$0.isEmpty }
    }

    /// Returns every reference frame concatenated as one stream.
    private func referenceStream(_ vectors: Vectors) throws -> Data {
        try vectors.hdlc.reduce(into: Data()) { $0.append(try bytes($1.framed)) }
    }

    @Test("frame() produces the bytes the Python TCP interface sends")
    func frameMatchesReference() throws {
        let vectors = try Vectors.load()
        #expect(vectors.hdlc.count >= 10)
        for vector in vectors.hdlc {
            let framed = HDLC.frame(try bytes(vector.payload))
            #expect(framed.hex == vector.framed, "frame of \(vector.name)")
        }
    }

    @Test("frame() accepts a slice whose first index is not zero")
    func frameAcceptsSlices() throws {
        let vectors = try Vectors.load()
        for vector in vectors.hdlc {
            let framed = HDLC.frame(offsetSlice(try bytes(vector.payload)))
            #expect(framed.hex == vector.framed, "frame of \(vector.name)")
        }
    }

    @Test("Deframing a reference frame returns its payload")
    func deframeReferenceFrames() throws {
        let vectors = try Vectors.load()
        for vector in vectors.hdlc {
            let payload = try bytes(vector.payload)
            let frames = deframe([try bytes(vector.framed)])
            #expect(frames == (payload.isEmpty ? [] : [payload]), "deframe of \(vector.name)")
        }
    }

    @Test("Deframing works when the stream arrives one byte at a time")
    func deframeByteByByte() throws {
        let vectors = try Vectors.load()
        let stream = try referenceStream(vectors)
        let frames = deframe(stream.map { Data([$0]) })
        #expect(frames == (try deliverablePayloads(vectors)))
    }

    @Test("Deframing works for random chunk boundaries")
    func deframeRandomSplits() throws {
        let vectors = try Vectors.load()
        let stream = [UInt8](try referenceStream(vectors))
        let expected = try deliverablePayloads(vectors)
        for seed in 0 ..< 200 {
            var generator = SeededGenerator(seed: UInt64(seed))
            let maxChunk = [1, 2, 3, 7, 64, 500][seed % 6]
            var chunks: [Data] = []
            var offset = 0
            while offset < stream.count {
                let length = min(Int.random(in: 1 ... maxChunk, using: &generator), stream.count - offset)
                chunks.append(Data(stream[offset ..< offset + length]))
                offset += length
                // Empty reads must be harmless.
                if Int.random(in: 0 ..< 8, using: &generator) == 0 {
                    chunks.append(Data())
                }
            }
            #expect(deframe(chunks) == expected, "seed \(seed)")
        }
    }

    @Test("Several frames in one chunk are all returned, in order")
    func severalFramesInOneChunk() throws {
        let vectors = try Vectors.load()
        #expect(deframe([try referenceStream(vectors)]) == (try deliverablePayloads(vectors)))
    }

    @Test("Frames that share a single flag between them are all returned")
    func framesSharingFlags() throws {
        let vectors = try Vectors.load()
        let payloads = try deliverablePayloads(vectors)
        var stream = Data([0x7E])
        for payload in payloads {
            // Drop the opening flag: the closing flag of the previous frame opens this one.
            stream.append(HDLC.frame(payload).dropFirst())
        }
        #expect(deframe([stream]) == payloads)
    }

    @Test("A chunk fed as a slice with a non-zero first index is read correctly")
    func deframeAcceptsSlices() throws {
        let vectors = try Vectors.load()
        #expect(deframe([offsetSlice(try referenceStream(vectors))]) == (try deliverablePayloads(vectors)))
    }

    @Test("Garbage before the first flag is ignored")
    func garbageBeforeFirstFlag() throws {
        let payload = Data("after the noise".utf8)
        let noises: [Data] = [
            Data([0x00]),
            Data("line noise".utf8),
            Data([0x7D]),
            Data([0x7D, 0x5E, 0x7D, 0x5D, 0x7D]),
            Data((0 ... 255).map { UInt8($0) }.filter { $0 != 0x7E }),
        ]
        for noise in noises {
            #expect(deframe([noise + HDLC.frame(payload)]) == [payload], "noise \(noise.hex.prefix(16))")
            #expect(deframe([noise, HDLC.frame(payload)]) == [payload], "split noise \(noise.hex.prefix(16))")
        }
    }

    @Test("An escape byte left pending by garbage does not corrupt the next frame")
    func pendingEscapeIsResetByFlag() throws {
        // An aborted frame that ends in an escape byte, then a frame that starts with 0x5E.
        let payload = Data([0x5E, 0x01, 0x02])
        let frames = deframe([Data([0x7E, 0x41, 0x7D]), HDLC.frame(payload)])
        #expect(frames.last == payload)
    }

    @Test("Consecutive flags produce no empty frames")
    func consecutiveFlags() throws {
        let payload = Data("payload".utf8)
        let flags = Data(repeating: 0x7E, count: 9)
        #expect(deframe([flags]).isEmpty)
        #expect(deframe([flags + HDLC.frame(payload) + flags + HDLC.frame(payload) + flags]) == [payload, payload])
        #expect(deframe(Array(repeating: Data([0x7E]), count: 20)).isEmpty)
        #expect(deframe([HDLC.frame(Data())]).isEmpty)
    }

    @Test("A frame is delivered only once its closing flag arrives")
    func incompleteFrameIsHeld() throws {
        let payload = Data("held back".utf8)
        let framed = HDLC.frame(payload)
        var deframer = HDLC.Deframer()
        #expect(deframer.feed(framed.dropLast()).isEmpty)
        #expect(deframer.feed(Data()).isEmpty)
        #expect(deframer.feed(Data([0x7E])) == [payload])
        // The closing flag has already been consumed: nothing is delivered twice.
        #expect(deframer.feed(Data([0x7E])).isEmpty)
    }

    @Test("A frame of exactly maxFrameLength bytes is delivered")
    func largestFrameIsDelivered() throws {
        var generator = SeededGenerator(seed: 7)
        let payload = generator.data(count: HDLC.Deframer.maxFrameLength)
        let frames = deframe([HDLC.frame(payload)])
        #expect(frames.count == 1)
        #expect(frames.first == payload)
    }

    @Test("A frame larger than maxFrameLength is dropped and the next frame is delivered")
    func oversizedFrameIsDropped() throws {
        let next = Data("next frame".utf8)
        let last = Data("last frame".utf8)
        for excess in [1, 2, 4096] {
            let oversized = Data(repeating: 0x41, count: HDLC.Deframer.maxFrameLength + excess)
            var deframer = HDLC.Deframer()
            var frames = deframer.feed(Data([0x7E]))
            // Feed the oversized body in pieces, as a socket would deliver it.
            var offset = 0
            while offset < oversized.count {
                let end = min(offset + 65536, oversized.count)
                frames.append(contentsOf: deframer.feed(oversized[offset ..< end]))
                offset = end
            }
            frames.append(contentsOf: deframer.feed(Data([0x7E])))
            #expect(frames.isEmpty, "oversized frame with \(excess) extra bytes must not be delivered")
            #expect(deframer.feed(HDLC.frame(next)) == [next], "recovery after \(excess) extra bytes")
            #expect(deframer.feed(HDLC.frame(last)) == [last])
        }
    }

    @Test("An endless stream without flags does not accumulate and does not block later frames")
    func endlessStreamWithoutClosingFlag() throws {
        let payload = Data("still alive".utf8)
        var deframer = HDLC.Deframer()
        var frames = deframer.feed(Data([0x7E]))
        let block = Data(repeating: 0x55, count: 1 << 18)
        for _ in 0 ..< 10 {
            frames.append(contentsOf: deframer.feed(block))
        }
        #expect(frames.isEmpty)
        #expect(deframer.feed(HDLC.frame(payload)).last == payload)
    }

    @Test("Random payloads survive a frame and deframe round trip")
    func randomRoundTrip() throws {
        var generator = SeededGenerator(seed: 42)
        var stream = Data()
        var payloads: [Data] = []
        for _ in 0 ..< 300 {
            let length = Int.random(in: 1 ... 600, using: &generator)
            // A small alphabet makes flag and escape bytes very frequent.
            let alphabet: [UInt8] = [0x7E, 0x7D, 0x5E, 0x5D, 0x20, 0x00, 0xFF]
            let payload = Data((0 ..< length).map { _ in alphabet.randomElement(using: &generator)! })
            let framed = HDLC.frame(payload)
            #expect(framed.first == 0x7E)
            #expect(framed.last == 0x7E)
            #expect(!framed.dropFirst().dropLast().contains(0x7E), "the body of a frame never contains a flag")
            payloads.append(payload)
            stream.append(framed)
        }
        #expect(deframe([stream]) == payloads)
        #expect(deframe(stream.map { Data([$0]) }) == payloads)
    }
}
