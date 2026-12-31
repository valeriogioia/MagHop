// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// The public status extension that this app and some other LXMF clients append to the application data of their
/// `lxmf.delivery` announces, as its fourth element:
///
///     [name, ceil(stamp cost), [0x00], [1, capabilities (uint), {"s": status (str)}]]
///
/// The Python reference puts the exact stamp cost, a float, at the same index
/// (`[name, ceil(cost), [0x00], cost]`), and older versions announce two or three elements. Only
/// an array whose first element is the integer 1, whose second is a non-negative integer and
/// whose third is a map with the key `"s"` is read as a status: a number there is never taken
/// for one. The status is a msgpack str (a bin is accepted too) of valid UTF-8, sanitized by
/// `LXMFPersonalStatus.sanitizeReceived(_:)`: NUL removed, CR, LF and tab turned into spaces,
/// trimmed, rejected over 50 bytes. An empty status means the owner
/// cleared it. An announce without the extension says nothing: what was heard before still counts.
///
/// This app writes the same form (`appDataElement`), with 0 for the capabilities, and only for an
/// owner who shares the status with everyone.
public enum PublicStatusExtension: Sendable, Equatable {
    /// No status extension: a two-, three- or four-element form without one (the Python float).
    case absent
    /// A status extension that does not validate: it is ignored.
    case invalid
    /// The owner cleared the status.
    case cleared
    /// The owner's public status, sanitized.
    case text(String)

    /// The version of the extension this parser reads, its first element.
    public static let extensionVersion: Int64 = 1
    /// The key of the status in the extension's map.
    public static let statusKey = "s"
    /// Largest application data looked at: an announce never carries more.
    static let maximumAppDataLength = 1024

    /// The fourth element of our own application data: nil for none, and for a text that a reader
    /// would refuse. A clear is an empty text.
    var appDataElement: MsgPackValue? {
        let status: String
        switch self {
        case .absent, .invalid: return nil
        case .cleared: status = ""
        case .text(let text):
            guard !text.isEmpty, text.utf8.count <= LXMFPersonalStatus.maximumLength else { return nil }
            status = text
        }
        return .array([
            .int(Self.extensionVersion), .int(0), .map([MsgPackPair(key: .string(Self.statusKey), value: .string(status))]),
        ])
    }

    /// Reads the status of `lxmf.delivery` application data without the stamp trailer
    /// (`Announce.appDataWithoutStamp`).
    public static func parse(appData: Data) -> PublicStatusExtension {
        guard let first = appData.first, (0x90...0x9f).contains(first) || first == 0xdc else { return .absent }
        guard appData.count <= maximumAppDataLength, let fields = (try? MsgPack.decode(appData))?.arrayValue else {
            return .invalid
        }
        guard fields.count >= 4, case .array(let items) = fields[3] else { return .absent }
        guard items.count >= 3, items[0] == .int(extensionVersion), let capabilities = items[1].intValue, capabilities >= 0,
              case .map(let pairs) = items[2] else { return .invalid }
        let key = Data(statusKey.utf8)
        guard let value = pairs.first(where: { $0.key.bytesValue == key })?.value else { return .invalid }
        let bytes: Data
        switch value {
        case .string(let text): bytes = Data(text.utf8)
        case .binary(let data): bytes = data
        default: return .invalid
        }
        switch LXMFPersonalStatus.sanitizeReceived(bytes) {
        case .none: return .invalid
        case .cleared: return .cleared
        case .text(let text): return .text(text)
        }
    }
}

extension Announce {
    /// The public status extension of an `lxmf.delivery` announce (see `PublicStatusExtension`);
    /// `.absent` for every other aspect.
    public var publicStatus: PublicStatusExtension {
        guard aspect == .lxmfDelivery else { return .absent }
        return PublicStatusExtension.parse(appData: appDataWithoutStamp)
    }
}
