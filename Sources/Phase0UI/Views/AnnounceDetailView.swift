// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import RNSKit
import SwiftUI

/// Everything known about one destination, from its latest announce.
struct AnnounceDetailView: View {
    /// The monitor that owns the announces.
    let monitor: NodeMonitor
    /// The destination to show.
    let destinationHash: Data

    @ViewState private var copied = false
    @ViewState private var copiedReset: Task<Void, Never>?

    /// The detail of the destination, or a placeholder when it is no longer known.
    var body: some View {
        Group {
            if let entry = monitor.entry(for: destinationHash) {
                content(for: entry)
                    .navigationTitle(entry.announce.title)
            } else {
                ContentUnavailableView("Announce not available", systemImage: "questionmark.circle")
            }
        }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onDisappear {
            copiedReset?.cancel()
        }
    }

    /// The validity pill, the properties, the address, the public key, and the copy button.
    private func content(for entry: AnnounceEntry) -> some View {
        let announce = entry.announce
        return Form {
            Section {
                validityPill(for: announce.validity)
                    .plainListRow()
            }

            Section {
                typeRow(for: announce)
                LabeledContent("Hops", value: String(announce.hops))
                LabeledContent("Received", value: Formatting.timestamp(entry.lastHeard))
                if let emittedAt = announce.emittedAt {
                    LabeledContent("Emitted", value: Formatting.timestamp(emittedAt))
                }
                LabeledContent("Size", value: Formatting.byteCount(announce.rawPacket.count))
                if let stampCost = announce.stampCost {
                    LabeledContent("Stamp cost", value: String(stampCost))
                }
                LabeledContent("Times heard", value: String(entry.timesHeard))
            }

            Section {
                Text(announce.destinationHash.hex)
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } header: {
                SectionHeader(title: "Address")
            }

            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(Formatting.middleTruncated(announce.publicKey.hex, edge: 12))
                        .font(.callout.monospaced())
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(Formatting.byteCount(announce.publicKey.count))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            } header: {
                SectionHeader(title: "Public key")
            }

            Section {
                Button {
                    copyRawPacket(of: announce)
                } label: {
                    Label(
                        copied ? "Copied" : "Copy raw packet",
                        systemImage: copied ? "checkmark" : "doc.on.doc"
                    )
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .formStyle(.grouped)
    }

    /// The pill that states whether the announce passed the signature and address checks.
    private func validityPill(for validity: AnnounceValidity) -> some View {
        StatusPill(
            text: validity.label,
            tone: validity == .valid ? .success : .danger,
            systemImage: validity == .valid ? "checkmark.seal.fill" : "exclamationmark.triangle.fill"
        )
    }

    /// The row that names the kind of destination, or shows its name hash when unknown.
    @ViewBuilder
    private func typeRow(for announce: Announce) -> some View {
        if let aspect = announce.aspect {
            LabeledContent("Type", value: aspect.rawValue)
        } else {
            LabeledContent("Type") {
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Unknown")
                    Text(announce.nameHash.hex)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
            }
        }
    }

    /// Copies the raw packet as hex and shows a short confirmation.
    private func copyRawPacket(of announce: Announce) {
        Clipboard.copy(announce.rawPacket.hex)
        copied = true
        AccessibilityNotification.Announcement("Copied").post()
        copiedReset?.cancel()
        copiedReset = Task {
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled {
                copied = false
            }
        }
    }
}
