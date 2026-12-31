// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// KISS framing as an RNode radio uses it: one command byte and its value between two frame ends.
///
/// The same bytes travel over Bluetooth LE, over TCP and over a serial port.
public enum KISS {
    static let frameEnd: UInt8 = 0xC0
    static let escape: UInt8 = 0xDB
    static let escapedFrameEnd: UInt8 = 0xDC
    static let escapedEscape: UInt8 = 0xDD

    /// One frame received from the radio, without framing and escapes.
    public struct Frame: Sendable, Equatable {
        /// The command byte.
        public let command: UInt8
        /// The value of the command; empty when the frame carried none.
        public let value: Data

        /// Creates a frame.
        public init(command: UInt8, value: Data) {
            self.command = command
            self.value = value
        }
    }

    /// Frames one command. The value is escaped; the command byte must not be a reserved byte,
    /// and no command of an RNode is one.
    public static func frame(command: UInt8, value: Data) -> Data {
        var out = Data(capacity: value.count + 8)
        out.append(frameEnd)
        out.append(command)
        for byte in value {
            switch byte {
            case frameEnd:
                out.append(escape)
                out.append(escapedFrameEnd)
            case escape:
                out.append(escape)
                out.append(escapedEscape)
            default:
                out.append(byte)
            }
        }
        out.append(frameEnd)
        return out
    }

    /// Rebuilds frames from a byte stream that arrives in chunks of arbitrary size.
    ///
    /// A frame that is too long, or that holds an escape byte followed by anything but its two
    /// valid codes, is dropped as a whole: a shortened packet would only waste work above.
    public struct Deframer: Sendable {
        /// Longest accepted value of a frame, in bytes: the longest packet an RNode carries.
        public static let maximumValueLength = 508

        private enum Position {
            /// Between two frames: everything up to the next frame end is ignored.
            case outside
            /// After a frame end, before the command byte.
            case atCommand
            /// In the value of `command`.
            case inValue
            /// In a frame that is dropped, up to its frame end.
            case dropping
        }

        private var position = Position.outside
        private var command: UInt8 = 0
        private var value = Data()
        private var escaping = false

        /// Creates an empty deframer.
        public init() {}

        /// Appends the received bytes and returns the frames they complete.
        public mutating func feed(_ chunk: Data) -> [Frame] {
            var frames: [Frame] = []
            for byte in chunk {
                if byte == KISS.frameEnd {
                    let endsPacket = position == .inValue && command == RNodeCommand.data.rawValue
                    if position == .inValue, !escaping {
                        frames.append(Frame(command: command, value: value))
                    }
                    // Like the reference: the end of a packet only closes it, the end of any
                    // other frame may also open the next one.
                    position = endsPacket ? .outside : .atCommand
                    value = Data()
                    escaping = false
                    continue
                }
                switch position {
                case .outside, .dropping:
                    break
                case .atCommand:
                    command = byte
                    position = .inValue
                case .inValue:
                    append(byte)
                }
            }
            return frames
        }

        /// Adds one byte to the value of the current frame, or drops the frame.
        private mutating func append(_ byte: UInt8) {
            var byte = byte
            if escaping {
                escaping = false
                switch byte {
                case KISS.escapedFrameEnd: byte = KISS.frameEnd
                case KISS.escapedEscape: byte = KISS.escape
                default:
                    position = .dropping
                    return
                }
            } else if byte == KISS.escape {
                escaping = true
                return
            }
            guard value.count < Self.maximumValueLength else {
                position = .dropping
                return
            }
            value.append(byte)
        }
    }
}
