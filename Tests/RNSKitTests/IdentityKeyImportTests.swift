// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit
import Testing

/// The vectors of `tools/gen_vectors.py --identity-files` (RNS 1.6.2).
private struct IdentityFileVectors: Decodable {
    struct Vector: Decodable {
        let name: String
        let file: String
        let hex: String
        let base32: String
        let base64: String
        let base64Urlsafe: String
        let publicKey: String
        let identityHash: String
        let lxmfDelivery: String
    }

    let identityFiles: [Vector]

    /// Reads the vectors from the test bundle.
    static func load() throws -> IdentityFileVectors {
        let url = try #require(Bundle.module.url(forResource: "identity_file_vectors", withExtension: "json", subdirectory: "Fixtures"))
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(IdentityFileVectors.self, from: Data(contentsOf: url))
    }
}

@Suite("Identity key import")
struct IdentityKeyImportTests {
    /// The first vector's file bytes.
    private func sampleKey() throws -> Data {
        try #require(Data(hex: try IdentityFileVectors.load().identityFiles[0].file))
    }

    @Test("Files written by RNS.Identity.to_file give the reference identity hash and lxmf.delivery address")
    func referenceFiles() throws {
        let vectors = try IdentityFileVectors.load().identityFiles
        #expect(vectors.count >= 3)
        for vector in vectors {
            let file = try #require(Data(hex: vector.file))
            #expect(file.count == 64, "\(vector.name)")
            let key = try IdentityKeyImport.parse(file)
            #expect(key.encoding == .binary, "\(vector.name)")
            #expect(key.identity.privateKey == file, "\(vector.name)")
            #expect(key.identity.publicKey.hex == vector.publicKey, "\(vector.name)")
            #expect(key.identity.hash.hex == vector.identityHash, "\(vector.name)")
            #expect(key.identity.destinationHash(for: .lxmfDelivery).hex == vector.lxmfDelivery, "\(vector.name)")
        }
    }

    @Test("Hex, Base32 and Base64 text of the same bytes give the same identity")
    func textEncodings() throws {
        for vector in try IdentityFileVectors.load().identityFiles {
            let cases: [(String, IdentityKeyEncoding)] = [
                (vector.hex, .hexadecimal),
                (vector.hex.uppercased(), .hexadecimal),
                (vector.base32, .base32),
                (vector.base32.lowercased(), .base32),
                (String(vector.base32.prefix { $0 != "=" }), .base32),
                (vector.base64, .base64),
                (vector.base64Urlsafe, .base64),
                (String(vector.base64.prefix { $0 != "=" }), .base64),
            ]
            for (text, encoding) in cases {
                let key = try IdentityKeyImport.parse(Data(text.utf8))
                #expect(key.encoding == encoding, "\(vector.name) \(encoding)")
                #expect(key.identity.destinationHash(for: .lxmfDelivery).hex == vector.lxmfDelivery, "\(vector.name) \(encoding)")
            }
        }
    }

    @Test("Whitespace, line breaks and a byte order mark around encoded text are ignored")
    func whitespace() throws {
        let vector = try IdentityFileVectors.load().identityFiles[0]
        let wrapped = "\u{FEFF}  " + vector.hex.prefix(64) + "\r\n" + vector.hex.dropFirst(64) + "\n\n"
        #expect(try IdentityKeyImport.parse(Data(wrapped.utf8)).identity.hash.hex == vector.identityHash)
        let spaced = vector.base32.map { String($0) }.joined(separator: " ")
        #expect(try IdentityKeyImport.parse(Data(spaced.utf8)).identity.hash.hex == vector.identityHash)
    }

    @Test("Empty, whitespace-only and oversized files are refused")
    func emptyAndOversized() {
        #expect(throws: IdentityKeyImportError.empty) { try IdentityKeyImport.parse(Data()) }
        #expect(throws: IdentityKeyImportError.empty) { try IdentityKeyImport.parse(Data(" \n\t ".utf8)) }
        let large = Data(repeating: 0x41, count: IdentityKeyImport.maximumFileSize + 1)
        #expect(throws: IdentityKeyImportError.tooLarge(IdentityKeyImport.maximumFileSize + 1)) {
            try IdentityKeyImport.parse(large)
        }
    }

    @Test("Binary files of any other length are refused with their length")
    func binaryLengths() throws {
        let key = try sampleKey()
        for length in [1, 32, 63, 65, 96, 128] {
            var data = Data(repeating: 0xFF, count: length)
            data.replaceSubrange(0..<min(length, 64), with: key.prefix(length))
            data[0] = 0xFF  // Never valid UTF-8 as a first byte.
            #expect(throws: IdentityKeyImportError.invalidLength(length)) { try IdentityKeyImport.parse(data) }
        }
    }

    @Test("Text that is not a 64-byte key in a known encoding is refused")
    func unrecognizedText() throws {
        let vector = try IdentityFileVectors.load().identityFiles[0]
        let texts = [
            "Groceries: rice, lentils",
            String(vector.hex.dropLast(2)),            // 63 bytes of hex
            vector.hex + "00",                          // 65 bytes of hex
            String(vector.base64.dropLast(4)),          // a shorter Base64 key
            "zz" + vector.hex.dropFirst(2),             // not hexadecimal
            "1" + vector.base32.dropFirst(),            // a digit outside the Base32 alphabet
            vector.hex.prefix(64) + "é" + vector.hex.dropFirst(64),
        ]
        for text in texts {
            #expect(throws: IdentityKeyImportError.unrecognizedFormat, "\(text.prefix(12))") {
                try IdentityKeyImport.parse(Data(text.utf8))
            }
        }
    }

    @Test("Damaged encodings are refused: stray padding, mixed alphabets, nonzero unused bits")
    func invalidEncodings() throws {
        let vector = try IdentityFileVectors.load().identityFiles[0]
        let base64 = String(vector.base64.prefix { $0 != "=" })
        let base32 = String(vector.base32.prefix { $0 != "=" })
        // The last character carries unused bits; setting them makes the text non-canonical.
        let lastBase64 = base64.last!
        let alphabet64 = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/")
        let index64 = alphabet64.firstIndex(of: lastBase64)!
        let noisy64 = base64.dropLast() + String(alphabet64[index64 | 0x01])
        let alphabet32 = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        let index32 = alphabet32.firstIndex(of: base32.last!)!
        let noisy32 = base32.dropLast() + String(alphabet32[index32 | 0x01])
        let mixed = String(vector.base64.prefix(10)) + "-_" + String(vector.base64.dropFirst(12))
        let texts = [
            String(noisy64),
            String(noisy32),
            base64.prefix(40) + "=" + base64.dropFirst(40) + "=",
            mixed.contains("+") || mixed.contains("/") ? mixed : "+" + mixed.dropFirst(),
        ]
        for text in texts {
            #expect(throws: IdentityKeyImportError.invalidEncoding, "\(text.prefix(12))") {
                try IdentityKeyImport.parse(Data(text.utf8))
            }
        }
    }

    @Test("Keys with an all-zero half are refused as publicly known")
    func weakKeys() throws {
        let key = try sampleKey()
        #expect(throws: IdentityKeyImportError.weakKey) { try IdentityKeyImport.parse(Data(count: 64)) }
        #expect(throws: IdentityKeyImportError.weakKey) { try IdentityKeyImport.parse(Data(count: 32) + key.suffix(32)) }
        #expect(throws: IdentityKeyImportError.weakKey) { try IdentityKeyImport.parse(key.prefix(32) + Data(count: 32)) }
        #expect(throws: IdentityKeyImportError.weakKey) {
            try IdentityKeyImport.parse(Data(String(repeating: "0", count: 128).utf8))
        }
    }

    @Test("Validation derives both key pairs and keeps the key layout")
    func validation() throws {
        let identity = Identity()
        let validated = try IdentityKeyImport.validate(identity.privateKey)
        #expect(validated == identity)
        #expect(throws: IdentityKeyImportError.invalidLength(63)) {
            try IdentityKeyImport.validate(identity.privateKey.prefix(63))
        }
    }

    @Test("Reading a file applies the size bound before parsing")
    func readFile() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("rnskit-import-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let key = try sampleKey()
        let file = directory.appendingPathComponent("identity")
        try key.write(to: file)
        #expect(try IdentityKeyImport.read(contentsOf: file).identity.privateKey == key)

        let large = directory.appendingPathComponent("large")
        try Data(repeating: 0x30, count: 100_000).write(to: large)
        #expect(throws: IdentityKeyImportError.tooLarge(IdentityKeyImport.maximumFileSize + 1)) {
            try IdentityKeyImport.read(contentsOf: large)
        }
        #expect(throws: IdentityKeyImportError.unreadable) {
            try IdentityKeyImport.read(contentsOf: directory.appendingPathComponent("missing"))
        }
    }

    @Test("An identity saved with IdentityFile.save reads back and is never overwritten")
    func saveIdentityFile() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("rnskit-save-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("ours.key").path
        let key = try IdentityKeyImport.parse(try sampleKey())
        try IdentityFile.save(key.identity, at: path)
        #expect(try IdentityFile.load(at: path) == key.identity)
        #expect(IdentityFile.permissions(at: path).map { $0 & 0o777 } == 0o600)
        #expect(throws: IdentityFileError.self) { try IdentityFile.save(Identity(), at: path) }
        #expect(try IdentityFile.load(at: path) == key.identity)
    }

    @Test("Random bytes never crash the parser", arguments: 0..<4)
    func fuzz(seed: Int) {
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<500 {
            let length = Int.random(in: 0...200, using: &generator)
            let data = Data((0..<length).map { _ in UInt8.random(in: 0...255, using: &generator) })
            _ = try? IdentityKeyImport.parse(data)
            let text = String((0..<length).map { _ in "0123456789abcdefABCDEF=+/-_ \n".randomElement()! })
            _ = try? IdentityKeyImport.parse(Data(text.utf8))
        }
    }

    @Test("Descriptions never contain the key")
    func descriptions() throws {
        let key = try IdentityKeyImport.parse(try sampleKey())
        #expect(!String(describing: key).contains(key.identity.privateKey.hex))
        #expect(!String(describing: key).contains(key.identity.privateKey.prefix(8).hex))
    }
}

@Suite("Pasted identity keys")
struct PastedIdentityKeyTests {
    /// A fixed public test key, never a user's.
    static let key = Data((1...64).map { UInt8($0) })

    @Test("128 hex digits and standard Base64, padded or not, give the same identity")
    func acceptsHexAndBase64() throws {
        let expected = try Identity(privateKey: Self.key)
        let base64 = Self.key.base64EncodedString()
        let cases: [(String, IdentityKeyEncoding)] = [
            (Self.key.hex, .hexadecimal),
            (Self.key.hex.uppercased(), .hexadecimal),
            (base64, .base64),
            (String(base64.dropLast(2)), .base64),
            ("\n" + base64.prefix(40) + " \n" + base64.dropFirst(40) + "\n", .base64),
        ]
        for (text, encoding) in cases {
            let parsed = try IdentityKeyImport.parsePasted(text)
            #expect(parsed.identity == expected)
            #expect(parsed.encoding == encoding)
        }
    }

    @Test("Base32, URL-safe Base64, public addresses and other text are refused")
    func refusesOtherText() throws {
        let identity = try Identity(privateKey: Self.key)
        let urlSafe = Self.key.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        let refused = [
            "",
            "   \n",
            identity.destinationHash(for: .lxmfDelivery).hex,
            identity.hash.hex,
            String(repeating: "A", count: 103),
            urlSafe.contains("-") || urlSafe.contains("_") ? urlSafe : "-" + urlSafe.dropFirst(),
            String(Self.key.hex.dropLast()),
            Self.key.hex + "00",
            "zz" + Self.key.hex.dropFirst(2),
        ]
        for text in refused {
            #expect(throws: IdentityKeyImportError.self) { try IdentityKeyImport.parsePasted(text) }
        }
    }

    @Test("Oversized pastes are refused before decoding, and weak keys stay refused")
    func refusesOversizedAndWeak() {
        let huge = String(repeating: "a", count: IdentityKeyImport.maximumPastedLength + 1)
        #expect(throws: IdentityKeyImportError.tooLarge(huge.utf8.count)) { try IdentityKeyImport.parsePasted(huge) }
        #expect(throws: IdentityKeyImportError.weakKey) {
            try IdentityKeyImport.parsePasted(String(repeating: "0", count: 128))
        }
    }

    @Test("Misplaced padding and nonzero unused bits are damaged encodings")
    func refusesDamagedBase64() {
        let base64 = Self.key.base64EncodedString()
        #expect(throws: IdentityKeyImportError.invalidEncoding) {
            try IdentityKeyImport.parsePasted("=" + base64.dropLast())
        }
        // The last character carries 4 unused bits: "x" (110001) sets one of them.
        let damaged = String(base64.dropLast(3)) + "x=="
        #expect(throws: IdentityKeyImportError.invalidEncoding) { try IdentityKeyImport.parsePasted(damaged) }
    }
}
