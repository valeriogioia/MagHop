// swift-tools-version: 6.2
// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import PackageDescription

let package = Package(
    name: "MagHop",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "RNSKit", targets: ["RNSKit"]),
        .library(name: "Phase0UI", targets: ["Phase0UI"]),
        .library(name: "MessengerCore", targets: ["MessengerCore"]),
        .library(name: "MessengerUI", targets: ["MessengerUI"]),
    ],
    targets: [
        // Reticulum protocol implementation. Must not depend on any UI framework.
        .target(name: "RNSKit"),
        // Phase 0 SwiftUI screens, shared by the iOS app and the Mac preview.
        .target(name: "Phase0UI", dependencies: ["RNSKit"]),
        // Messaging engine and app storage for the MVP. No UI framework.
        .target(name: "MessengerCore", dependencies: ["RNSKit"]),
        // MVP app screens and view models (SwiftUI), used by the iOS app.
        .target(name: "MessengerUI", dependencies: ["MessengerCore", "RNSKit"]),
        // Command-line tool that listens to a node and prints what it receives.
        .executableTarget(name: "rnsprobe", dependencies: ["RNSKit"]),
        // Command-line tool that sends one stamped lxmf.delivery announce to a node and listens.
        .executableTarget(name: "rnsannounce", dependencies: ["RNSKit"]),
        // Command-line tool that sends one LXMF message by opportunistic delivery and listens for the proof.
        .executableTarget(name: "rnssend", dependencies: ["RNSKit"]),
        // Command-line tool that answers link requests and receives LXMF messages over links.
        .executableTarget(name: "rnsreceive", dependencies: ["RNSKit"]),
        // Command-line driver of the messaging engine: connects, announces, sends and receives messages.
        .executableTarget(name: "messengerctl", dependencies: ["MessengerCore", "RNSKit"]),
        // Drives the real engine and app model through traffic scenarios, against local test servers.
        .executableTarget(name: "netrate", dependencies: ["MessengerCore", "RNSKit"]),
        // Mac preview of the Phase 0 screens, used until the iOS project exists.
        .executableTarget(name: "Phase0Mac", dependencies: ["Phase0UI"]),
        .testTarget(
            name: "RNSKitTests",
            dependencies: ["RNSKit"],
            resources: [.copy("Fixtures")]
        ),
        .testTarget(
            name: "MessengerCoreTests",
            dependencies: ["MessengerCore", "RNSKit"],
            resources: [.copy("Fixtures")]
        ),
        .testTarget(name: "MessengerUITests", dependencies: ["MessengerUI"]),
    ]
)
