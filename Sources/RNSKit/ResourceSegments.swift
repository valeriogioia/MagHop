// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// Data to send as a resource, cut into the segments the reference uses
/// (`RNS.Resource` with data larger than `Resource.MAX_EFFICIENT_SIZE`).
///
/// The payload is the metadata, when there is some (3-byte big-endian length,
/// then the MessagePack bytes), followed by the data. The first segment
/// carries the first `ResourceTransfer.maximumEfficientSize` bytes of the
/// payload, metadata included, and every other segment the next ones, so all
/// segments but the last are full. Data that fits one segment gives one segment.
public struct ResourceSegments: Sendable, Equatable {
    /// The metadata and the data, as one payload.
    public let payload: Data
    /// Whether the payload starts with metadata.
    public let hasMetadata: Bool

    /// Size of the whole payload, metadata included ("d" of every advertisement).
    public var totalSize: Int { payload.count }
    /// Number of segments.
    public var count: Int { ResourceTransfer.segmentCount(totalSize: payload.count) }

    /// Cuts data and optional metadata into segments.
    ///
    /// - Parameters:
    ///   - data: The data, not empty.
    ///   - metadata: Optional metadata, packed with MessagePack in front of the data.
    /// - Throws: `ResourceSender.PreparationError.invalidSize` when the data is
    ///   empty or the payload is larger than `ResourceTransfer.maximumSegmentedSize`,
    ///   `invalidMetadata` when the metadata cannot be encoded, is larger than
    ///   `ResourceTransfer.maximumMetadataSize`, or does not fit in the first segment of a split resource.
    public init(data: Data, metadata: MsgPackValue? = nil) throws(ResourceSender.PreparationError) {
        var payload = Data()
        if let metadata {
            guard let packed = try? MsgPack.encode(metadata), packed.count <= ResourceTransfer.maximumMetadataSize else {
                throw .invalidMetadata
            }
            payload.append(UInt8(truncatingIfNeeded: packed.count >> 16))
            payload.append(UInt8(truncatingIfNeeded: packed.count >> 8))
            payload.append(UInt8(truncatingIfNeeded: packed.count))
            payload.append(packed)
        }
        let metadataSize = payload.count
        guard !data.isEmpty, metadataSize + data.count <= ResourceTransfer.maximumSegmentedSize else {
            throw .invalidSize(metadataSize + data.count)
        }
        // The reference reads MAX_EFFICIENT_SIZE - metadata size bytes of data into the first segment.
        if metadataSize + data.count > ResourceTransfer.maximumEfficientSize, metadataSize >= ResourceTransfer.maximumEfficientSize {
            throw .invalidMetadata
        }
        payload.append(Data(data))
        self.payload = payload
        hasMetadata = metadata != nil
    }

    /// The payload of one segment: the bytes the segment's resource hash and proof are computed over.
    ///
    /// - Parameter index: Index of the segment, from 1 to `count`.
    /// - Returns: The bytes, empty when the index is out of range.
    public func payload(ofSegment index: Int) -> Data {
        guard index >= 1, index <= count else { return Data() }
        let start = (index - 1) * ResourceTransfer.maximumEfficientSize
        let end = min(start + ResourceTransfer.maximumEfficientSize, payload.count)
        return Data(payload[(payload.startIndex + start) ..< (payload.startIndex + end)])
    }
}
