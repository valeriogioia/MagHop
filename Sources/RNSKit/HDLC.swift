// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// Simplified HDLC framing used by the Reticulum TCP interfaces.
public enum HDLC {
    static let flag: UInt8 = 0x7E
    static let escape: UInt8 = 0x7D
    static let escapeMask: UInt8 = 0x20

    /// Wraps a packet between two flags, escaping the reserved bytes.
    public static func frame(_ payload: Data) -> Data {
        var out = Data(capacity: payload.count + 8)
        out.append(flag)
        for byte in payload {
            if byte == escape || byte == flag {
                out.append(escape)
                out.append(byte ^ escapeMask)
            } else {
                out.append(byte)
            }
        }
        out.append(flag)
        return out
    }

    /// Rebuilds frames from a TCP stream that arrives in chunks of arbitrary size.
    public struct Deframer: Sendable {
        /// The frame in progress is discarded when it grows beyond this size: no packet is
        /// longer than the largest link MTU MagHop agrees to, and the reference drops frames
        /// above the MTU of the interface as well (`TCPInterface.check_frame_len`).
        public static let maxFrameLength = LinkRequest.maximumMTU

        /// Number of empty frames received so far: two flags with nothing
        /// between them (`7E 7E`), where the first flag did not close a frame.
        ///
        /// An empty frame carries no packet, so `feed(_:)` never returns it.
        /// Some nodes send one periodically as a keepalive, and this counter
        /// is how a caller can observe them. The flag that follows a delivered
        /// frame is taken as the opening flag of the next frame, so two frames
        /// sent back to back (`7E a 7E 7E b 7E`) are not counted as an empty
        /// frame between them.
        public private(set) var emptyFrameCount = 0

        private var buffer = Data()
        private var inFrame = false
        private var escaping = false
        /// True while the most recent byte was a flag.
        private var previousByteWasFlag = false
        /// True when the most recent flag closed a frame (delivered or empty),
        /// so that an immediately following flag opens a new frame.
        private var lastFlagClosedFrame = false

        /// Creates an empty deframer.
        public init() {}

        /// Appends the received bytes and returns the frames they complete.
        ///
        /// Empty frames are not returned. They are counted in `emptyFrameCount`.
        public mutating func feed(_ chunk: Data) -> [Data] {
            var frames: [Data] = []
            for byte in chunk {
                if byte == HDLC.flag {
                    // A flag closes the current frame and opens the next one.
                    if inFrame, !buffer.isEmpty {
                        frames.append(buffer)
                        lastFlagClosedFrame = true
                    } else if inFrame, previousByteWasFlag, !lastFlagClosedFrame {
                        // Two flags in a row, and the first one only opened a frame.
                        emptyFrameCount += 1
                        lastFlagClosedFrame = true
                    } else {
                        lastFlagClosedFrame = false
                    }
                    buffer = Data()
                    inFrame = true
                    escaping = false
                    previousByteWasFlag = true
                } else if inFrame {
                    previousByteWasFlag = false
                    if escaping {
                        buffer.append(byte ^ HDLC.escapeMask)
                        escaping = false
                    } else if byte == HDLC.escape {
                        escaping = true
                    } else {
                        buffer.append(byte)
                    }
                    if buffer.count > Self.maxFrameLength {
                        buffer = Data()
                        inFrame = false
                        escaping = false
                    }
                }
            }
            return frames
        }
    }
}
