// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

// Sample data of the mock engine, in debug builds only.
#if DEBUG
import Foundation
import RNSKit

/// The files of the File details boards (`mvp-file-open-*`, `mvp-file-safety-*`,
/// `mvp-file-menu-*`), for screenshots with the mock engine: one message with files from Maya
/// Chen, a saved contact, or from Alex Rivera, who is not one. Everything is harmless local data.
public enum DemoFiles {
    /// One sample file.
    public enum Sample: CaseIterable {
        case plan, map, route, notes, recording, script, profile, longPlan

        /// The file name.
        public var name: String {
            switch self {
            case .plan: "Lake weekend.docx"
            case .map: "Trail map.pdf"
            case .route: "North ridge.gpx"
            case .notes: "Meeting point.txt"
            case .recording: "Directions.wav"
            case .script: "Build route.sh"
            case .profile: "Lodge.mobileconfig"
            case .longPlan: "North shore weekend itinerary and arrival times.docx"
            }
        }

        /// The bytes.
        public var data: Data {
            switch self {
            case .plan, .longPlan: DemoFiles.document
            case .map: DemoSharedItems.trailMap()
            case .route: DemoAttachments.northRidge()
            case .notes: DemoSharedItems.hikingNotes()
            case .recording: DemoAttachments.meetingPoint()
            case .script: Data("#!/bin/sh\n# Prints the stops of the lake trail.\necho \"Bridge, boathouse, cabin\"\n".utf8)
            case .profile: Data("""
            <?xml version="1.0" encoding="UTF-8"?>
            <plist version="1.0"><dict><key>PayloadType</key><string>Configuration</string>
            <key>PayloadIdentifier</key><string>example.lodge</string><key>PayloadUUID</key>
            <string>00000000-0000-4000-8000-000000000001</string><key>PayloadVersion</key><integer>1</integer>
            <key>PayloadContent</key><array/></dict></plist>
            """.utf8)
            }
        }
    }

    /// Maya Chen, a saved contact.
    public static let maya = DemoReferences.maya
    /// Alex Rivera, who is not in Contacts.
    public static let alex = Data(hex: "40adf9bf39edcb9ad7503a3f409917ea")!

    /// Adds one conversation whose last message holds `samples`, once.
    ///
    /// - Parameters:
    ///   - store: The mock store.
    ///   - samples: The files, in attachment order.
    ///   - peer: `maya` or `alex`.
    ///   - missing: Whether the local copy of the first file is gone.
    ///   - now: The time of launch.
    public static func seed(_ store: MessengerStore, samples: [Sample], from peer: Data, missing: Bool, now: Date) {
        guard store.messages(with: peer).isEmpty else { return }
        _ = store.recordAnnouncement(PeerAnnouncement(
            destination: peer, displayName: peer == alex ? "Alex Rivera" : DemoReferences.mayaName,
            identityHash: Data(repeating: peer[peer.startIndex], count: 16), heardAt: now.addingTimeInterval(-60), hops: 1,
            rawPacket: Data("mock-announce".utf8) + peer
        ))
        var fields = LXMFAttachmentFields()
        fields.files = samples.map { .init(name: $0.name, data: $0.data) }
        let id = UUID()
        var records: [StoredAttachment] = []
        for pair in ReceivedAttachments.records(for: fields) {
            try? store.attachmentFiles.write(pair.data, messageID: id, attachmentID: pair.record.id)
            records.append(pair.record)
        }
        if missing, let first = records.first {
            try? FileManager.default.removeItem(at: store.attachmentFiles.url(messageID: id, attachmentID: first.id))
        }
        let texts: [(text: String, minutes: Double, id: UUID, attachments: [StoredAttachment]?)] = [
            ("I’ve got something for you.", 5, UUID(), nil), ("", 1, id, records),
        ]
        for (index, message) in texts.enumerated() {
            let date = now.addingTimeInterval(-message.minutes * 60)
            _ = store.addInbound(InboundMessage(
                messageHash: Data(repeating: 0xB0, count: 31) + Data([UInt8(index)]), source: peer, sentAt: date,
                receivedAt: date, title: "", content: message.text, signature: .valid, route: .direct
            ), read: true, id: message.id, attachments: message.attachments)
        }
        store.markRead(peer)
    }

    /// A small Word document: the trail notes of the Quick Look board.
    static let document = Data(base64Encoded: """
        UEsDBBQAAAAIAAAAIVx5bjPX6AAAAK0BAAATAAAAW0NvbnRlbnRfVHlwZXNdLnhtbH1QyU7DMBD9FWuuKHHggBCK0wPLETiUDxjZk8SqN3nc0v49Tlt6
        QIXjzFv1+tXeO7GjzDYGBbdtB4KCjsaGScHn+rV5AMEFg0EXAyk4EMNq6NeHRCyqNrCCuZT0KCXrmTxyGxOFiowxeyz1zJNMqDc4kbzrunupYygUSlMW
        Dxj6Zxpx64p42df3qUcmxyCeTsQlSwGm5KzGUnG5C+ZXSnNOaKvyyOHZJr6pBJBXExbk74Cz7r0Ok60h8YG5vKGvLPkVs5Em6q2vyvZ/mys94zhaTRf9
        4pZy1MRcF/euvSAebfjpL49zD99QSwMEFAAAAAgAAAAhXJv9N+qtAAAAKQEAAAsAAABfcmVscy8ucmVsc43POw7CMAwG4KtE3mlaBoRQ0y4IqSsqB7AS
        N61oHkrCo7cnAwNFDIy2f3+W6/ZpZnanECdnBVRFCYysdGqyWsClP232wGJCq3B2lgQsFKFt6jPNmPJKHCcfWTZsFDCm5A+cRzmSwVg4TzZPBhcMplwG
        zT3KK2ri27Lc8fBpwNpknRIQOlUB6xdP/9huGCZJRydvhmz6ceIrkWUMmpKAhwuKq3e7yCzwpuarF5sXUEsDBBQAAAAIAAAAIVzs9UMuRAEAAHcDAAAR
        AAAAd29yZC9kb2N1bWVudC54bWy1k8FOwzAMhl/Fyp0mGxMa1boJhDgNicN4ALc1a7XWqZyspTw9adCAA4dedrETW/H3x042u4+2gZ7E1ZYztUiMAuLC
        ljUfM/V2eL5ZK3AeucTGMmVqJKd2282QlrY4t8QeQgF26ZCpyvsu1doVFbXoEtsRh9y7lRZ92MpRD1bKTmxBzoX6baOXxtzpFmtWU8ncluPku8lINK/R
        5Xqy7hOGtMcmU0ujQkT/5KOI1HVYBIWdkCPpSW0PgnUDbD050PCEI5jFdMp/n422mwVcrWcB93giGIhOxOU80J87rWYhXog85CP4KpCsLYkhl7o8EliO
        QbbiK3CVFUrgUUKfYUBPAmGGgGEtLTQ4kiRXUmju01sDEIWij5r8NIiK8FpNWZiIfBCpe7pAC8xrvhZwmZoA3J+5qC7TaMLw/8Hpy7vWv39m+wVQSwEC
        FAMUAAAACAAAACFceW4z1+gAAACtAQAAEwAAAAAAAAAAAAAAgAEAAAAAW0NvbnRlbnRfVHlwZXNdLnhtbFBLAQIUAxQAAAAIAAAAIVyb/TfqrQAAACkB
        AAALAAAAAAAAAAAAAACAARkBAABfcmVscy8ucmVsc1BLAQIUAxQAAAAIAAAAIVzs9UMuRAEAAHcDAAARAAAAAAAAAAAAAACAAe8BAAB3b3JkL2RvY3Vt
        ZW50LnhtbFBLBQYAAAAAAwADALkAAABiAwAAAAA=
        """, options: .ignoreUnknownCharacters) ?? Data()
}
#endif
