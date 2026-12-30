import SwiftUI

/// Text with straight edges on both sides, which SwiftUI's own text doesn't offer.
struct JustifiedText {
    let text: String
    let font: PlatformFont
    let color: Color?
    var lineSpacing: CGFloat = 4

    fileprivate var attributed: NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .justified
        paragraph.lineSpacing = lineSpacing
        // Without hyphens, narrow columns get wide gaps.
        paragraph.hyphenationFactor = 1
        #if os(macOS)
        let color = color.map(NSColor.init) ?? .labelColor
        #else
        let color = color.map(UIColor.init) ?? .label
        #endif
        return NSAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: color, .paragraphStyle: paragraph,
        ])
    }

    /// The width to lay out for. Nil and infinity ask for the natural width.
    fileprivate func width(_ proposal: ProposedViewSize) -> CGFloat {
        guard let width = proposal.width, width.isFinite else { return 10_000 }
        return max(width, 1)
    }
}

#if os(macOS)
extension JustifiedText: NSViewRepresentable {
    func makeNSView(context: Context) -> NSTextView {
        // Measuring needs a layout manager.
        let view = NSTextView(usingTextLayoutManager: false)
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        return view
    }

    func updateNSView(_ view: NSTextView, context: Context) {
        view.appearance = NSAppearance(named: context.environment.colorScheme == .dark ? .darkAqua : .aqua)
        let attributed = attributed
        if view.textStorage?.isEqual(to: attributed) != true { view.textStorage?.setAttributedString(attributed) }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: NSTextView, context: Context) -> CGSize? {
        guard let container = view.textContainer, let manager = view.layoutManager else { return nil }
        let width = width(proposal)
        container.widthTracksTextView = false
        container.size = CGSize(width: width, height: .greatestFiniteMagnitude)
        manager.ensureLayout(for: container)
        let used = manager.usedRect(for: container)
        return CGSize(width: min(width, ceil(used.width)), height: ceil(used.height))
    }
}
#else
extension JustifiedText: UIViewRepresentable {
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        let attributed = attributed
        if !view.attributedText.isEqual(to: attributed) { view.attributedText = attributed }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: UITextView, context: Context) -> CGSize? {
        let width = width(proposal)
        let size = view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: min(width, ceil(size.width)), height: ceil(size.height))
    }
}
#endif
