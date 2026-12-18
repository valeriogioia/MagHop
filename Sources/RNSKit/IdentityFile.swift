// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// Problems with the identity file.
public enum IdentityFileError: Error, Equatable, CustomStringConvertible {
    /// The file exists but cannot be read. Carries the reason.
    case unreadable(String)
    /// The file does not hold a 64-byte private key. Carries its length.
    case invalidContents(Int)
    /// The file cannot be created or written. Carries the reason.
    case cannotCreate(String)

    /// A readable description of the problem.
    public var description: String {
        switch self {
        case .unreadable(let reason):
            return "cannot read the identity file: \(reason)"
        case .invalidContents(let length):
            return "the identity file holds \(length) bytes, not a 64-byte private key; it was left untouched"
        case .cannotCreate(let reason):
            return "cannot create the identity file: \(reason)"
        }
    }
}

/// Reads and creates identity files in the format of the reference
/// (`RNS.Identity.to_file`): the 64 bytes of the private key, nothing else.
public enum IdentityFile {
    /// Loads the identity stored at `path`, or creates a new one and stores it
    /// there with permissions 0600 when the file does not exist.
    ///
    /// An existing file is never overwritten, even when its contents are not valid.
    /// - Returns: The identity, and true when it was created by this call.
    public static func loadOrCreate(at path: String) throws -> (Identity, created: Bool) {
        if FileManager.default.fileExists(atPath: path) {
            return (try load(at: path), false)
        }
        let identity = Identity()
        try create(identity, at: path)
        // Read it back, so that a run never announces an identity it could not reuse.
        let stored = try load(at: path)
        guard stored == identity else {
            throw IdentityFileError.cannotCreate("the file read back differs from the identity written")
        }
        return (identity, true)
    }

    /// Stores `identity` in a new file at `path` with permissions 0600, then reads it back.
    ///
    /// Never overwrites: fails with `cannotCreate` when the file already exists.
    public static func save(_ identity: Identity, at path: String) throws {
        try create(identity, at: path)
        guard try load(at: path) == identity else {
            throw IdentityFileError.cannotCreate("the file read back differs from the identity written")
        }
    }

    /// Reads the private key stored at `path`.
    public static func load(at path: String) throws -> Identity {
        let data: Data
        do {
            data = try Data(contentsOf: URL(fileURLWithPath: path))
        } catch {
            throw IdentityFileError.unreadable(error.localizedDescription)
        }
        guard data.count == Identity.keyLength, let identity = try? Identity(privateKey: data) else {
            throw IdentityFileError.invalidContents(data.count)
        }
        return identity
    }

    /// Permission bits of the file at `path`, or nil when they cannot be read.
    public static func permissions(at path: String) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: path))?[.posixPermissions] as? Int
    }

    /// Writes the private key of `identity` to a new file at `path`, readable
    /// and writable by the owner only. Fails when the file already exists.
    private static func create(_ identity: Identity, at path: String) throws {
        let descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard descriptor >= 0 else {
            throw IdentityFileError.cannotCreate(String(cString: strerror(errno)))
        }
        defer { close(descriptor) }
        // The umask can only remove bits; set the mode explicitly anyway.
        guard fchmod(descriptor, 0o600) == 0 else {
            throw IdentityFileError.cannotCreate(String(cString: strerror(errno)))
        }
        let bytes = [UInt8](identity.privateKey)
        var written = 0
        while written < bytes.count {
            let result = bytes[written...].withUnsafeBytes { buffer in
                write(descriptor, buffer.baseAddress, buffer.count)
            }
            guard result > 0 else {
                throw IdentityFileError.cannotCreate(String(cString: strerror(errno)))
            }
            written += result
        }
        guard fsync(descriptor) == 0 else {
            throw IdentityFileError.cannotCreate(String(cString: strerror(errno)))
        }
    }
}
