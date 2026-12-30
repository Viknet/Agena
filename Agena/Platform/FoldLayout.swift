import SwiftUI

// Everything specific to the fold of an iPhone Duo. The page itself scrolls across it.

extension GeometryProxy {
    /// Horizontal extent of a fold that currently splits this view into left and right parts.
    nonisolated var verticalFold: ClosedRange<CGFloat>? {
        guard #available(anyAppleOS 27.1, *) else { return nil }
        return reservedRegions(kind: .division)
            .filter { $0.isActive && $0.frame.minX > 0 && $0.frame.maxX < size.width }
            .map { $0.frame.minX...$0.frame.maxX }
            .first
    }
}

#if os(iOS)
extension ToolbarContent {
    /// Keeps a wide item in the top bar. An iPhone Duo moves its bar buttons to the side,
    /// where an item like the address field has no room and would be left out.
    @ToolbarContentBuilder func staysHorizontal() -> some ToolbarContent {
        if #available(anyAppleOS 27.1, *) {
            axisBehavior(.horizontalOnly)
        } else {
            self
        }
    }
}
#endif

enum FoldLayout {
    /// Grid columns that leave a gap where the fold is.
    static func columns(width: CGFloat, fold: ClosedRange<CGFloat>?, inset: CGFloat) -> [GridItem] {
        let spacing: CGFloat = 16
        func count(_ width: CGFloat) -> Int { max(1, Int((width + spacing) / (150 + spacing))) }
        func items(_ width: CGFloat) -> [GridItem] {
            let count = count(width)
            let item = max(1, (width - spacing * CGFloat(count - 1)) / CGFloat(count))
            return Array(repeating: GridItem(.fixed(item), spacing: spacing), count: count)
        }
        guard let fold else { return items(max(1, width)) }
        let leading = fold.lowerBound - inset
        let trailing = width + inset - fold.upperBound
        guard leading > 100, trailing > 100 else { return items(max(1, width)) }
        var first = items(leading)
        first[first.count - 1].spacing = fold.upperBound - fold.lowerBound
        return first + items(trailing)
    }
}
