// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// The bodies of the `/get` requests a client sends to a propagation node to
/// download its messages, and of the node's responses (LXMF 1.3.2,
/// `LXMRouter.request_messages_from_propagation_node`, `message_list_response`,
/// `message_get_response`, and the node side `message_get_request`).
///
/// A sync runs over a link to the node's `lxmf.propagation` destination, after
/// the client has identified itself on the link with its identity:
///
/// 1. `list`: the request data `[nil, nil]`. The node answers with the transient
///    IDs of the messages it holds for the client's `lxmf.delivery` destination,
///    smallest message first.
/// 2. `download`: `[wants, haves, limit]`. The node deletes the `haves` (messages
///    the client already holds) and answers with the `wants` it holds, each as
///    `lxmf_data` without its stamp, as many as fit `limit` kilobytes.
/// 3. `purge`: `[nil, haves]` with the transient IDs of the downloaded messages,
///    which the node then deletes. The answer is an empty list.
///
/// Instead of a list, the node answers with an error code
/// (`ErrorCode.noIdentity` when the link is not identified, `noAccess` when
/// the node does not serve this identity) or with nil after an internal error.
///
/// These are the `data` element of a link request (`RNS.Link.request` sends
/// `[time, pathHash, data]`) and the `response` element of the answer
/// (`[requestID, response]`). Nothing here does I/O.
public enum LXMFPropagationSync {
    /// The request path (`LXMPeer.MESSAGE_GET_PATH`).
    public static let path = "/get"
    /// Truncated SHA-256 of `path`, as a link request carries it.
    public static let pathHash = RNSHash.truncated(Data(path.utf8))
    /// Transfer limit the reference client sends, in kilobytes (`LXMRouter.DELIVERY_LIMIT`).
    public static let defaultTransferLimit = 1000.0
    /// Length of a transient ID.
    public static let transientIDLength = 32

    /// Error codes of propagation nodes (`LXMPeer.ERROR_*`).
    public enum ErrorCode: UInt8, Sendable, Equatable, CaseIterable {
        /// The link is not identified.
        case noIdentity = 0xF0
        /// The node does not serve this identity.
        case noAccess = 0xF1
        /// A peering key is invalid (node to node).
        case invalidKey = 0xF3
        /// The request data is malformed.
        case invalidData = 0xF4
        /// A deposited message has an invalid propagation stamp.
        case invalidStamp = 0xF5
        /// The node is busy (node to node).
        case throttled = 0xF6
        /// Not found.
        case notFound = 0xFD
        /// Timed out.
        case timeout = 0xFE
    }

    /// A `/get` request.
    public enum Request: Sendable, Equatable {
        /// Asks for the transient IDs of our messages: `[nil, nil]`.
        case list
        /// Asks for the `wants`, and lets the node delete the `haves`:
        /// `[wants, haves, transferLimit]`. A nil limit is left out.
        case download(wants: [Data], haves: [Data], transferLimit: Double?)
        /// Lets the node delete messages we received: `[nil, haves]`.
        case purge(haves: [Data])

        /// Why request data was not read.
        public enum ParseError: Error, Sendable, Equatable {
            /// Not an array of two or three elements of the expected types.
            case malformed
        }

        /// The request data as a MessagePack value.
        public var value: MsgPackValue {
            switch self {
            case .list:
                return .array([.null, .null])
            case .download(let wants, let haves, let limit):
                var items: [MsgPackValue] = [Self.list(wants), Self.list(haves)]
                if let limit {
                    items.append(Self.number(limit))
                }
                return .array(items)
            case .purge(let haves):
                return .array([.null, Self.list(haves)])
            }
        }

        /// The request data packed alone, as the reference packs it inside the request.
        public func packed() throws -> Data {
            try MsgPack.encode(value)
        }

        /// Reads request data as a node does (`message_get_request`). Values that
        /// are not 32-byte binaries are dropped from the lists. The data is untrusted.
        public init(value: MsgPackValue) throws(ParseError) {
            guard let items = value.arrayValue, items.count >= 2 else { throw .malformed }
            let wants = items[0]
            let haves = items[1]
            if wants == .null, haves == .null {
                self = .list
                return
            }
            guard wants == .null || wants.arrayValue != nil, haves == .null || haves.arrayValue != nil else {
                throw .malformed
            }
            let haveIDs = LXMFPropagationSync.transientIDs(haves.arrayValue ?? [])
            if wants == .null {
                self = .purge(haves: haveIDs)
                return
            }
            let limit = items.count >= 3 ? PythonNumber.float(items[2]) : nil
            self = .download(wants: LXMFPropagationSync.transientIDs(wants.arrayValue ?? []), haves: haveIDs, transferLimit: limit)
        }

        /// A list of binary values.
        private static func list(_ items: [Data]) -> MsgPackValue {
            .array(items.map { .binary(Data($0)) })
        }

        /// A limit as the reference writes it: an integer when it is whole, otherwise a double.
        private static func number(_ value: Double) -> MsgPackValue {
            if value.isFinite, value == value.rounded(), abs(value) < 9e15 {
                return .int(Int64(value))
            }
            return .double(value)
        }
    }

    /// Why a response was not usable.
    public enum ResponseError: Error, Sendable, Equatable {
        /// The node answered with an error code.
        case node(ErrorCode)
        /// The node answered with an integer that is not a known error code.
        case unknownCode(Int64)
        /// The node answered with nil: it failed to build a response.
        case noResponse
        /// The response is not a list.
        case malformed
    }

    /// Reads the response to `Request.list`: the transient IDs the node holds
    /// for us, in the node's order. Elements that are not 32-byte binaries are dropped.
    public static func parseList(_ response: MsgPackValue) -> Result<[Data], ResponseError> {
        switch response {
        case .array(let items):
            return .success(transientIDs(items))
        default:
            return .failure(error(response))
        }
    }

    /// Reads the response to `Request.download`: the downloaded messages, each
    /// `lxmf_data` to open with `LXMFPropagationDownload.open`. Elements that
    /// are not binary are dropped. Nil, which the reference client treats as
    /// no messages, gives an empty list.
    public static func parseMessages(_ response: MsgPackValue) -> Result<[Data], ResponseError> {
        switch response {
        case .array(let items):
            return .success(items.compactMap(\.binaryValue))
        case .null:
            return .success([])
        default:
            return .failure(error(response))
        }
    }

    /// The download request that follows a list response, as `message_list_response` builds it.
    ///
    /// Every listed message we already have goes to `haves` (unless
    /// `retainOnNode`), every other one to `wants`, up to `maxMessages`.
    ///
    /// - Parameters:
    ///   - listed: The transient IDs from `parseList`.
    ///   - have: Tells whether we already hold a message, by transient ID.
    ///   - maxMessages: Most messages to ask for, or nil for all.
    ///   - retainOnNode: True to leave the messages we have on the node.
    ///   - transferLimit: Most kilobytes the node may send in the response.
    /// - Returns: The request, or nil when the list is empty and the sync is complete.
    public static func planDownload(
        listed: [Data],
        have: (Data) -> Bool,
        maxMessages: Int? = nil,
        retainOnNode: Bool = false,
        transferLimit: Double? = defaultTransferLimit
    ) -> Request? {
        guard !listed.isEmpty else { return nil }
        var wants: [Data] = []
        var haves: [Data] = []
        for transientID in listed {
            if have(transientID) {
                if !retainOnNode {
                    haves.append(transientID)
                }
            } else if maxMessages.map({ wants.count < $0 }) ?? true {
                wants.append(transientID)
            }
        }
        return .download(wants: wants, haves: haves, transferLimit: transferLimit)
    }

    /// The purge request that follows a download response, as `message_get_response`
    /// builds it: the transient IDs of every downloaded message.
    public static func purge(after downloaded: [Data]) -> Request {
        .purge(haves: downloaded.map { RNSHash.full(Data($0)) })
    }

    /// Reads the link packet a node sends when it refuses a deposit
    /// (`[ERROR_INVALID_STAMP]`, `propagation_transfer_signalling_packet`).
    /// Returns the error code, or nil when the packet is not such a signal.
    public static func depositRejection(_ data: Data) -> ErrorCode? {
        guard let items = (try? MsgPack.decode(Data(data)))?.arrayValue, let first = items.first,
              let code = first.intValue, let byte = UInt8(exactly: code) else {
            return nil
        }
        return ErrorCode(rawValue: byte)
    }

    /// The 32-byte binary values of a list.
    static func transientIDs(_ items: [MsgPackValue]) -> [Data] {
        items.compactMap { item in
            guard let bytes = item.binaryValue, bytes.count == transientIDLength else { return nil }
            return bytes
        }
    }

    /// The error a response that is not a list stands for.
    private static func error(_ response: MsgPackValue) -> ResponseError {
        switch response {
        case .null:
            return .noResponse
        case .int(let code):
            if let byte = UInt8(exactly: code), let known = ErrorCode(rawValue: byte) {
                return .node(known)
            }
            return .unknownCode(code)
        default:
            return .malformed
        }
    }
}
