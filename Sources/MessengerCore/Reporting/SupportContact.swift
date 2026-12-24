// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// The public contact details of MagHop support (Settings → Help, reports).
///
/// There is no public support mailbox: general questions and app problems go through the
/// website contact form, which the report relay forwards to the team by email. Abuse goes through
/// Report on a person or a message, or `abuse@maghop.app`. The value marked CONFIGURE BEFORE
/// RELEASE must be checked, with every URL live, before a release.
public enum SupportContact {
    /// The website.
    public static let website = URL(string: "https://maghop.app")!
    /// The privacy policy (Settings → Help → Privacy policy). It must say that a report sends the
    /// reviewed address, reason, note and selected messages, and the reporter's MagHop address
    /// and identity public key.
    public static let privacyPolicyURL = URL(string: "https://maghop.app/privacy/")!
    /// The support page (Settings → Help → Support page).
    public static let supportURL = URL(string: "https://maghop.app/support/")!
    /// The contact page of the website, without a topic.
    public static let contactPageURL = URL(string: "https://maghop.app/contact/")!
    /// The public repository with the source of every released version (Settings → Licenses).
    /// `LICENSE-EXCEPTION` asks that the app or its store listing names it prominently, and the
    /// listing does not: keep it in the app.
    public static let sourceCodeURL = URL(string: "https://github.com/valeriogioia/MagHop")!
    /// `sourceCodeURL` as text without its scheme, to read or type without a connection.
    public static var sourceCodeAddress: String {
        (sourceCodeURL.host() ?? "") + sourceCodeURL.path()
    }
    /// The abuse intake address the report service forwards to; shown as the recipient on the
    /// report review.
    public static let reportAddress = "abuse@maghop.app"
    /// The report service endpoint. CONFIGURE BEFORE RELEASE: the service is being built.
    public static let reportEndpoint = URL(string: "https://maghop.app/api/report")!
    /// Whether every placeholder above was replaced. Flip it only after the values are real.
    public static let isConfiguredForRelease = false

    /// The contact page with one of the approved topics preselected, for example
    /// `https://maghop.app/contact/?topic=help`. Only the topic is passed: never a draft, device
    /// data, a MagHop address or logs.
    /// - Parameter topic: The topic the form opens with.
    /// - Returns: The contact page URL.
    public static func contactURL(topic: ContactTopic) -> URL {
        var components = URLComponents(url: contactPageURL, resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "topic", value: topic.rawValue)]
        return components.url!
    }
}

/// A topic of the website contact form. The raw values are the form's `topic` slugs.
public enum ContactTopic: String, CaseIterable, Equatable, Sendable {
    /// Help with the app.
    case help
    /// Privacy question.
    case privacy
    /// Press.
    case press
    /// Other.
    case other
}

/// An action of Settings → Help (`mvp-safety-help`, `mvp-safety-support`).
public enum HelpAction: String, CaseIterable, Equatable, Sendable {
    /// Contact support: open the contact form on Help with the app.
    case contactSupport
    /// Report a problem: a short checklist, then the same contact form.
    case reportProblem
    /// Open the support page.
    case supportPage
    /// Open the privacy policy.
    case privacyPolicy

    /// The row title.
    public var title: String {
        switch self {
        case .contactSupport: return "Contact support"
        case .reportProblem: return "Report a problem"
        case .supportPage: return "Support page"
        case .privacyPolicy: return "Privacy policy"
        }
    }

    /// The row subtitle, if any.
    public var subtitle: String? {
        switch self {
        case .contactSupport: return "Open the contact form"
        case .reportProblem: return "Tell us what went wrong"
        case .supportPage, .privacyPolicy: return nil
        }
    }

    /// The web page the action opens in the browser. Report a problem opens it from its
    /// checklist. Neither contact action attaches logs, an address or chat history.
    public var url: URL {
        switch self {
        case .contactSupport, .reportProblem: return SupportContact.contactURL(topic: .help)
        case .supportPage: return SupportContact.supportURL
        case .privacyPolicy: return SupportContact.privacyPolicyURL
        }
    }
}
