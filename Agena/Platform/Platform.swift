import SwiftUI

#if os(macOS)
import AppKit
private typealias NativeRepresentable = NSViewRepresentable
#else
import UIKit
private typealias NativeRepresentable = UIViewRepresentable
#endif

#if os(macOS)
extension ToolbarContent {
    /// In a narrow window, other items move to the overflow menu first.
    @ToolbarContentBuilder func staysVisible() -> some ToolbarContent {
        if #available(macOS 26.1, *) { visibilityPriority(.high) } else { self }
    }
}
#endif

enum Pasteboard {
    static func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}

/// True while ⌘ is held on a Mac, to open links in a new tab.
var isCommandPressed: Bool {
    #if os(macOS)
    NSEvent.modifierFlags.contains(.command)
    #else
    false
    #endif
}

/// Read-only text that can be selected as a whole. Handles long documents.
struct PlainTextView: NativeRepresentable {
    let text: String
    let style: PageStyle

    #if os(macOS)
    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.drawsBackground = false
        if let view = scrollView.documentView as? NSTextView {
            view.isEditable = false
            view.isRichText = false
            view.usesFindBar = true
            view.drawsBackground = false
            view.textContainerInset = NSSize(width: 16, height: 16)
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let view = scrollView.documentView as? NSTextView else { return }
        scrollView.appearance = NSAppearance(named: context.environment.colorScheme == .dark ? .darkAqua : .aqua)
        if view.string != text { view.string = text }
        view.font = style.preformattedFont.platformFont(size: 13 * style.zoom)
        view.textColor = context.environment.pageColors.text.map { NSColor($0.color) } ?? .labelColor
    }
    #else
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isFindInteractionEnabled = true
        view.alwaysBounceVertical = true
        view.backgroundColor = .clear
        view.textContainerInset = UIEdgeInsets(top: 16, left: 12, bottom: 16, right: 12)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        if view.text != text { view.text = text }
        let size = UIFontMetrics(forTextStyle: .body).scaledValue(for: 14) * style.zoom
        view.font = style.preformattedFont.platformFont(size: size)
        view.textColor = context.environment.pageColors.text.map { UIColor($0.color) } ?? .label
    }
    #endif
}
