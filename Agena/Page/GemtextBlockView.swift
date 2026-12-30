import AgenaCore
import SwiftUI

/// One block of a page in the user's style. Links come from outside, because only they do something.
struct GemtextBlockView<Link: View>: View {
    let block: GemtextBlock
    let style: PageStyle
    /// The size of normal text, including the zoom.
    let size: CGFloat
    @ViewBuilder let link: (_ reference: String, _ label: String?) -> Link
    @Environment(\.pageColors) private var colors

    private var textColor: AnyShapeStyle { colors.text.map { AnyShapeStyle($0.color) } ?? AnyShapeStyle(.primary) }
    private var margin: CGFloat { style.alignsTextWithLinks && style.hasLinkIcons ? LinkLabel.margin(size) : 0 }

    var body: some View {
        switch block {
        case .text(let text):
            paragraph(style.tidiesSpaces ? Self.tidy(text) : text).padding(.leading, margin)

        case .heading(let level, let text):
            Text(verbatim: text)
                .font(style.headingFont.font(size: size * [1.75, 1.4, 1.15][level - 1], weight: .bold))
                .foregroundStyle(colors.heading.map { AnyShapeStyle($0.color) } ?? textColor)
                .multilineTextAlignment(style.headingAlignment.text)
                .frame(maxWidth: .infinity, alignment: style.headingAlignment.frame)
                .padding(.top, level == 1 ? 8 : 12)
                .textSelection(.enabled)
                .accessibilityAddTraits(.isHeader)
                .accessibilityHeading([.h1, .h2, .h3][level - 1])

        case .list(let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(verbatim: "•").foregroundStyle(.secondary).accessibilityHidden(true)
                        Text(verbatim: item).textSelection(.enabled)
                    }
                }
            }
            .foregroundStyle(textColor)
            .padding(.leading, margin)

        case .quote(let text):
            Text(verbatim: text)
                .italic()
                .foregroundStyle(colors.quote.map { AnyShapeStyle($0.color) } ?? AnyShapeStyle(.secondary))
                .textSelection(.enabled)
                .padding(.leading, 16)
                .overlay(alignment: .leading) { Capsule().fill(.tertiary).frame(width: 3) }
                .padding(.leading, margin)

        case .link(let reference, let label):
            link(reference, label)

        case .menuText(let text, let columns):
            MenuText(text: text, columns: columns, font: style.preformattedFont, size: size * 0.82)
                .foregroundStyle(textColor)

        case .preformatted(let alt, let text):
            ScrollView(.horizontal) {
                Text(verbatim: text)
                    .font(style.preformattedFont.font(size: size * 0.82))
                    .foregroundStyle(colors.preformatted.map { AnyShapeStyle($0.color) } ?? textColor)
                    .fixedSize()
                    .textSelection(.enabled)
                    .padding(12)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .environment(\.layoutDirection, .leftToRight)
            .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 10))
            // Reading ASCII art aloud is useless when its author described it.
            .accessibilityElement(children: alt == nil ? .contain : .ignore)
            .accessibilityLabel(Text(verbatim: alt ?? "Preformatted text"))
        }
    }

    @ViewBuilder private func paragraph(_ text: String) -> some View {
        if style.isJustified {
            JustifiedText(text: text, font: style.textFont.platformFont(size: size), color: colors.text?.color)
        } else {
            Text(verbatim: text).foregroundStyle(textColor).lineSpacing(4).textSelection(.enabled)
        }
    }

    /// Removes spaces at the beginning of lines, and all but one between words.
    static func tidy(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.split(whereSeparator: { $0 == " " || $0 == "\t" }).joined(separator: " ") }
            .joined(separator: "\n")
    }
}

private extension PageStyle.HeadingAlignment {
    var text: TextAlignment {
        switch self {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }

    var frame: Alignment {
        switch self {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }
}

/// Text of a Gopher menu. Its lines must not wrap, because they often form tables and drawings,
/// so narrow screens get smaller letters.
private struct MenuText: View {
    let text: String
    let columns: Int
    let font: PageStyle.FontChoice
    let size: CGFloat

    var body: some View {
        ViewThatFits(in: .horizontal) {
            ForEach([1, 0.9, 0.8, 0.7, 0.65, 0.6, 0.55, 0.5, 0.45, 0.4, 0.35, 0.3, 0.25, 0.2, 0.15] as [CGFloat],
                    id: \.self) { line(scale: $0) }
        }
        .environment(\.layoutDirection, .leftToRight)
    }

    private func line(scale: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // As wide as the widest line of the whole menu, so all its parts get the same size.
            Text(verbatim: String(repeating: "0", count: columns))
                .lineLimit(1)
                .fixedSize()
                .frame(height: 0)
                .hidden()
                .accessibilityHidden(true)
            Text(verbatim: text).textSelection(.enabled)
        }
        .font(font.font(size: size * scale))
    }
}

/// What a link looks like.
struct LinkLabel: View {
    enum Destination { case sameSite, otherSite, gopher, web, mail, other }

    let label: String
    let symbol: String
    let destination: Destination
    let style: PageStyle
    let size: CGFloat
    var isUsable = true
    var isVisited = false
    @Environment(\.pageColors) private var colors

    private static let spacing: CGFloat = 10
    private static func iconWidth(_ size: CGFloat) -> CGFloat { size * 16 / 17 }
    /// The distance from the left edge to the label.
    static func margin(_ size: CGFloat) -> CGFloat { iconWidth(size) + spacing }

    private var iconColor: AnyShapeStyle {
        guard style.hasColoredIcons else { return AnyShapeStyle(.secondary) }
        return switch destination {
        case .sameSite, .otherSite: AnyShapeStyle(.teal)
        case .gopher: AnyShapeStyle(.green)
        case .web, .mail, .other: AnyShapeStyle(.orange)
        }
    }

    private var iconSymbol: String {
        switch destination {
        case .mail: "envelope"
        case .otherSite where style.hasColoredIcons: "globe"
        case .web where style.hasColoredIcons: "globe"
        default: symbol
        }
    }

    var body: some View {
        let parts = style.usesEmojiAsIcons && style.hasLinkIcons ? Self.split(label) : (nil, label)
        HStack(alignment: .firstTextBaseline, spacing: Self.spacing) {
            if style.hasLinkIcons {
                Group {
                    if let emoji = parts.0 {
                        Text(verbatim: emoji).font(.system(size: size * 0.85)).fixedSize()
                    } else {
                        Image(systemName: iconSymbol).font(.system(size: size * 0.7, weight: .bold)).foregroundStyle(iconColor)
                    }
                }
                // Icons differ in width, but labels should line up.
                .frame(width: Self.iconWidth(size), alignment: .leading)
                .accessibilityHidden(true)
            }
            Text(verbatim: parts.1)
                .fontWeight(style.hasBoldLinks && !isVisited ? .semibold : nil)
                .underline(style.hasUnderlinedLinks)
                .foregroundStyle(!isUsable ? AnyShapeStyle(.secondary)
                                 : colors.link.map { AnyShapeStyle($0.color) } ?? AnyShapeStyle(.tint))
                .multilineTextAlignment(.leading)
        }
        .opacity(isVisited ? 0.65 : 1)
        .padding(.vertical, 3)
        .contentShape(.rect)
    }

    /// Separates an emoji at the beginning from the rest, if there is a rest.
    static func split(_ label: String) -> (String?, String) {
        guard let first = label.first, first.isEmoji else { return (nil, label) }
        let rest = label.dropFirst().trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? (nil, label) : (String(first), rest)
    }
}

private extension Character {
    /// Digits and some signs count as emoji in Unicode, but only with a special character after them.
    var isEmoji: Bool {
        guard let first = unicodeScalars.first else { return false }
        return first.properties.isEmojiPresentation
            || (first.properties.isEmoji && unicodeScalars.contains { $0.value == 0xFE0F })
    }
}
