import AgenaCore
import SwiftUI

/// All settings: a window with tabs on the Mac, one list elsewhere.
struct SettingsView: View {
    @Bindable var app: AppModel
    @AppStorage(TabStrip.alwaysShownKey) private var alwaysShowsTabBar = false
    #if os(iOS)
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    var body: some View {
        #if os(macOS)
        TabView {
            SwiftUI.Tab("Pages", systemImage: "textformat") {
                VStack(spacing: 0) {
                    StylePreview(style: app.style).frame(height: 230)
                    Divider()
                    Form { StyleSections(style: $app.style) }.formStyle(.grouped)
                }
            }
            SwiftUI.Tab("Tabs", systemImage: "square.on.square") {
                Form { Toggle("Always Show Tab Bar", isOn: $alwaysShowsTabBar) }.formStyle(.grouped)
            }
            SwiftUI.Tab("Certificates", systemImage: "person.crop.circle") {
                NavigationStack { IdentitySettings(identities: app.identities) }
            }
        }
        .frame(width: 520, height: 680)
        #else
        NavigationStack {
            Form {
                Section {
                    NavigationLink("Certificates") { IdentitySettings(identities: app.identities) }
                    if sizeClass != .compact { Toggle("Always Show Tab Bar", isOn: $alwaysShowsTabBar) }
                }
                Section("Preview") {
                    StylePreview(style: app.style).frame(height: 260).listRowInsets(EdgeInsets())
                }
                StyleSections(style: $app.style)
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                }
            }
        }
        #endif
    }
}

/// A short page that contains everything the settings change.
private struct StylePreview: View {
    let style: PageStyle
    @ScaledMetric(relativeTo: .body) private var textSize: CGFloat = 17

    /// Not much larger than normal, because the preview is small.
    private var size: CGFloat { textSize * min(style.zoom, 1.3) }

    private static let document = GemtextDocument("""
        # The Slow Garden
        Notes from a small balcony, written when the kettle is on.  The beans have reached the railing, and the thyme is taking over everything else.
        => /seeds 🌱 Seeds to swap this spring
        => /rain Catching rain in a city flat
        => https://example.org My old website
        > Whoever plants a tree is thinking of someone else.
        ```
        beans  12   thyme  3
        ```
        """)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(Self.document.blocks.enumerated()), id: \.offset) { _, block in
                    GemtextBlockView(block: block, style: style, size: size) { reference, label in
                        let isWeb = reference.hasPrefix("https")
                        LinkLabel(label: label ?? reference, symbol: isWeb ? "arrow.up.right" : "arrow.right",
                                  destination: isWeb ? .web : .sameSite, style: style, size: size,
                                  isVisited: style.dimsVisitedLinks && reference == "/rain")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .font(style.textFont.font(size: size))
        .modifier(PageAppearance(style: style))
        .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview")
    }
}

private struct StyleSections: View {
    @Binding var style: PageStyle
    @State private var scheme = ColorScheme.light
    @Environment(\.colorScheme) private var currentScheme

    var body: some View {
        Section("Theme") {
            HStack {
                ForEach(PageStyle.Theme.allCases) { theme in
                    Button { style.apply(theme) } label: { ThemeSample(theme: theme, isSelected: style.matches(theme)) }
                        .buttonStyle(.plain)
                }
            }
        }

        Section("Text") {
            LabeledContent("Zoom") {
                HStack(spacing: 12) {
                    Button("Smaller", systemImage: "minus") { style.zoomOut() }
                        .disabled(style.zoom <= PageStyle.zoomRange.lowerBound)
                    Text(style.zoom, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit().frame(minWidth: 48)
                    Button("Larger", systemImage: "plus") { style.zoomIn() }
                        .disabled(style.zoom >= PageStyle.zoomRange.upperBound)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
            }
            fontPicker("Text Font", $style.textFont)
            fontPicker("Heading Font", $style.headingFont)
            fontPicker("Preformatted Font", $style.preformattedFont, isMonospaced: true)
            Picker("Headings", selection: $style.headingAlignment) {
                Text("Left").tag(PageStyle.HeadingAlignment.leading)
                Text("Centered").tag(PageStyle.HeadingAlignment.center)
                Text("Right").tag(PageStyle.HeadingAlignment.trailing)
            }
            Toggle("Justify Paragraphs", isOn: $style.isJustified)
            Toggle("Tidy Up Spaces", isOn: $style.tidiesSpaces)
        }

        Section {
            Toggle("Bold", isOn: $style.hasBoldLinks)
            Toggle("Underlined", isOn: $style.hasUnderlinedLinks)
            Toggle("Dim Visited Links", isOn: $style.dimsVisitedLinks)
            Toggle("Icons", isOn: $style.hasLinkIcons)
            Group {
                Toggle("Color Icons by Destination", isOn: $style.hasColoredIcons)
                Toggle("Use Emoji as Icons", isOn: $style.usesEmojiAsIcons)
                Toggle("Align Text With Links", isOn: $style.alignsTextWithLinks)
            }
            .disabled(!style.hasLinkIcons)
        } header: {
            Text("Links")
        }

        Section {
            Picker("Appearance", selection: $scheme) {
                Text("Light").tag(ColorScheme.light)
                Text("Dark").tag(ColorScheme.dark)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .onAppear { scheme = currentScheme }
            color("Background", \.background, standard: scheme == .dark ? .black : .white)
            color("Text", \.text, standard: scheme == .dark ? .white : .black)
            color("Headings", \.heading, standard: colors.wrappedValue.text?.color ?? (scheme == .dark ? .white : .black))
            color("Links", \.link, standard: .accentColor)
            color("Quotes", \.quote, standard: .gray)
            color("Preformatted Text", \.preformatted,
                  standard: colors.wrappedValue.text?.color ?? (scheme == .dark ? .white : .black))
        } header: {
            Text("Colors")
        } footer: {
            Text("Pages use the light or the dark colors, whichever your device shows at the time.")
        }
    }

    private var colors: Binding<PageStyle.Colors> { scheme == .dark ? $style.dark : $style.light }

    private func color(
        _ title: LocalizedStringKey, _ path: WritableKeyPath<PageStyle.Colors, PageStyle.RGB?>, standard: Color
    ) -> some View {
        let colors = colors
        return HStack {
            Text(title)
            Spacer()
            if colors.wrappedValue[keyPath: path] != nil {
                Button("Use Standard Color", systemImage: "arrow.uturn.backward") { colors.wrappedValue[keyPath: path] = nil }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Use Standard Color")
            }
            ColorPicker(title, selection: Binding {
                colors.wrappedValue[keyPath: path]?.color ?? standard
            } set: {
                colors.wrappedValue[keyPath: path] = PageStyle.RGB($0)
            }, supportsOpacity: false)
            .labelsHidden()
        }
    }

    private func fontPicker(
        _ title: LocalizedStringKey, _ selection: Binding<PageStyle.FontChoice>, isMonospaced: Bool = false
    ) -> some View {
        let families = isMonospaced ? PageStyle.FontChoice.monospacedFamilies : PageStyle.FontChoice.families
        return Picker(title, selection: selection) {
            ForEach(isMonospaced ? [.monospaced] : PageStyle.FontChoice.designs, id: \.self) { Text(verbatim: $0.name).tag($0) }
            Divider()
            // A font can be missing on this device, or have been removed.
            if case .family(let name) = selection.wrappedValue, !families.contains(name) {
                Text(verbatim: name).tag(selection.wrappedValue)
            }
            ForEach(families, id: \.self) { Text(verbatim: $0).tag(PageStyle.FontChoice.family($0)) }
        }
    }
}

private struct ThemeSample: View {
    let theme: PageStyle.Theme
    let isSelected: Bool
    @Environment(\.colorScheme) private var scheme

    private var name: LocalizedStringKey {
        switch theme {
        case .standard: "Standard"
        case .paper: "Paper"
        case .lagrange: "Lagrange"
        }
    }

    var body: some View {
        let style = theme.style, colors = style.colors(for: scheme)
        VStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "Aa").font(style.headingFont.font(size: 22, weight: .bold))
                    .foregroundStyle(colors.heading?.color ?? .primary)
                Text(verbatim: "Link").font(style.textFont.font(size: 13, weight: style.hasBoldLinks ? .semibold : .regular))
                    .underline(style.hasUnderlinedLinks)
                    .foregroundStyle(colors.link?.color ?? .accentColor)
            }
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(colors.background.map { AnyShapeStyle($0.color) } ?? AnyShapeStyle(.background), in: .rect(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.separator), lineWidth: isSelected ? 2 : 1)
            }
            Text(name).font(.caption)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// The certificates: create, import, export and delete.
private struct IdentitySettings: View {
    let identities: Identities

    var body: some View {
        Form {
            Section {
                AddIdentityMenu(identities: identities)
            } footer: {
                Text("Import takes a PEM file with a certificate and its private key, or two files. Open a certificate to export both as one file.")
            }
            Section {
                if identities.items.isEmpty { Text("No Certificates").foregroundStyle(.secondary) }
                IdentityRows(identities: identities, items: identities.items)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Certificates")
        .modifier(IdentityFailureAlert(identities: identities))
        .onAppear { identities.refresh() }
    }
}
