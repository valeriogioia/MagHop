// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
@testable import MessengerUI
import Testing

@MainActor
@Suite("Import screenshot states")
struct ImportScreenshotTests {
    /// An address that no sample key derives.
    private let mockAddress = Data(repeating: 0x99, count: 16)

    /// The import of `screenshot` after it was applied, replacing the mock identity.
    private func applied(_ screenshot: ImportScreenshot, ownKey: Data? = nil) -> IdentityImport {
        let flow = IdentityImport(replacing: screenshot.currentAddress(own: mockAddress, ownKey: ownKey))
        screenshot.apply(to: flow, ownKey: ownKey)
        return flow
    }

    /// Each problem state reaches its own screen, through the import's real checks.
    @Test func problemStatesReachTheirScreens() {
        #expect(applied(.invalidFile).step == .problem(.invalidFile))
        #expect(applied(.unreadableKey).step == .problem(.unreadableKey))
        #expect(applied(.encryptedBackup).step == .problem(.encryptedBackup))
        #expect(applied(.duplicate).step == .problem(.duplicate))
    }

    /// Without the mock identity's key the duplicate compares the sample key with itself; the
    /// other states keep the identity in use.
    @Test func duplicateWithoutTheOwnKeyUsesTheSampleAddress() throws {
        let sample = try #require(ImportScreenshot.sampleAddress)
        #expect(ImportScreenshot.duplicate.currentAddress(own: mockAddress, ownKey: nil) == sample)
        #expect(ImportScreenshot.duplicate.currentAddress(own: mockAddress, ownKey: Data([1])) == mockAddress)
        #expect(ImportScreenshot.replace.currentAddress(own: mockAddress, ownKey: nil) == mockAddress)
        #expect(applied(.replace).step == .review)
    }

    /// No problem state keeps key material.
    @Test func problemStatesHoldNoKey() {
        for screenshot in [ImportScreenshot.invalidFile, .unreadableKey, .encryptedBackup, .duplicate] {
            let flow = applied(screenshot)
            #expect(flow.summary == nil)
            #expect(!flow.canInstall)
        }
    }
}
