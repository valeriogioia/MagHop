// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CryptoKit
import Foundation
import RNSKit
import Testing

@Suite("RNS token")
struct TokenTests {
    @Test("Tokens are byte for byte those of the reference and decrypt back")
    func referenceTokens() throws {
        let fixture = try LXMFFixture.load()
        #expect(fixture.versions.rns == "1.6.2")
        #expect(fixture.tokens.count >= 8)
        for vector in fixture.tokens {
            let token = try Token(key: try bytes(vector.key))
            let plaintext = try bytes(vector.plaintext)
            let expected = try bytes(vector.token)
            #expect(token.encrypt(plaintext, iv: try bytes(vector.iv)) == expected, "token \(vector.name)")
            #expect(try token.decrypt(expected) == plaintext, "decryption of \(vector.name)")
            #expect(try token.decrypt(offsetSlice(expected)) == plaintext, "decryption of a slice of \(vector.name)")
            #expect((expected.count - Token.overhead) % 16 == 0)
            #expect(expected.count - Token.overhead > plaintext.count)
        }
    }

    @Test("Random initialization vectors give different tokens that decrypt to the same plaintext")
    func randomTokens() throws {
        let token = try Token(key: Data((0 ..< 64).map { UInt8($0) }))
        let plaintext = Data("hello".utf8)
        let first = token.encrypt(plaintext)
        let second = token.encrypt(plaintext)
        #expect(first != second)
        #expect(try token.decrypt(first) == plaintext)
        #expect(try token.decrypt(second) == plaintext)
    }

    @Test("Keys of the wrong length are refused")
    func invalidKeys() {
        for length in [0, 16, 31, 33, 48, 63, 65, 128] {
            #expect(throws: Token.Error.invalidKey) {
                try Token(key: Data(count: length))
            }
        }
    }

    @Test("Altered, truncated, and foreign tokens are refused without trapping")
    func tamperedTokens() throws {
        let vector = try #require(try LXMFFixture.load().tokens.first { $0.name == "aes256_seventeen" })
        let token = try Token(key: try bytes(vector.key))
        let valid = try bytes(vector.token)
        for offset in 0 ..< valid.count {
            #expect(throws: Token.Error.authenticationFailed) {
                try token.decrypt(flipping(valid, at: offset))
            }
        }
        for length in 0 ... 32 {
            #expect(throws: Token.Error.invalidToken) {
                try token.decrypt(valid.prefix(length))
            }
        }
        for length in 33 ..< valid.count {
            #expect(throws: (any Error).self) {
                try token.decrypt(valid.prefix(length))
            }
        }
        let other = try Token(key: Data(repeating: 0x42, count: 64))
        #expect(throws: Token.Error.authenticationFailed) {
            try other.decrypt(valid)
        }
    }

    @Test("Authentic tokens with a bad layout or bad padding are refused like the reference refuses them")
    func malformedAuthenticTokens() throws {
        let key = Data((0 ..< 64).map { UInt8(255 - $0) })
        let token = try Token(key: key)
        /// Builds a token with a valid HMAC over arbitrary bytes.
        func signed(_ body: Data) -> Data {
            let code = HMAC<SHA256>.authenticationCode(for: body, using: SymmetricKey(data: key.prefix(32)))
            return body + Data(code)
        }
        // Only an initialization vector, no ciphertext.
        #expect(throws: Token.Error.invalidToken) { try token.decrypt(signed(Data(count: 16))) }
        // Ciphertext that is not a whole number of blocks.
        #expect(throws: Token.Error.invalidToken) { try token.decrypt(signed(Data(count: 16 + 15))) }
        // A whole block whose last plaintext byte is above 16: invalid padding for the reference too.
        let iv = Data(count: 16)
        var found = false
        for seed in 0 ..< 64 where !found {
            let block = Data((0 ..< 16).map { UInt8(truncatingIfNeeded: $0 &* 7 &+ seed) })
            let candidate = signed(iv + block)
            if (try? token.decrypt(candidate)) == nil {
                found = true
                #expect(throws: Token.Error.invalidToken) { try token.decrypt(candidate) }
            }
        }
        #expect(found)
        // Random authentic tokens never trap.
        var generator = SeededGenerator(seed: 7)
        for _ in 0 ..< 200 {
            let length = Int.random(in: 0 ... 80, using: &generator)
            let body = Data((0 ..< length).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
            _ = try? token.decrypt(signed(body))
        }
    }
}
