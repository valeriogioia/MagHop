// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// The name and version this library reports to other Reticulum nodes.
///
/// This is the one place where they are defined: the tunnel synthesis that `RNSKit` sends on
/// every new TCP connection (`TunnelSynthesis`) carries them, so a node running the Python
/// reference (RNS 1.6.1 and later) shows them in `rnstatus`.
public enum RNSKitInfo {
    /// The implementation name. The reference accepts only ASCII letters and digits here
    /// (`RNS.Discovery.InterfaceAnnounceHandler.sanitize_name`).
    public static let implementationName = "RNSKit"
    /// The version of the library, as dot-separated numbers (`RNS.Discovery.version_tuple`).
    public static let version = "0.1.0"
}
