// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import SwiftUI

/// The iOS target bundles these files directly from the repository root.
enum LicenseDocument: String, Sendable {
    case gpl = "LICENSE"
    case appStore = "LICENSE-EXCEPTION"
    case notice = "NOTICE"

    /// The short title shown while reading.
    var title: String {
        switch self {
        case .gpl: "GNU GPL v3"
        case .appStore: "App Store exception"
        case .notice: "Notices and credits"
        }
    }

    /// Reads the selected document off the main actor. An empty result means the file is unavailable.
    @concurrent
    func paragraphs(in bundle: Bundle = .main) async -> [String] {
        guard let url = bundle.url(forResource: rawValue, withExtension: nil),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        // Keep the title and underlined headings on separate lines. Let prose wrap at the
        // reader's text size instead of breaking again at the source file's column limit.
        return text.components(separatedBy: "\n\n").enumerated().compactMap { index, block in
            let lines = block.split(separator: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard !lines.isEmpty else { return nil }
            let hasHeading = index == 0 || lines.dropFirst().first?.hasPrefix("---") == true
            guard hasHeading else { return lines.joined(separator: " ") }
            let heading = lines.prefix(2).joined(separator: "\n")
            let body = lines.dropFirst(2).joined(separator: " ")
            return body.isEmpty ? heading : heading + "\n" + body
        }
    }
}

/// Settings → Licenses: the license and where the source is, then the documents, all available
/// offline. Condition 2 of `LICENSE-EXCEPTION` depends on the first part.
struct LicensesView: View {
    /// The license of MagHop, in one sentence.
    static let statement = "MagHop is free software under the GNU General Public License, version 3 or later."

    @Environment(\.openURL) private var openURL

    /// The source, the project license, the additional permission and the original third-party
    /// notices.
    var body: some View {
        ContactScreen(title: "Licenses", message: Self.statement) {
            RowGroup {
                Button {
                    openURL(SupportContact.sourceCodeURL)
                } label: {
                    ContactRow(
                        systemImage: "chevron.left.forwardslash.chevron.right",
                        title: "Source code",
                        subtitle: SupportContact.sourceCodeAddress
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Source code, \(SupportContact.sourceCodeAddress)")
                .accessibilityHint(HelpText.webHint)
            }
            RowGroup {
                link(.gpl, systemImage: "doc.text", subtitle: "GNU General Public License")
                ContactRowDivider()
                link(.appStore, systemImage: "storefront", subtitle: "Additional permission under section 7")
                ContactRowDivider()
                link(.notice, systemImage: "books.vertical", subtitle: "Protocols and the bzip2 license")
            }
            ReportHint("MagHop © 2026 Valerio Gioia")
            ReportHint("MagHop is free software. You can share and modify it under the GNU GPL version 3 or later. It comes without warranty.")
        }
    }

    /// Opens a document using the same navigation stack as Settings.
    private func link(_ document: LicenseDocument, systemImage: String, subtitle: String) -> some View {
        NavigationLink(value: MainRoute.license(document)) {
            ContactRow(systemImage: systemImage, title: document.title, subtitle: subtitle)
        }
        .buttonStyle(.plain)
    }
}

/// A separate accessibility element for each paragraph keeps the full GPL navigable with VoiceOver.
struct LicenseDocumentView: View {
    let document: LicenseDocument
    @ViewState private var paragraphs: [String]?

    /// Displays literal text so URLs, angle brackets and other markup stay intact.
    var body: some View {
        ScrollView {
            if let paragraphs {
                if paragraphs.isEmpty {
                    CalloutBox(
                        systemImage: "exclamationmark.triangle",
                        text: "This copy of MagHop can’t open the document.",
                        tone: .warning
                    )
                    .padding(MagHopStyle.screenInset)
                } else {
                    LazyVStack(alignment: .leading, spacing: MagHopStyle.groupGap) {
                        ForEach(paragraphs.indices, id: \.self) { index in
                            Text(verbatim: paragraphs[index])
                                .font(.body)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(.horizontal, MagHopStyle.screenInset)
                    .padding(.vertical, MagHopStyle.groupGap)
                }
            } else {
                ProgressView()
            }
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .magHopInlineTitle(document.title)
        .task(id: document) { paragraphs = await document.paragraphs() }
    }
}
