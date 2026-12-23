// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// The editable address of Add contact, Block by address and Relay address
/// (design/Implementation-review-2026-12-23.md, 8): monospaced body text on one line that
/// scrolls sideways with the caret. A long address is cut at the edge of the field, never
/// wrapped, hyphenated or shortened with an ellipsis. The caller draws the field around it.
struct AddressTextField: View {
    /// The spoken label.
    let label: String
    @Binding var text: String
    let focus: FocusState<Bool>.Binding
    /// What is wrong with the entry or how far it is, spoken after the address.
    var hint = ""
    /// Whether the keyboard's Return key says Go rather than Done.
    var returnSaysGo = false
    /// What Return does.
    var submit: () -> Void = {}

    /// The text shown while the field is empty.
    static let prompt = "32 hexadecimal digits"

    /// The field. Line breaks that arrive from outside it, with Paste address, are dropped.
    var body: some View {
        field
            .focused(focus)
            .environment(\.layoutDirection, .leftToRight)
            .onChange(of: text, initial: true) { _, value in
                let line = Self.singleLine(value)
                if line != value { text = line }
            }
    }

    /// UIKit's field on iPhone and iPad, since SwiftUI's own shortens a long text with an
    /// ellipsis while it is not being edited; SwiftUI's field on the Mac.
    @ViewBuilder
    private var field: some View {
        #if canImport(UIKit)
        AddressTextFieldRepresentable(
            label: label, text: $text, hint: hint,
            returnKey: returnSaysGo ? .go : .done, submit: submit
        )
        #else
        TextField(label, text: $text, prompt: Text(Self.prompt))
            .font(.system(.body, design: .monospaced))
            .autocorrectionDisabled()
            .onSubmit(submit)
            .accessibilityLabel(label)
            .accessibilityHint(hint)
        #endif
    }

    /// A text without its line breaks: an address copied from a wrapped message is one string.
    static func singleLine(_ text: String) -> String {
        text.contains(where: \.isNewline) ? text.filter { !$0.isNewline } : text
    }

    /// The text that a paste inserts: without any spaces, since UIKit puts one in place of each
    /// line break before the field sees them. A single typed character stays as it is.
    static func pasted(_ text: String) -> String {
        text.count > 1 ? text.filter { !$0.isWhitespace } : text
    }
}

#if canImport(UIKit)
/// The UIKit field behind `AddressTextField`.
private struct AddressTextFieldRepresentable: UIViewRepresentable {
    let label: String
    @Binding var text: String
    let hint: String
    let returnKey: UIReturnKeyType
    let submit: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Creates the field: an ASCII keyboard that changes nothing in what is typed.
    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        field.keyboardType = .asciiCapable
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.smartDashesType = .no
        field.smartQuotesType = .no
        field.smartInsertDeleteType = .no
        field.semanticContentAttribute = .forceLeftToRight
        // A long address ends at the edge of the field, not in the padding around it.
        field.clipsToBounds = true
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.required, for: .vertical)
        return field
    }

    /// Brings the text, the font and the spoken texts in line with SwiftUI.
    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.textSize != dynamicTypeSize {
            context.coordinator.textSize = dynamicTypeSize
            Self.applyStyle(to: field, textSize: dynamicTypeSize)
        }
        if field.text != text { field.text = text }
        field.returnKeyType = returnKey
        field.accessibilityLabel = label
        field.accessibilityHint = hint
    }

    /// The font at a text size, and the clipping that replaces UIKit's ellipsis.
    static func applyStyle(to field: UITextField, textSize: DynamicTypeSize) {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(textSize))
        let size = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits).pointSize
        let font = UIFont.monospacedSystemFont(ofSize: size, weight: .regular)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byClipping
        field.defaultTextAttributes = [.font: font, .foregroundColor: UIColor.label, .paragraphStyle: paragraph]
        field.attributedPlaceholder = NSAttributedString(
            string: AddressTextField.prompt,
            attributes: [.font: font, .foregroundColor: UIColor.placeholderText, .paragraphStyle: paragraph]
        )
    }

    /// The proposed width and the height of one line.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView field: UITextField, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        return CGSize(width: width, height: field.intrinsicContentSize.height)
    }

    /// The delegate of the field.
    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    /// Reports edits and Return to SwiftUI.
    @MainActor
    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: AddressTextFieldRepresentable
        /// The text size of the font the field has.
        var textSize: DynamicTypeSize?

        /// Creates the delegate.
        init(parent: AddressTextFieldRepresentable) {
            self.parent = parent
        }

        /// The text changed in the field.
        @objc func changed(_ field: UITextField) {
            parent.text = field.text ?? ""
        }

        /// Pastes an address that was copied with line breaks or spaces as one string.
        func textField(_ field: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
            let address = AddressTextField.pasted(string)
            guard address != string else { return true }
            field.insertText(address)
            // UIKit puts the caret back where the refused paste began: move it behind the text.
            let end = range.location + (address as NSString).length
            DispatchQueue.main.async {
                guard let caret = field.position(from: field.beginningOfDocument, offset: end) else { return }
                field.selectedTextRange = field.textRange(from: caret, to: caret)
            }
            return false
        }

        /// Return submits and never adds to the address. It waits for the last character to
        /// reach the screen, whose change clears an earlier error.
        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            DispatchQueue.main.async { self.parent.submit() }
            return false
        }
    }
}
#endif
