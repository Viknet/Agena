#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// A tab being dragged within the app. Other apps get the page's address instead.
    static let agenaTab = UTType(exportedAs: "me.viknet.agena.tab")
}

extension View {
    /// Lets a tab be picked up with a long press, and other tabs be dropped in its place.
    func draggableTab(_ tab: Tab, in browser: BrowserModel) -> some View {
        onDrag {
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
        }
        .onDrop(of: [.agenaTab], delegate: TabDrop(browser: browser, target: tab))
    }
}

/// Moves a dragged tab to the place of another one, or to the end when there is no target.
struct TabDrop: DropDelegate {
    let browser: BrowserModel
    var target: Tab?

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.agenaTab]) && browser.app.draggedTab != nil
    }

    func dropEntered(info: DropInfo) {
        // Within a window the tabs make room while the finger moves.
        guard let tab = browser.app.draggedTab, let index = index(of: target),
              self.index(of: tab) != nil, tab !== target else { return }
        withAnimation(.snappy(duration: 0.25)) { browser.move(tab, to: index) }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        guard let tab = browser.app.draggedTab else { return false }
        browser.app.draggedTab = nil
        if index(of: tab) == nil { browser.adopt(tab, at: index(of: target)) }
        return true
    }

    private func index(of tab: Tab?) -> Int? { browser.tabs.firstIndex { $0 === tab } }
}
#endif
