import AgenaCore
import Foundation

/// Offers the page in front to the user's other devices, at the position where they are reading.
final class Handoff {
    /// Listed in Info.plist, so that the system knows which app can continue it.
    static let activityType = "me.viknet.Agena.page"

    struct Place: Equatable {
        let url: PageURL
        let title: String
        var scroll: ScrollAnchor?

        /// Nil without a page. Answers to private prompts are never part of it.
        init?(_ entry: Entry?) {
            guard let entry else { return nil }
            url = entry.displayURL
            title = entry.title
            scroll = entry.scroll
        }

        init?(userInfo: [AnyHashable: Any]?) {
            guard let string = userInfo?["url"] as? String, let url = try? PageURL(string) else { return nil }
            self.url = url
            title = userInfo?["title"] as? String ?? ""
            if let block = userInfo?["block"] as? Int, let fraction = userInfo?["fraction"] as? Double,
               block >= 0, (0...1).contains(fraction) {
                scroll = ScrollAnchor(block: block, fraction: fraction)
            }
        }

        var userInfo: [AnyHashable: Any] {
            var info: [AnyHashable: Any] = ["url": url.string, "title": title]
            if let scroll {
                info["block"] = scroll.block
                info["fraction"] = scroll.fraction
            }
            return info
        }
    }

    /// Off in tests, whose pages shouldn't appear on other devices.
    private let isEnabled: Bool
    private(set) var place: Place?
    private var activity: NSUserActivity?

    init(isEnabled: Bool) { self.isEnabled = isEnabled }

    func offer(_ place: Place?) {
        guard place != self.place else { return }
        let isSamePage = place?.url == self.place?.url
        self.place = place
        guard isEnabled else { return }
        if !isSamePage {
            activity?.invalidate()
            activity = nil
        }
        guard let place else { return }
        let activity = activity ?? NSUserActivity(activityType: Self.activityType)
        activity.title = place.title
        activity.userInfo = place.userInfo
        activity.requiredUserInfoKeys = ["url"]
        // SwiftUI on the Mac only passes on activities that have one.
        activity.targetContentIdentifier = "page"
        activity.isEligibleForHandoff = true
        activity.isEligibleForSearch = false
        activity.needsSave = true
        if self.activity == nil { activity.becomeCurrent() }
        self.activity = activity
    }

    /// After the app comes back to the front.
    func resume() { activity?.becomeCurrent() }
}
