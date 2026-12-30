import SwiftUI

/// A tab by itself, while it is being dragged.
struct TabPill: View {
    let title: String

    var body: some View {
        Text(verbatim: title)
            .font(.callout.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
            .frame(height: 32)
            .background(.tint.opacity(0.22), in: .capsule)
            .background(.background, in: .capsule)
            .overlay { Capsule().strokeBorder(.tint.opacity(0.55), lineWidth: 1) }
            #if os(macOS)
            .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
            #endif
    }
}

#if os(iOS)
import UniformTypeIdentifiers

extension UTType {
    /// A tab being dragged within the app. Other apps get the page's address instead.
    static let agenaTab = UTType(exportedAs: "me.viknet.agena.tab")
}

extension View {
    /// Lets a tab be picked up with a long press.
    func tabDrag(_ tab: Tab, in browser: BrowserModel, isEnabled: Bool = true) -> some View {
        contentShape(.dragPreview, .capsule)
            .onDrag {
                guard isEnabled else { return NSItemProvider() }
                browser.app.draggedTab = tab
                let provider = NSItemProvider()
                if let url = tab.current?.displayURL.url { provider.registerObject(url as NSURL, visibility: .all) }
                provider.registerDataRepresentation(
                    forTypeIdentifier: UTType.agenaTab.identifier, visibility: .ownProcess
                ) { completion in
                    completion(Data(), nil)
                    return nil
                }
                return provider
            } preview: {
                TabPill(title: tab.title).frame(width: 220).contentShape(.dragPreview, .capsule)
            }
    }
}

/// Accepts a dragged tab: from the same window to change the order, or from another one.
struct TabDrop: DropDelegate {
    let browser: BrowserModel
    /// The place under the finger among a number of places. Nil means the end.
    var index: (_ location: CGPoint, _ slots: Int) -> Int? = { _, _ in nil }
    enum Reordering { case never, onEntry, continuous }
    /// When dragging within the window changes the order. A card moves away as soon as its place
    /// is taken, so only entering it counts.
    var reordering = Reordering.continuous

    private var tab: Tab? { browser.app.draggedTab }
    private var isOwn: Bool { browser.tabs.contains { $0 === tab } }

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.agenaTab]) && tab != nil }

    func dropEntered(info: DropInfo) { update(info, isEntry: true) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        update(info, isEntry: false)
        return DropProposal(operation: .move)
    }

    private func update(_ info: DropInfo, isEntry: Bool) {
        guard let tab else { return }
        if isOwn {
            // The other tabs make room while the finger moves.
            guard reordering == .continuous || (reordering == .onEntry && isEntry),
                  let index = index(info.location, browser.tabs.count) else { return }
            if browser.tabs.firstIndex(where: { $0 === tab }) != index {
                withAnimation(.snappy(duration: 0.25)) { browser.move(tab, to: index) }
            }
        } else {
            browser.dropUpdates += 1
            let index = index(info.location, browser.tabs.count + 1) ?? browser.tabs.count
            if browser.dropIndex != index { withAnimation(.snappy(duration: 0.25)) { browser.dropIndex = index } }
        }
    }

    func dropExited(info: DropInfo) {
        // Moving between the strip and the page leaves one and enters the other.
        let updates = browser.dropUpdates
        Task {
            try? await Task.sleep(for: .milliseconds(100))
            if browser.dropUpdates == updates { withAnimation(.snappy(duration: 0.25)) { browser.dropIndex = nil } }
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        guard let tab else { return false }
        let index = browser.dropIndex
        browser.dropIndex = nil
        browser.app.draggedTab = nil
        if !isOwn { browser.adopt(tab, at: index) }
        return true
    }
}
#endif
