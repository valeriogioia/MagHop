// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import Testing

@Suite("File inspection")
struct FileInspectionTests {
    /// A ZIP file as far as the inspection looks: the signature, then the names inside.
    private static func zip(_ names: String...) -> Data {
        Data([0x50, 0x4B, 0x03, 0x04]) + Data(names.joined(separator: "\u{1}").utf8)
    }

    private static let pdf = Data("%PDF-1.7\n1 0 obj\n%%EOF\n".utf8)
    private static let machO = Data([0xCF, 0xFA, 0xED, 0xFE]) + Data(count: 60)
    /// A Windows program: "MZ" and, at 0x40, "PE".
    private static let windows: Data = {
        var bytes = Data(count: 0x60)
        bytes.replaceSubrange(0 ..< 2, with: [0x4D, 0x5A])
        bytes[0x3C] = 0x40
        bytes.replaceSubrange(0x40 ..< 0x44, with: [0x50, 0x45, 0, 0])
        return bytes
    }()
    private static let profile = Data("""
    <?xml version="1.0"?><plist><dict><key>PayloadType</key><string>Configuration</string>\
    <key>PayloadIdentifier</key><string>example</string></dict></plist>
    """.utf8)

    @Test("A passive type is named only when the bytes agree")
    func passive() {
        func type(_ name: String, _ data: Data) -> FileType {
            let found = FileInspection(name: name, data: data)
            #expect(found.risks.isEmpty, "\(name)")
            return found.type
        }
        #expect(type("Trail map.pdf", Self.pdf) == .pdf)
        #expect(type("Trail map.pdf", Data("hello".utf8)) == .file)
        #expect(type("notes.txt", Data("Bring water.\n".utf8)) == .plainText)
        #expect(type("notes.txt", Data([0, 1, 2])) == .file)
        #expect(type("Lake weekend.docx", Self.zip("[Content_Types].xml", "word/document.xml")) == .wordDocument)
        #expect(type("Lake weekend.docx", Data("hello".utf8)) == .file)
        #expect(type("Lake weekend.docx", Self.zip("readme")) == .file)
        #expect(type("old.doc", Data([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1])) == .wordDocument)
        #expect(type("North ridge.gpx", Data("<?xml version=\"1.0\"?><gpx></gpx>".utf8)) == .gpxTrack)
        #expect(type("North ridge.gpx", Data("ridge".utf8)) == .file)
        #expect(type("docs.zip", Self.zip("a.txt")) == .zipArchive)
        #expect(type("clip.mp4", Data([0, 0, 0, 0x18]) + Data("ftypisom0000".utf8)) == .video)
        #expect(type("page.html", Data("<html><script>1</script></html>".utf8)) == .file)
        #expect(type("no extension", Data("hello".utf8)) == .file)
        #expect(type("", Data()) == .file)
        // The bytes win over a wrong name.
        #expect(type("picture.jpg", Self.pdf) == .pdf)
    }

    @Test("The last extension decides, whatever stands before it")
    func names() {
        func check(_ name: String, _ type: FileType, _ risk: FileRisk) {
            let found = FileInspection(name: name, data: Data("x".utf8))
            #expect(found.type == type && found.risks == [risk], "\(name): \(found)")
        }
        check("photo.jpg.app", .application, .application)
        check("photo.jpg.APP", .application, .application)
        check("photo.jpg.app ", .application, .application)
        check("Build route.sh", .shellScript, .script)
        check("run.command", .shellScript, .script)
        check("tool.py", .script, .script)
        check("site.webloc", .script, .script)
        for ext in ["inetloc", "ftploc", "afploc", "mailloc", "vncloc", "fileloc", "url", "lnk", "shortcut"] {
            check("share.\(ext)", .script, .script)
        }
        check("setup.pkg", .installer, .installer)
        check("disk.dmg", .installer, .installer)
        for ext in ["dmgpart", "udif", "img", "IMG", "iso", "cdr", "dvdr", "toast", "sparseimage", "asif", "sparsebundle", "backupbundle", "mpkg", "xip"] {
            check("disk.\(ext)", .installer, .installer)
        }
        check("Lodge.mobileconfig", .profile, .profile)
        // Letters that look like a space do not reach the name of the opened copy.
        check("Setup.terminal\u{3164}", .script, .script)
        check("Setup.app\u{2800}\u{3164}", .application, .application)
        #expect(FileInspection(name: "app", data: Data("x".utf8)).risks.isEmpty)
        #expect(FileInspection(name: "photo.app.jpg", data: Data("x".utf8)).risks.isEmpty)
    }

    @Test("Active bytes are found behind a harmless name")
    func disguised() {
        func check(_ data: Data, _ type: FileType, _ risk: FileRisk, _ comment: Comment) {
            for name in ["photo.jpg", "notes.txt", "Trail map.pdf", "file"] {
                let found = FileInspection(name: name, data: data)
                #expect(found.type == type && found.risks == [risk], comment)
            }
        }
        check(Data("#!/bin/sh\nls\n".utf8), .shellScript, .script, "sh")
        check(Data("\u{FEFF}#!/usr/bin/env -S zsh\n".utf8), .shellScript, .script, "env zsh with a byte order mark")
        check(Data("#!/usr/bin/env python3\n".utf8), .script, .script, "python")
        check(Data("#!".utf8), .script, .script, "no interpreter")
        check(Self.machO, .application, .application, "Mach-O")
        check(Data([0x7F, 0x45, 0x4C, 0x46, 2, 1]), .application, .application, "ELF")
        check(Self.windows, .application, .application, "PE")
        check(Self.zip("Payload/Trail.app/Info.plist"), .application, .application, "IPA")
        check(Self.zip("AndroidManifest.xml"), .application, .application, "APK")
        check(Data("xar!".utf8) + Data(count: 20), .installer, .installer, "package")
        check(Data(count: 1024) + Data("koly".utf8) + Data(count: 508), .installer, .installer, "disk image")
        check(Self.profile, .profile, .profile, "profile")
        check(Data([0x30, 0x82, 0x10, 0x00]) + Self.profile, .profile, .profile, "signed profile")
    }

    @Test("Each risk is named once, in order, and macros keep the document's type")
    func several() {
        #expect(FileInspection(name: "run.command", data: Self.machO) == FileInspection(type: .application, risks: [.script, .application]))
        #expect(FileInspection(name: "run.sh", data: Data("#!/bin/sh".utf8)).risks == [.script])
        let macros = Self.zip("word/document.xml", "word/vbaProject.bin")
        #expect(FileInspection(name: "plan.docm", data: macros) == FileInspection(type: .wordDocument, risks: [.script]))
        #expect(FileInspection(name: "plan.docx", data: macros) == FileInspection(type: .wordDocument, risks: [.script]))
        #expect(FileInspection(name: "sums.xlsm", data: Self.zip("xl/")) == FileInspection(type: .file, risks: [.script]))
    }

    @Test("Bytes cut anywhere never crash the inspection")
    func truncated() {
        let samples = [Self.pdf, Self.machO, Self.windows, Self.profile, Self.zip("word/document.xml"), Data("#!/usr/bin/env -S zsh".utf8)]
        for sample in samples {
            for length in 0 ... sample.count {
                for name in ["a.txt", "a.pdf", "a.docx", "a.mp4", "a.gpx", "a.m4a", "", ".", ".."] {
                    _ = FileInspection(name: name, data: sample.prefix(length))
                    // A slice does not start at index 0.
                    _ = FileInspection(name: name, data: sample.suffix(length))
                }
            }
        }
        // A header offset past the end.
        var far = Self.windows
        far.replaceSubrange(0x3C ..< 0x40, with: [0xFF, 0xFF, 0xFF, 0xFF])
        #expect(FileInspection(name: "a", data: far).risks.isEmpty)
    }

    @Test("A name on screen cannot turn, break or hide")
    func displayedNames() {
        #expect(FileNameText.plain("Trail map.pdf") == "Trail map.pdf")
        #expect(FileNameText.plain("photo\u{202E}gpj.app") == "photo_gpj.app")
        #expect(FileNameText.plain("a\nOpen it\u{2028}now.sh") == "a Open it now.sh")
        #expect(FileNameText.plain("invoice.pdf" + String(repeating: " ", count: 300) + ".app") == "invoice.pdf .app")
        #expect(FileNameText.plain("invoice.pdf\u{3164}\u{2800}\u{00A0}.app") == "invoice.pdf .app")
        #expect(FileNameText.plain("a\u{0}b\u{7}.txt") == "a_b_.txt")
        #expect(FileNameText.plain("👩‍🚀 plan.txt") == "👩‍🚀 plan.txt")
        #expect(FileNameText.isolated("x.app") == "\u{2068}x.app\u{2069}")
        // A title may wrap before the extension; nothing else changes.
        #expect(FileNameText.wrapping("Trail map.pdf") == "\u{2068}Trail map\u{200B}.pdf\u{2069}")
        #expect(FileNameText.wrapping("a.tar\u{202E}.gz") == "\u{2068}a.tar_\u{200B}.gz\u{2069}")
        #expect(FileNameText.wrapping(".profile") == "\u{2068}.profile\u{2069}")
        #expect(FileNameText.wrapping("notes") == "\u{2068}notes\u{2069}" && FileNameText.wrapping("a.") == "\u{2068}a.\u{2069}")
        // A closing mark in the name cannot end the isolation.
        #expect(FileNameText.isolated("x\u{2069}y") == "\u{2068}x_y\u{2069}")
        let long = String(repeating: "long ", count: 60) + "end.docx"
        #expect(FileNameText.plain(long) == long)
    }
}
