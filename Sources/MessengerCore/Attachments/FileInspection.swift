// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// The type of a file as File details names it, found from its bytes and its name together.
public enum FileType: String, CaseIterable, Equatable, Sendable {
    case wordDocument = "Word document"
    case pdf = "PDF document"
    case plainText = "Plain text"
    case gpxTrack = "GPX track"
    case audio = "Audio file"
    case video = "Video file"
    case zipArchive = "ZIP archive"
    case shellScript = "Shell script"
    /// A script that is not for a shell, or a file that makes the system run or open something
    /// else.
    case script = "Script"
    case application = "Application"
    case installer = "Installer"
    case profile = "Configuration profile"
    /// Any other file, and one whose bytes are not what its name says.
    case file = "File"
}

/// What the content of a file can do once it is opened, in the order the question names it.
public enum FileRisk: Int, CaseIterable, Comparable, Sendable {
    case script, application, installer, profile

    /// The explanation in "Open this file?".
    public var explanation: String {
        switch self {
        case .script: return "Scripts can run commands on your device."
        case .application: return "Apps can run code on your device."
        case .installer: return "Installers can add software to your device."
        case .profile: return "Profiles can change your device settings."
        }
    }

    /// The order of the explanations.
    public static func < (lhs: FileRisk, rhs: FileRisk) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// What a file is and what it can do, decided from its complete bytes and its name.
///
/// Both come from the network and either can lie, so a risk found in one of them counts: a
/// program named `photo.jpg` and a picture named `photo.app` are both treated as applications.
/// A harmless type is named only when the bytes agree with it; everything else is a "File".
///
/// HTML and SVG are not active content here, although they can hold scripts: a browser or Quick
/// Look runs those inside its own sandbox, not as commands on the device, so none of the four
/// explanations would be true. MagHop itself never renders them; they have no inline preview.
public struct FileInspection: Equatable, Sendable {
    /// The type to show.
    public let type: FileType
    /// What the content can do, in order, without duplicates; empty for a passive file.
    public let risks: [FileRisk]

    /// Creates an inspection result.
    init(type: FileType, risks: [FileRisk] = []) {
        self.type = type
        self.risks = risks
    }

    /// Inspects a file.
    ///
    /// - Parameters:
    ///   - name: The file name, as the sender wrote it.
    ///   - data: The complete bytes, of any length.
    public init(name: String, data: Data) {
        let ext = Self.fileExtension(of: name)
        let content = Self.activeContent(of: data)
        let named = Self.activeType(forExtension: ext)
        let isZip = data.starts(with: [0x50, 0x4B, 0x03, 0x04])
        var risks = Set([content, named].compactMap { $0 }.map(\.risk))
        if Self.macroExtensions.contains(ext) || (isZip && Self.contains(data, "vbaProject.bin")) {
            risks.insert(.script)
        }
        self.risks = risks.sorted()
        type = content?.type ?? named?.type ?? Self.passiveType(extension: ext, data: data, isZip: isZip)
    }

    /// The last extension of a name, in lowercase, without spaces around it: what the system
    /// goes by, so `photo.jpg.app` is an `app`. Taken from the name the opened copy gets
    /// (`FileNameText.plain`), so a blank letter at the end hides no extension.
    static func fileExtension(of name: String) -> String {
        (FileNameText.plain(name) as NSString).pathExtension
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    // MARK: - Active content

    /// An active type and its risk.
    private typealias Active = (type: FileType, risk: FileRisk)

    /// Extensions of shell scripts.
    static let shellExtensions: Set<String> = ["sh", "bash", "zsh", "csh", "tcsh", "ksh", "fish", "command", "tool"]
    /// Extensions of other scripts, and of small files that make the system run or open
    /// something else (`.terminal`, `.inetloc`, `.webloc`, `.lnk`).
    static let scriptExtensions: Set<String> = [
        "py", "pyw", "pyc", "rb", "pl", "php", "js", "mjs", "jse", "lua", "tcl", "r", "swift",
        "scpt", "scptd", "applescript", "jxa", "workflow", "action", "shortcut", "terminal", "term",
        "inetloc", "fileloc", "ftploc", "afploc", "mailloc", "vncloc", "webloc", "url", "lnk", "desktop",
        "bat", "cmd", "ps1", "psm1", "vbs", "vbe", "wsf", "wsh", "hta", "reg", "scf",
    ]
    /// Extensions of programs and of code that programs load.
    static let applicationExtensions: Set<String> = [
        "app", "ipa", "apk", "aab", "xapk", "exe", "scr", "pif", "cpl", "dll", "jar", "jnlp", "appimage",
        "dylib", "so", "bundle", "framework", "appex", "xpc", "kext", "plugin", "prefpane", "saver", "qlgenerator", "mdimporter", "osax",
    ]
    /// Extensions of installers and of disk images, which carry software to install: every image
    /// that DiskImageMounter mounts on the Mac, the raw ones (`.img`, `.cdr`) included.
    static let installerExtensions: Set<String> = [
        "pkg", "mpkg", "xip", "msi", "msix", "appx", "deb", "rpm", "flatpak", "snap",
        "dmg", "dmgpart", "udif", "img", "iso", "cdr", "dvdr", "toast", "sparseimage", "asif", "sparsebundle", "backupbundle",
    ]
    /// Extensions of configuration and provisioning profiles.
    static let profileExtensions: Set<String> = ["mobileconfig", "mobileprovision", "provisionprofile"]
    /// Extensions of Office documents with macros. They keep their own type.
    static let macroExtensions: Set<String> = [
        "docm", "dotm", "xlsm", "xltm", "xlsb", "xlam", "xla", "pptm", "potm", "ppsm", "ppam", "sldm",
    ]

    /// The active type an extension stands for, or nil.
    private static func activeType(forExtension ext: String) -> Active? {
        if shellExtensions.contains(ext) { return (.shellScript, .script) }
        if scriptExtensions.contains(ext) { return (.script, .script) }
        if applicationExtensions.contains(ext) { return (.application, .application) }
        if installerExtensions.contains(ext) { return (.installer, .installer) }
        if profileExtensions.contains(ext) { return (.profile, .profile) }
        return nil
    }

    /// The active type the bytes stand for whatever the name says, or nil.
    private static func activeContent(of data: Data) -> Active? {
        let head = [UInt8](data.prefix(256))
        if let interpreter = shebang(head) {
            return (interpreter.hasSuffix("sh") ? .shellScript : .script, .script)
        }
        if isExecutable(head, data: data) { return (.application, .application) }
        let isInstaller = head.starts(with: Array("xar!".utf8)) || head.starts(with: Array("!<arch>\ndebian".utf8))
            || head.starts(with: [0xED, 0xAB, 0xEE, 0xDB]) || (data.count >= 512 && data.suffix(512).starts(with: Array("koly".utf8)))
        if isInstaller { return (.installer, .installer) }
        if isProfile(head, data: data) { return (.profile, .profile) }
        if head.starts(with: [0x50, 0x4B, 0x03, 0x04]),
           contains(data, "AndroidManifest.xml") || (contains(data, "Payload/") && contains(data, ".app/Info.plist")) {
            return (.application, .application)
        }
        return nil
    }

    /// The name of the interpreter on a `#!` first line, or nil without one. `env` and its
    /// options are skipped: `#!/usr/bin/env -S zsh` is `zsh`.
    private static func shebang(_ head: [UInt8]) -> String? {
        let bytes = head.starts(with: [0xEF, 0xBB, 0xBF]) ? head.dropFirst(3) : head[...]
        guard bytes.starts(with: Array("#!".utf8)) else { return nil }
        let line = bytes.dropFirst(2).prefix { $0 != 0x0A && $0 != 0x0D }
        let words = String(decoding: line, as: UTF8.self).split(separator: " ")
        let names = words.map { $0.split(separator: "/").last.map(String.init) ?? "" }
        return names.first { $0 != "env" && !$0.hasPrefix("-") } ?? ""
    }

    /// Whether the bytes are a Mach-O, ELF or Windows program, or a Java class.
    private static func isExecutable(_ head: [UInt8], data: Data) -> Bool {
        let magics: [[UInt8]] = [
            [0xFE, 0xED, 0xFA, 0xCE], [0xFE, 0xED, 0xFA, 0xCF], [0xCE, 0xFA, 0xED, 0xFE], [0xCF, 0xFA, 0xED, 0xFE],
            [0xCA, 0xFE, 0xBA, 0xBE], [0xCA, 0xFE, 0xBA, 0xBF], [0x7F, 0x45, 0x4C, 0x46],
        ]
        if magics.contains(where: head.starts(with:)) { return true }
        // "MZ", then "PE" where the header at 0x3C says.
        guard head.starts(with: [0x4D, 0x5A]), head.count >= 0x40 else { return false }
        let offset = (0 ..< 4).reduce(0) { $0 | Int(head[0x3C + $1]) << (8 * $1) }
        guard offset <= data.count - 4 else { return false }
        return data.dropFirst(offset).starts(with: [0x50, 0x45, 0x00, 0x00])
    }

    /// Whether the bytes are a configuration or provisioning profile: a property list, plain,
    /// binary or inside a signature, with the keys of a payload.
    private static func isProfile(_ head: [UInt8], data: Data) -> Bool {
        let text = String(decoding: head, as: UTF8.self)
        let isPropertyList = head.starts(with: Array("bplist".utf8)) || text.contains("<?xml") || text.contains("<plist")
        // A DER sequence, as a signed profile starts.
        let isSigned = head.count > 1 && head[0] == 0x30 && head[1] >= 0x80
        guard isPropertyList || isSigned else { return false }
        return contains(data, "PayloadType") && contains(data, "PayloadIdentifier")
            || contains(data, "ProvisionedDevices") || contains(data, "ApplicationIdentifierPrefix")
    }

    // MARK: - Passive content

    /// The type of a file without active content, named only when its bytes agree.
    private static func passiveType(extension ext: String, data: Data, isZip: Bool) -> FileType {
        if SharedFilePreview.looksLikePDF(data) { return .pdf }
        if isZip {
            if ["docx", "docm", "dotx", "dotm"].contains(ext), contains(data, "word/") { return .wordDocument }
            return ext == "zip" ? .zipArchive : .file
        }
        switch ext {
        case "doc", "dot":
            return data.starts(with: [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]) ? .wordDocument : .file
        case "txt":
            return SharedFilePreview.plainText(data) == nil ? .file : .plainText
        case "gpx":
            return contains(data.prefix(4096), "<gpx") ? .gpxTrack : .file
        case "mp4", "m4v", "mov":
            guard data.count >= 12, data.dropFirst(4).starts(with: Array("ftyp".utf8)) else { return .file }
            return data.dropFirst(8).starts(with: Array("M4A ".utf8)) ? .audio : .video
        default:
            return AudioFileSniffer.candidate(name: "file." + ext, data: data) == nil ? .file : .audio
        }
    }

    /// Whether `data` holds the ASCII text `needle`.
    private static func contains(_ data: Data, _ needle: String) -> Bool {
        data.range(of: Data(needle.utf8)) != nil
    }
}

/// A file name as text on screen. The name is the sender's, so nothing in it may act: not on the
/// direction or the lines of the text around it, and not by hiding its extension.
public enum FileNameText {
    /// `name` in full on one line: control characters and direction overrides become "_", and
    /// each run of spaces, line breaks and blank letters one space, so an extension cannot be
    /// pushed out of sight.
    public static func plain(_ name: String) -> String {
        var result = String.UnicodeScalarView()
        for scalar in name.unicodeScalars {
            if scalar.properties.isWhitespace || blanks.contains(scalar) {
                if result.last != " " { result.append(" ") }
                continue
            }
            // The joiners shape emoji and letters and move nothing.
            let isJoiner = scalar == "\u{200C}" || scalar == "\u{200D}"
            let category = scalar.properties.generalCategory
            result.append(category == .control || (category == .format && !isJoiner) ? "_" : scalar)
        }
        return String(result).trimmingCharacters(in: .whitespaces)
    }

    /// `plain(_:)` isolated from the direction of the text around it.
    public static func isolated(_ name: String) -> String {
        "\u{2068}\(plain(name))\u{2069}"
    }

    /// `isolated(_:)` for a title that can wrap: a line may end before the extension. At the
    /// largest text sizes the system otherwise breaks inside it and adds a hyphen that is not
    /// part of the name ("weekend.do-cx"). For the screen only, never for a file or for speech.
    public static func wrapping(_ name: String) -> String {
        let name = plain(name)
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex, name.index(after: dot) != name.endIndex else {
            return isolated(name)
        }
        return "\u{2068}\(name[..<dot])\u{200B}\(name[dot...])\u{2069}"
    }

    /// A name for the middle of a sentence: a long one is cut in the middle, to 40 characters.
    static func shortened(_ name: String) -> String {
        name.count > 40 ? "\(name.prefix(20))…\(name.suffix(19))" : name
    }

    /// Letters that look like a space.
    private static let blanks: Set<Unicode.Scalar> = ["\u{115F}", "\u{1160}", "\u{2800}", "\u{3164}", "\u{FFA0}"]
}
