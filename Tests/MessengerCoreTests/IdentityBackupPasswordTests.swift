// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

@Suite("Identity backup password")
struct IdentityBackupPasswordTests {
    /// User-perceived characters of several kinds, each of which counts once.
    static let characters: [(String, String)] = [
        ("ASCII", "a"),
        ("emoji with skin tone", "👍🏽"),
        ("family ZWJ sequence", "👨‍👩‍👧‍👦"),
        ("flag", "🇮🇹"),
        ("keycap", "1️⃣"),
        ("combining acute", "e\u{301}"),
        ("stacked combining marks", "a\u{301}\u{308}\u{323}"),
        ("Hangul jamo", "\u{1100}\u{1161}\u{11A8}"),
    ]

    @Test("Eleven user-perceived characters are too short, twelve are enough", arguments: characters)
    func minimumLength(name: String, character: String) {
        let eleven = String(repeating: character, count: 11)
        let twelve = String(repeating: character, count: 12)
        #expect(BackupPassword.length(of: eleven) == 11, "\(name)")
        #expect(BackupPassword.length(of: twelve) == 12, "\(name)")
        #expect(!BackupPassword.isLongEnough(eleven), "\(name)")
        #expect(BackupPassword.isLongEnough(twelve), "\(name)")
        #expect(BackupPassword.check(password: eleven, confirmation: eleven).missingCharacters == 1)
        #expect(BackupPassword.check(password: twelve, confirmation: twelve).canContinue)
    }

    @Test("Mixed characters are counted as graphemes, not bytes or scalars")
    func mixed() {
        let password = "Pa👨‍👩‍👧‍👦s🇮🇹e\u{301}1️⃣ x!?"
        #expect(password.utf8.count > 12)
        #expect(password.unicodeScalars.count > 12)
        #expect(BackupPassword.length(of: password) == 11)
        #expect(!BackupPassword.isLongEnough(password))
        #expect(BackupPassword.isLongEnough(password + "\u{301}") == false)
        #expect(BackupPassword.isLongEnough(password + "z"))
        #expect(!BackupPassword.isLongEnough(""))
    }

    @Test("Writing a backup applies the same rule")
    func writeRule() throws {
        let identity = Identity()
        #expect(throws: IdentityBackupError.passwordTooShort) {
            try IdentityBackup.makeBackup(of: identity, password: String(repeating: "e\u{301}", count: 11))
        }
        let file = try IdentityBackup.makeBackup(of: identity, password: String(repeating: "e\u{301}", count: 12))
        #expect(try IdentityBackup.restore(file, password: String(repeating: "\u{E9}", count: 12)).identity == identity)
    }

    @Test("The confirmation must match exactly, up to canonical equivalence")
    func matching() {
        #expect(BackupPassword.matches("orbit lantern 42", confirmation: "orbit lantern 42"))
        #expect(!BackupPassword.matches("orbit lantern 42", confirmation: "Orbit lantern 42"))
        #expect(!BackupPassword.matches("orbit lantern 42", confirmation: "orbit lantern 42 "))
        #expect(!BackupPassword.matches("orbit lantern 42", confirmation: ""))
        #expect(BackupPassword.matches("caf\u{E9} caf\u{E9} 2026", confirmation: "cafe\u{301} cafe\u{301} 2026"))
        #expect(!BackupPassword.matches("ﬁ ligature 2026", confirmation: "fi ligature 2026"))
    }

    @Test("The form check tells which field needs correction")
    func formCheck() {
        let empty = BackupPassword.check(password: "", confirmation: "")
        #expect(!empty.isLongEnough)
        #expect(!empty.showsMismatch)
        #expect(!empty.canContinue)
        #expect(empty.missingCharacters == 12)

        let typing = BackupPassword.check(password: "orbit lantern 42", confirmation: "")
        #expect(typing.isLongEnough)
        #expect(!typing.showsMismatch)
        #expect(!typing.canContinue)

        let mismatch = BackupPassword.check(password: "orbit lantern 42", confirmation: "orbit lantern 4")
        #expect(mismatch.showsMismatch)
        #expect(!mismatch.canContinue)

        let short = BackupPassword.check(password: "short", confirmation: "short")
        #expect(!short.isLongEnough)
        #expect(!short.showsMismatch)
        #expect(!short.canContinue)
        #expect(short.missingCharacters == 7)

        let ready = BackupPassword.check(password: "orbit lantern 42", confirmation: "orbit lantern 42")
        #expect(ready.canContinue)
        #expect(ready.length == BackupPassword.minimumLength)
    }

    @Test("Key material is the NFC form in UTF-8, without trimming or case folding")
    func keyMaterial() {
        #expect(BackupPassword.keyMaterial(for: "e\u{301}") == [0xC3, 0xA9])
        #expect(BackupPassword.keyMaterial(for: " Ab ") == Array(" Ab ".utf8))
        #expect(BackupPassword.keyMaterial(for: "ﬁ") == Array("ﬁ".utf8))
    }

    @Test("Zeroing clears buffers in place")
    func zeroing() {
        var bytes: [UInt8] = [1, 2, 3]
        bytes.secureZero()
        #expect(bytes == [0, 0, 0])
        var data = Data([4, 5, 6])
        data.secureZero()
        #expect(data == Data(count: 3))
        var slice = Data([7, 8, 9, 10]).dropFirst()
        slice.secureZero()
        #expect(Array(slice) == [0, 0, 0])
    }
}
