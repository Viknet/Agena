import SwiftUI

/// How pages look. The user chooses it in the settings, and it's the same for all windows.
nonisolated struct PageStyle: Codable, Equatable, Sendable {
    /// A design of the system font, or the name of an installed font family.
    enum FontChoice: Codable, Hashable, Sendable {
        case sans, serif, rounded, monospaced
        case family(String)
    }

    enum HeadingAlignment: String, Codable, CaseIterable, Sendable { case leading, center, trailing }

    struct RGB: Codable, Equatable, Sendable {
        var red, green, blue: Double

        init(_ hex: UInt32) {
            red = Double(hex >> 16 & 0xFF) / 255
            green = Double(hex >> 8 & 0xFF) / 255
            blue = Double(hex & 0xFF) / 255
        }

        init(_ color: Color) {
            let color = color.resolve(in: EnvironmentValues())
            red = Double(min(max(color.red, 0), 1))
            green = Double(min(max(color.green, 0), 1))
            blue = Double(min(max(color.blue, 0), 1))
        }

        var color: Color { Color(.sRGB, red: red, green: green, blue: blue) }
        var isDark: Bool { 0.299 * red + 0.587 * green + 0.114 * blue < 0.5 }
    }

    /// Nil means the system's color.
    struct Colors: Codable, Equatable, Sendable {
        var background, text, heading, link, quote, preformatted: RGB?
    }

    var zoom = 1.0
    var textFont = FontChoice.sans
    var headingFont = FontChoice.sans
    var preformattedFont = FontChoice.monospaced
    var isJustified = false
    var headingAlignment = HeadingAlignment.leading
    /// Text starts where the labels of links do, which leaves a margin for their icons.
    var alignsTextWithLinks = false
    /// Leaves out spaces that authors used to move text around.
    var tidiesSpaces = false
    var hasBoldLinks = false
    var hasUnderlinedLinks = false
    var hasLinkIcons = true
    /// An emoji at the beginning of a link takes the place of its icon.
    var usesEmojiAsIcons = false
    /// Icons tell by their color and shape where a link leads.
    var hasColoredIcons = false
    var dimsVisitedLinks = false
    var light = Colors()
    var dark = Colors()

    func colors(for scheme: ColorScheme) -> Colors { scheme == .dark ? dark : light }

    // MARK: Zoom

    static let zoomRange = 0.5...3.0
    private static let zoomSteps = [0.5, 0.67, 0.75, 0.8, 0.9, 1, 1.1, 1.25, 1.5, 1.75, 2, 2.5, 3]

    mutating func zoomIn() { zoom = Self.zoomSteps.first { $0 > zoom + 0.01 } ?? zoom }
    mutating func zoomOut() { zoom = Self.zoomSteps.last { $0 < zoom - 0.01 } ?? zoom }

    mutating func zoom(by factor: Double) {
        let steps = (zoom * factor * 20).rounded() / 20
        zoom = min(max(steps, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
    }

    // MARK: Themes

    enum Theme: CaseIterable, Identifiable {
        case standard, paper, lagrange

        var id: Self { self }

        var style: PageStyle {
            var style = PageStyle()
            switch self {
            case .standard: break
            case .paper:
                style.textFont = .serif
                style.headingFont = .serif
                style.isJustified = true
                style.headingAlignment = .center
                style.hasUnderlinedLinks = true
                style.light = Colors(background: RGB(0xF8F2E4), text: RGB(0x33291C), heading: RGB(0x5B3A16),
                                     link: RGB(0x8A4210), quote: RGB(0x6E5F4B), preformatted: RGB(0x4A3D2C))
                style.dark = Colors(background: RGB(0x211C16), text: RGB(0xE4D9C6), heading: RGB(0xF0C48A),
                                    link: RGB(0xE8A264), quote: RGB(0xB5A791), preformatted: RGB(0xCFC2AD))
            // In the manner of the browser of the same name.
            case .lagrange:
                style.alignsTextWithLinks = true
                style.tidiesSpaces = true
                style.hasBoldLinks = true
                style.usesEmojiAsIcons = true
                style.hasColoredIcons = true
                style.dimsVisitedLinks = true
                style.light = Colors(heading: RGB(0x0A6170), link: RGB(0x1D3F44), quote: RGB(0x3F6D73))
                style.dark = Colors(heading: RGB(0x7FD1DC), link: RGB(0xCBE6E9), quote: RGB(0x93BDC3))
            }
            return style
        }
    }

    /// Everything but the zoom, which has nothing to do with a theme.
    mutating func apply(_ theme: Theme) {
        let zoom = zoom
        self = theme.style
        self.zoom = zoom
    }

    func matches(_ theme: Theme) -> Bool {
        var style = theme.style
        style.zoom = zoom
        return self == style
    }

    // MARK: Storage

    /// Settings that a file from an older version doesn't have keep their defaults.
    init(data: Data) throws {
        var values = try Self.values(JSONEncoder().encode(PageStyle()))
        values.merge(try Self.values(data)) { $1 }
        self = try JSONDecoder().decode(PageStyle.self, from: JSONSerialization.data(withJSONObject: values))
        zoom = min(max(zoom, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
    }

    init() {}

    private static func values(_ data: Data) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
    }
}

extension EnvironmentValues {
    /// The colors of the page around a view.
    @Entry var pageColors = PageStyle.Colors()
}

/// Gives a page its background and colors.
struct PageAppearance: ViewModifier {
    let style: PageStyle
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let colors = style.colors(for: scheme)
        content
            .environment(\.pageColors, colors)
            // On a dark background everything without a color of its own has to be light, and vice versa.
            .environment(\.colorScheme, colors.background.map { $0.isDark ? .dark : .light } ?? scheme)
            .background { colors.background?.color.ignoresSafeArea() }
    }
}

// MARK: Fonts

#if os(macOS)
import AppKit
typealias PlatformFont = NSFont
typealias PlatformColor = NSColor
#else
import UIKit
typealias PlatformFont = UIFont
typealias PlatformColor = UIColor
#endif

extension PageStyle.FontChoice {
    static let designs: [Self] = [.sans, .serif, .rounded, .monospaced]

    var name: String {
        switch self {
        case .sans: String(localized: "System")
        case .serif: String(localized: "Serif")
        case .rounded: String(localized: "Rounded")
        case .monospaced: String(localized: "Monospaced")
        case .family(let name): name
        }
    }

    private var design: Font.Design {
        switch self {
        case .serif: .serif
        case .rounded: .rounded
        case .monospaced: .monospaced
        default: .default
        }
    }

    func font(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        if case .family(let name) = self { return .custom(name, fixedSize: size).weight(weight) }
        return .system(size: size, weight: weight, design: design)
    }

    func platformFont(size: CGFloat) -> PlatformFont {
        #if os(macOS)
        if case .family(let name) = self {
            return NSFontManager.shared.font(withFamily: name, traits: [], weight: 5, size: size) ?? .systemFont(ofSize: size)
        }
        let system = NSFont.systemFont(ofSize: size)
        let design: NSFontDescriptor.SystemDesign = switch self {
        case .serif: .serif
        case .rounded: .rounded
        case .monospaced: .monospaced
        default: .default
        }
        return system.fontDescriptor.withDesign(design).flatMap { NSFont(descriptor: $0, size: size) } ?? system
        #else
        if case .family(let name) = self {
            return UIFont(descriptor: UIFontDescriptor(fontAttributes: [.family: name]), size: size)
        }
        let system = UIFont.systemFont(ofSize: size)
        let design: UIFontDescriptor.SystemDesign = switch self {
        case .serif: .serif
        case .rounded: .rounded
        case .monospaced: .monospaced
        default: .default
        }
        return system.fontDescriptor.withDesign(design).map { UIFont(descriptor: $0, size: size) } ?? system
        #endif
    }

    /// Installed font families that contain letters.
    static let families: [String] = {
        #if os(macOS)
        NSFontManager.shared.availableFontFamilies.filter { !$0.hasPrefix(".") }.sorted()
        #else
        UIFont.familyNames.filter { !$0.hasPrefix(".") }.sorted()
        #endif
    }()

    /// Those whose letters all have the same width, which drawings need.
    static let monospacedFamilies: [String] = families.filter { name in
        #if os(macOS)
        NSFontManager.shared.font(withFamily: name, traits: [], weight: 5, size: 12)?.isFixedPitch ?? false
        #else
        UIFont(descriptor: UIFontDescriptor(fontAttributes: [.family: name]), size: 12)
            .fontDescriptor.symbolicTraits.contains(.traitMonoSpace)
        #endif
    }
}
