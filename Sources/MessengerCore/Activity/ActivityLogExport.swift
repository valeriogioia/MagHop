// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// Replaces names and hashes in exported lines with placeholders that stay the same within
/// one export: "[Contact 1]", "[Relay 1]", "[Address 1]". Server hosts, ports and times stay.
public struct ActivityAnonymizer {
    /// The placeholder of each value, by kind and value (hashes in lower case).
    private var aliases: [ActivitySensitiveValue.Kind: [String: String]] = [:]

    /// Creates an anonymizer with no placeholders yet.
    public init() {}

    /// The line of an event with its sensitive values replaced.
    ///
    /// A line written before values were marked cannot be redacted safely: only its first word
    /// stays, followed by "[details omitted]".
    public mutating func anonymize(_ event: ActivityEvent) -> String {
        guard let sensitive = event.sensitive else {
            let tag = event.line.prefix { $0 != " " }
            return "\(tag) [details omitted]"
        }
        var line = event.line
        // Every hash, marked or not, first, so a short name never splits a hash.
        for run in ActivityClassifier.hexRuns(in: line).reversed() {
            let value = ActivitySensitiveValue(kind: .address, value: String(run))
            line.replaceSubrange(run.startIndex..<run.endIndex, with: alias(for: value))
        }
        // Then names, the longest first, so a name inside another is not split.
        let names = sensitive.filter { $0.kind != .address && $0.value.count > 1 }
            .sorted { $0.value.count > $1.value.count }
        for name in names {
            line = line.replacingOccurrences(of: name.value, with: alias(for: name))
        }
        // Short hashes ("4b1f…e2") last.
        line = replaceShortHashes(in: line)
        // Any quoted text left is a name the capture did not mark.
        return replaceQuoted(in: line)
    }

    /// The placeholder of a value, created on first use.
    private mutating func alias(for value: ActivitySensitiveValue) -> String {
        let key = value.kind == .address ? value.value.lowercased() : value.value
        var known = aliases[value.kind] ?? [:]
        if let alias = known[key] {
            return alias
        }
        if value.kind == .address {
            // A shortened form of a known hash, or a hash whose shortened form is known.
            if let match = known.first(where: { key.count >= 8 && ($0.key.hasPrefix(key) || key.hasPrefix($0.key)) }) {
                return match.value
            }
        }
        let label: String
        switch value.kind {
        case .contactName: label = "Contact"
        case .relayName: label = "Relay"
        case .address: label = "Address"
        }
        let alias = "[\(label) \(known.count + 1)]"
        known[key] = alias
        aliases[value.kind] = known
        return alias
    }

    /// Replaces "4b1f…e2" fragments with the placeholder of the one known hash they match, or
    /// with "[Address]".
    private func replaceShortHashes(in line: String) -> String {
        var result = line
        while let range = result.range(of: #"[0-9a-fA-F]{4}…[0-9a-fA-F]{2}"#, options: .regularExpression) {
            let fragment = result[range].lowercased()
            let head = fragment.prefix(4)
            let tail = fragment.suffix(2)
            let matches = (aliases[.address] ?? [:]).filter { $0.key.hasPrefix(head) && $0.key.hasSuffix(tail) }
            result.replaceSubrange(range, with: matches.count == 1 ? matches.first!.value : "[Address]")
        }
        return result
    }

    /// Replaces the text between double quotes, other than placeholders, with "[Name]".
    private func replaceQuoted(in line: String) -> String {
        var result = ""
        var rest = Substring(line)
        while let open = rest.firstIndex(of: "\"") {
            let afterOpen = rest.index(after: open)
            guard let close = rest[afterOpen...].firstIndex(of: "\"") else { break }
            result += rest[...open]
            let inner = rest[afterOpen..<close]
            let isAlias = inner.hasPrefix("[") && inner.hasSuffix("]")
            result += isAlias || inner.isEmpty ? String(inner) : "[Name]"
            result += "\""
            rest = rest[rest.index(after: close)...]
        }
        return result + rest
    }
}

/// What the export header says about the app and the device.
public struct ActivityExportEnvironment: Equatable, Sendable {
    /// The app's marketing version, for example "1.0".
    public var appVersion: String
    /// The app's build number.
    public var build: String
    /// The system name and version, for example "iOS 27.2".
    public var system: String
    /// The time zone of the times.
    public var timeZone: TimeZone

    /// Creates the environment.
    public init(appVersion: String, build: String, system: String, timeZone: TimeZone = .current) {
        self.appVersion = appVersion
        self.build = build
        self.system = system
        self.timeZone = timeZone
    }
}

/// The text of Share log… and Copy all: a header, then one line per event in chronological
/// order, in UTF-8.
public enum ActivityLogExport {
    /// The name of the shared file.
    public static let fileName = "MagHop-activity.txt"

    /// The export of `events`, which may come in any order.
    ///
    /// The header names the app version and build, the system version, the time range with its
    /// UTC offset, and whether names and hashes were replaced.
    public static func text(of events: [ActivityEvent], anonymize: Bool, environment: ActivityExportEnvironment) -> String {
        let ordered = chronological(events)
        var lines = ["MagHop \(environment.appVersion) (\(environment.build)) · \(environment.system)"]
        if let first = ordered.first, let last = ordered.last {
            let offset = ActivityPresentation.utcOffset(at: last.date, timeZone: environment.timeZone)
            lines.append("\(ActivityPresentation.stamp(first.date, timeZone: environment.timeZone)) – \(ActivityPresentation.stamp(last.date, timeZone: environment.timeZone)) (\(offset))")
        } else {
            lines.append("No events")
        }
        lines.append(anonymize ? "Names and hashes replaced" : "Original names and hashes")
        lines.append(ordered.count == 1 ? "1 event" : "\(ordered.count) events")
        lines.append("")
        lines.append(contentsOf: eventLines(of: ordered, anonymize: anonymize, timeZone: environment.timeZone))
        return lines.joined(separator: "\n") + "\n"
    }

    /// One stamped line per event, in chronological order.
    public static func eventLines(of events: [ActivityEvent], anonymize: Bool, timeZone: TimeZone = .current) -> [String] {
        var anonymizer = ActivityAnonymizer()
        return chronological(events).map { event in
            let line = anonymize ? anonymizer.anonymize(event) : event.line
            return ActivityPresentation.stampedLine(line, at: event.date, timeZone: timeZone)
        }
    }

    /// The sample line of the review: the latest message event, else the latest event, with
    /// the selected privacy treatment and the aliases it would get in the file.
    public static func preview(of events: [ActivityEvent], anonymize: Bool, timeZone: TimeZone = .current) -> String? {
        let ordered = chronological(events)
        let lines = eventLines(of: ordered, anonymize: anonymize, timeZone: timeZone)
        let index = ordered.lastIndex { $0.category == .messages } ?? ordered.indices.last
        return index.map { lines[$0] }
    }

    /// Oldest first; equal times by capture sequence.
    static func chronological(_ events: [ActivityEvent]) -> [ActivityEvent] {
        events.sorted { $0.date == $1.date ? $0.id < $1.id : $0.date < $1.date }
    }

    /// Writes the export to a new temporary folder and returns the file; remove the folder
    /// with `removeTemporaryFile(_:)` when sharing ends.
    public static func writeTemporaryFile(_ text: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("activity-export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(fileName)
        #if os(iOS)
        let options: Data.WritingOptions = [.atomic, .completeFileProtectionUnlessOpen]
        #else
        let options: Data.WritingOptions = [.atomic]
        #endif
        try Data(text.utf8).write(to: file, options: options)
        return file
    }

    /// Removes a file written by `writeTemporaryFile(_:)` with its folder.
    public static func removeTemporaryFile(_ file: URL) {
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }
}
