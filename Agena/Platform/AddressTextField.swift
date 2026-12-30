import SwiftUI

#if os(iOS)
import UIKit

/// The text field of the address bar. SwiftUI's focus state doesn't reach fields inside
/// a toolbar, so this one handles focus and selection through UIKit.
struct AddressTextField: UIViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    let isInvalid: Bool
    /// Only on iOS.
    let showsClearButton: Bool
    /// Selects the text on focus, so that typing replaces it. Off for a half-typed address.
    let selectsAll: Bool
    let onSubmit: () -> Void

    final class Field: UITextField {
        var wantsFocus = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil, wantsFocus { becomeFirstResponder() }
        }
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: AddressTextField
        init(_ parent: AddressTextField) { self.parent = parent }

        @objc func textChanged(_ field: UITextField) { parent.text = field.text ?? "" }

        func textFieldDidBeginEditing(_ field: UITextField) {
            parent.isFocused = true
            guard parent.selectsAll else { return }
            // UIKit places the cursor after this call, which would undo the selection.
            DispatchQueue.main.async { field.selectAll(nil) }
        }

        func textFieldDidEndEditing(_ field: UITextField) { parent.isFocused = false }

        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            parent.onSubmit()
            return false
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> Field {
        let field = Field()
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.textChanged), for: .editingChanged)
        field.placeholder = String(localized: "Gemini or Gopher address")
        field.accessibilityLabel = String(localized: "Address")
        field.accessibilityIdentifier = "address"
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.keyboardType = .URL
        field.textContentType = .URL
        field.returnKeyType = .go
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateUIView(_ field: Field, context: Context) {
        context.coordinator.parent = self
        // Setting the text while an input method composes it would cancel the composition.
        if field.text != text, field.markedTextRange == nil { field.text = text }
        field.textColor = isInvalid ? .systemRed : .label
        field.clearButtonMode = showsClearButton ? .whileEditing : .never
        field.wantsFocus = isFocused
        if isFocused != field.isFirstResponder, field.window != nil {
            DispatchQueue.main.async {
                if field.wantsFocus { field.becomeFirstResponder() } else { field.resignFirstResponder() }
            }
        }
    }
}
#else
import AppKit

extension NSToolbar {
    /// False when the address field has gone to the overflow menu.
    var showsAddressField: Bool {
        func contains(_ view: NSView) -> Bool { view is AddressTextField.Field || view.subviews.contains(where: contains) }
        return visibleItems?.contains { $0.view.map(contains) ?? false } ?? false
    }
}

/// The text field of the address bar. SwiftUI's focus state doesn't reach fields inside
/// a toolbar, so this one handles focus and selection through AppKit.
struct AddressTextField: NSViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    let isInvalid: Bool
    /// Only on iOS.
    let showsClearButton: Bool
    /// Selects the text on focus, so that typing replaces it. Off for a half-typed address.
    let selectsAll: Bool
    let onSubmit: () -> Void

    final class Field: NSTextField {
        var wantsFocus = false
        var selectsAll = true
        var didFocus: () -> Void = {}

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            applyFocus()
        }

        override func becomeFirstResponder() -> Bool {
            guard super.becomeFirstResponder() else { return false }
            wantsFocus = true
            // The window is still changing its first responder here.
            DispatchQueue.main.async { [weak self] in self?.didFocus() }
            return true
        }

        override func mouseDown(with event: NSEvent) {
            let wasEditing = currentEditor() != nil
            super.mouseDown(with: event)
            // A plain click selects the address. A drag keeps its own selection.
            if !wasEditing, selectsAll, let editor = currentEditor(), editor.selectedRange.length == 0 {
                editor.selectAll(nil)
            }
        }

        func applyFocus() {
            guard let window, wantsFocus != (currentEditor() != nil) else { return }
            window.makeFirstResponder(wantsFocus ? self : nil)
            if wantsFocus, !selectsAll { currentEditor()?.moveToEndOfDocument(nil) }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: AddressTextField
        init(_ parent: AddressTextField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            (notification.object as? Field)?.wantsFocus = false
            parent.isFocused = false
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline): parent.onSubmit()
            case #selector(NSResponder.cancelOperation): parent.isFocused = false
            default: return false
            }
            return true
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> Field {
        let field = Field()
        let coordinator = context.coordinator
        field.delegate = coordinator
        field.didFocus = { [weak coordinator] in coordinator?.parent.isFocused = true }
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.placeholderString = String(localized: "Gemini or Gopher address")
        field.setAccessibilityLabel(String(localized: "Address"))
        field.setAccessibilityIdentifier("address")
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.parent = self
        let isComposing = (field.currentEditor() as? NSTextView)?.hasMarkedText() ?? false
        if field.stringValue != text, !isComposing { field.stringValue = text }
        field.textColor = isInvalid ? .systemRed : .labelColor
        field.selectsAll = selectsAll
        field.wantsFocus = isFocused
        DispatchQueue.main.async { field.applyFocus() }
    }
}
#endif
