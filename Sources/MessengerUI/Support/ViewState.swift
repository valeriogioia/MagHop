// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import SwiftUI

/// The `State` property wrapper under a name that cannot be mistaken for a macro.
///
/// The macOS 27 SDK also declares `@State` as a macro, and the plugin that
/// expands it ships with Xcode but not with the Command Line Tools. A type alias
/// always resolves to the property wrapper, so the package builds with either.
/// Replace `@ViewState` with `@State` once every build host has Xcode.
typealias ViewState<Value> = SwiftUI.State<Value>
