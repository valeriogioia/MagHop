// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import Testing

/// Settings → Help opens the website contact form instead of a mail draft.
@Suite("Support contact")
struct SupportContactTests {
    @Test("The contact URL carries only the topic slug")
    func contactURLCarriesOnlyTheTopic() {
        #expect(SupportContact.contactURL(topic: .help).absoluteString == "https://maghop.app/contact/?topic=help")
        #expect(SupportContact.contactURL(topic: .privacy).absoluteString == "https://maghop.app/contact/?topic=privacy")
        for topic in ContactTopic.allCases {
            let components = URLComponents(url: SupportContact.contactURL(topic: topic), resolvingAgainstBaseURL: false)
            #expect(components?.scheme == "https")
            #expect(components?.host == "maghop.app")
            #expect(components?.path == "/contact/")
            #expect(components?.queryItems == [URLQueryItem(name: "topic", value: topic.rawValue)])
        }
    }

    @Test("The topics match the website form's four slugs")
    func topicsMatchTheForm() {
        #expect(ContactTopic.allCases.map(\.rawValue) == ["help", "privacy", "press", "other"])
    }

    @Test("The source address opens the public repository and reads as text without a connection")
    func sourceCode() {
        #expect(SupportContact.sourceCodeURL.absoluteString == "https://github.com/valeriogioia/MagHop")
        #expect(SupportContact.sourceCodeAddress == "github.com/valeriogioia/MagHop")
    }

    @Test("Contact support and Report a problem open the form on Help with the app")
    func helpActionsOpenTheForm() {
        let form = URL(string: "https://maghop.app/contact/?topic=help")!
        #expect(HelpAction.contactSupport.url == form)
        #expect(HelpAction.reportProblem.url == form)
        #expect(HelpAction.supportPage.url == URL(string: "https://maghop.app/support/")!)
        #expect(HelpAction.privacyPolicy.url == URL(string: "https://maghop.app/privacy/")!)
        #expect(HelpAction.contactSupport.subtitle == "Open the contact form")
        #expect(HelpAction.reportProblem.subtitle == "Tell us what went wrong")
        for action in HelpAction.allCases {
            #expect(action.url.query?.contains("@") != true)
            #expect(action.url.scheme == "https")
        }
    }
}
