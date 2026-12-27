import CoreGraphics

/// Positions equal-width tabs, keeping them off a fold that crosses the strip.
public enum TabStripLayout {
    /// Returns nil when tabs would be narrower than `minimum` and the strip should scroll instead.
    public static func frames(
        count: Int, width: CGFloat, fold: ClosedRange<CGFloat>?, spacing: CGFloat, minimum: CGFloat
    ) -> [ClosedRange<CGFloat>]? {
        guard count > 0 else { return [] }
        guard let fold, fold.lowerBound > minimum, width - fold.upperBound > minimum, count > 1 else {
            // A single tab has nowhere to split, so it uses the larger side.
            if let fold, count == 1, fold.lowerBound > 0, fold.upperBound < width {
                let leading = fold.lowerBound >= width - fold.upperBound
                return [leading ? 0...fold.lowerBound : fold.upperBound...width]
            }
            return split(count, in: 0...width, spacing: spacing, minimum: minimum)
        }
        let leading = fold.lowerBound
        let trailing = width - fold.upperBound
        let ideal = (CGFloat(count) * leading / (leading + trailing)).rounded()
        let leadingCount = min(max(Int(ideal), 1), count - 1)
        guard let first = split(leadingCount, in: 0...leading, spacing: spacing, minimum: minimum),
              let second = split(
                count - leadingCount, in: fold.upperBound...width, spacing: spacing, minimum: minimum)
        else { return nil }
        return first + second
    }

    private static func split(
        _ count: Int, in range: ClosedRange<CGFloat>, spacing: CGFloat, minimum: CGFloat
    ) -> [ClosedRange<CGFloat>]? {
        let available = range.upperBound - range.lowerBound - spacing * CGFloat(count - 1)
        let width = available / CGFloat(count)
        guard width >= minimum || (count == 1 && width > 0) else { return nil }
        return (0..<count).map { index in
            let start = range.lowerBound + CGFloat(index) * (width + spacing)
            return start...(start + width)
        }
    }
}
