import AgenaCore
import SwiftUI

struct AddressField: View {
    @Bindable var browser: BrowserModel
    /// The compact bar has its own Cancel button, so the field offers to clear the text instead.
    var isCompact = false
    @State private var isFocused = false
    @State private var isInvalid = false

    private var pageAddress: String { browser.selectedTab.displayedURL?.string ?? "" }

    private var text: Binding<String> {
        Binding {
            browser.addressDraft ?? pageAddress
        } set: { text in
            guard text != browser.addressDraft ?? pageAddress else { return }
            browser.addressDraft = text
            isInvalid = false
        }
    }

    private func submit() {
        if browser.openAddress() { isFocused = false } else { isInvalid = true }
    }

    /// Always takes the same space, so that the address stays in place.
    @ViewBuilder private var siteButton: some View {
        let url = browser.selectedTab.displayedURL
        let identity = browser.identityURL.flatMap { browser.identities.identity(for: .gemini($0)) }
        Group {
            if isFocused || url == nil {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            } else if browser.certificateChange != nil {
                siteButton("Site Information", "lock.trianglebadge.exclamationmark", .orange, "Certificate changed")
            } else if let identity {
                siteButton("Certificate: \(identity.name)", "person.crop.circle.fill", .accentColor, "Encrypted")
            } else if url?.isEncrypted == false {
                siteButton("Site Information", "lock.open", .secondary, "Not encrypted")
            } else {
                siteButton("Site Information", "lock", .secondary, "Encrypted")
            }
        }
        .font(.subheadline)
        .frame(width: 20)
    }

    private func siteButton(
        _ label: LocalizedStringKey, _ symbol: String, _ color: Color, _ value: LocalizedStringKey
    ) -> some View {
        Button { browser.showSiteInfo() } label: {
            Image(systemName: symbol).foregroundStyle(color).frame(width: 28, height: 28).contentShape(.rect)
        }
        .help("Site Information")
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }

    var body: some View {
        let tab = browser.selectedTab
        HStack(spacing: 8) {
            siteButton
            AddressTextField(
                text: text, isFocused: $isFocused, isInvalid: isInvalid, showsClearButton: isCompact,
                selectsAll: browser.addressDraft ?? pageAddress == pageAddress, onSubmit: submit)
                // The compact bar tells taps from swipes itself.
                .allowsHitTesting(!isCompact || browser.addressDraft != nil)
                #if os(macOS)
                .overlay {
                    if !isFocused {
                        AddressDragArea(browser: browser) { browser.addressDraft = pageAddress }
                            .accessibilityHidden(true)
                    }
                }
                #else
                .overlay {
                    if !isCompact, !isFocused, tab.current != nil {
                        // A tap starts editing, and a long press takes the tab along.
                        Color.clear.contentShape(.rect)
                            .onTapGesture { browser.addressDraft = pageAddress }
                            .tabDrag(tab, in: browser)
                            .accessibilityHidden(true)
                    }
                }
                #endif

            if isInvalid {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.red)
                    .accessibilityLabel("Not a valid address")
            }
            if !isFocused, tab.current != nil {
                let isBookmarked = browser.isAddressBookmarked
                Button(isBookmarked ? "Remove Bookmark" : "Add Bookmark",
                       systemImage: isBookmarked ? "bookmark.fill" : "bookmark") {
                    browser.toggleBookmark()
                }
                .foregroundStyle(isBookmarked ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                // Until the page is there, the button would change the previous one.
                .disabled(tab.isLoading)
                .help(isBookmarked ? "Remove Bookmark" : "Add Bookmark")
            }
            if isFocused {
                if !isCompact {
                    Button("Cancel", systemImage: "xmark.circle.fill") { isFocused = false }
                        .foregroundStyle(.secondary)
                }
            } else if tab.isLoading {
                Button("Stop", systemImage: "xmark") { tab.stop() }
            } else if tab.current != nil {
                Button("Reload", systemImage: "arrow.clockwise") { tab.reload() }
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
        // The draft lives in the model, so editing continues when the layout changes.
        .onAppear { if browser.addressDraft != nil { isFocused = true } }
        .onChange(of: browser.addressDraft == nil) { _, isIdle in
            isFocused = !isIdle
        }
        .onChange(of: isFocused) { _, focused in
            isInvalid = false
            if focused {
                browser.addressDraft = browser.addressDraft ?? pageAddress
            } else {
                browser.addressDraft = nil
            }
        }
    }
}

/// Matches from bookmarks and history, shown over the page while an address is typed.
struct SuggestionList: View {
    let browser: BrowserModel
    let isCompact: Bool

    var body: some View {
        let suggestions = browser.suggestions
        if !suggestions.isEmpty {
            ViewThatFits(in: .vertical) {
                rows(suggestions)
                ScrollView { rows(suggestions) }.scrollDismissesKeyboard(.interactively)
            }
            .frame(maxWidth: 640)
            .background(.regularMaterial, in: .rect(cornerRadius: 20))
            .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isCompact ? .bottom : .top)
        }
    }

    private func rows(_ suggestions: [BrowserModel.Suggestion]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(suggestions) { suggestion in
                Button { browser.open(suggestion.url) } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: suggestion.title).lineLimit(1)
                            Text(verbatim: suggestion.url.string)
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    } icon: {
                        Image(systemName: suggestion.isBookmark ? "bookmark" : "clock")
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 6)
    }
}
