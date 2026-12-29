// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// The size and the type of a file, from one system call.
///
/// The rows of a conversation ask for them while they are built, so while it scrolls.
/// `FileManager.attributesOfItem(atPath:)` also reads the owner, the group and the extended
/// attributes, which takes much longer.
struct FileStatus: Equatable {
    /// The size in bytes.
    let size: Int
    /// Whether it is a regular file: not a folder and not a symbolic link.
    let isRegularFile: Bool

    /// Reads the status of what is at `url`, without following a symbolic link; nil when nothing
    /// is there.
    init?(at url: URL) {
        var status = stat()
        guard url.isFileURL, lstat(url.path, &status) == 0 else { return nil }
        size = Int(status.st_size)
        isRegularFile = status.st_mode & S_IFMT == S_IFREG
    }
}
