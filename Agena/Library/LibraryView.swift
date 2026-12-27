import AgenaCore
import SwiftUI

struct LibraryView: View {
    private enum Section { case bookmarks, history }

    let browser: BrowserModel
    @State private var section = Section.bookmarks
    @State private var search = ""
    @State private var renamed: Bookmark?
    @State private var newTitle = ""
    @State private var confirmsClearing = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                switch section {
                case .bookmarks: bookmarkRows
                case .history: historyRows
                }
            }
            .overlay { if isEmpty { emptyMessage } }
            .searchable(text: $search)
            .safeAreaInset(edge: .top) {
                Picker("Show", selection: $section) {
                    Text("Bookmarks").tag(Section.bookmarks)
                    Text("History").tag(Section.history)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal)
                .padding(.vertical, 6)
            }
            .navigationTitle("Library")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                }
                if section == .history {
                    ToolbarItem(placement: .destructiveAction) {
                        Button("Clear History", role: .destructive) { confirmsClearing = true }
                            .disabled(browser.history.visits.isEmpty)
                    }
                }
            }
            .confirmationDialog("Clear all history?", isPresented: $confirmsClearing) {
                Button("Clear History", role: .destructive) { browser.history.clear() }
            }
            .alert("Rename Bookmark", isPresented: .init(
                get: { renamed != nil }, set: { if !$0 { renamed = nil } }
            ), presenting: renamed) { bookmark in
                TextField("Title", text: $newTitle)
                Button("Rename") { browser.bookmarks.rename(bookmark.id, to: newTitle) }
                Button("Cancel", role: .cancel) {}
            }
        }
        .onEscape(isEnabled: search.isEmpty) { dismiss() }
        #if os(macOS)
        .frame(width: 560, height: 480)
        #endif
    }

    private var bookmarks: [Bookmark] {
        search.isEmpty ? browser.bookmarks.items : browser.bookmarks.items.filter {
            $0.title.localizedStandardContains(search) || $0.url.string.localizedStandardContains(search)
        }
    }

    private var isEmpty: Bool {
        section == .bookmarks ? bookmarks.isEmpty : browser.history.matching(search).isEmpty
    }

    @ViewBuilder private var emptyMessage: some View {
        if !search.isEmpty {
            ContentUnavailableView.search(text: search)
        } else if section == .bookmarks {
            ContentUnavailableView("No Bookmarks", systemImage: "bookmark",
                                   description: Text("Add the current page from its page menu."))
        } else {
            ContentUnavailableView("No History", systemImage: "clock")
        }
    }

    private var bookmarkRows: some View {
        ForEach(bookmarks) { bookmark in
            row(bookmark.title, bookmark.url) { browser.bookmarks.remove(bookmark.url) } menu: {
                Button("Rename…", systemImage: "pencil") {
                    newTitle = bookmark.title
                    renamed = bookmark
                }
            }
        }
    }

    private var historyRows: some View {
        ForEach(browser.history.matching(search)) { visit in
            row(visit.title, visit.url, date: visit.date) { browser.history.remove(visit.url) } menu: {}
        }
    }

    private func row(
        _ title: String, _ url: GeminiURL, date: Date? = nil,
        delete: @escaping () -> Void, @ViewBuilder menu: () -> some View
    ) -> some View {
        Button {
            browser.open(url)
            dismiss()
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).lineLimit(1)
                HStack {
                    Text(verbatim: url.string).lineLimit(1)
                    Spacer()
                    if let date { Text(date, format: .relative(presentation: .named)) }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .swipeActions { Button("Delete", systemImage: "trash", role: .destructive, action: delete) }
        .contextMenu {
            Button("Open in New Tab", systemImage: "plus.square.on.square") {
                browser.openInNewTab(url, select: true)
                dismiss()
            }
            menu()
            Button("Delete", systemImage: "trash", role: .destructive, action: delete)
        }
    }
}
