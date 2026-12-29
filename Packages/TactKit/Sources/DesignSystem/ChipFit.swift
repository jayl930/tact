import CoreGraphics

/// Which chips are shown on one line, when the ones that don't fit are counted in a "+2" after them.
public enum ChipFit {
    /// Positions of the chips to show, in their order: as many as fit from the first, at least one. All of
    /// them while the line's width isn't known yet.
    /// - Parameters:
    ///   - more: The width of the "+2".
    ///   - keeping: The picked chip. When it would be left out it is shown last, in place of as many of
    ///     the others as it needs.
    public static func shown(_ widths: [CGFloat], in available: CGFloat, spacing: CGFloat, more: CGFloat, keeping: Int?) -> [Int] {
        guard available > 0 else {
            return Array(widths.indices)
        }
        var used: CGFloat = 0
        var count = widths.count
        for (index, width) in widths.enumerated() {
            let room = index == widths.count - 1 ? 0 : spacing + more
            if used + width + room > available {
                count = max(index, 1)
                break
            }
            used += width + spacing
        }
        guard let keeping, widths.indices.contains(keeping), keeping >= count else {
            return Array(0..<count)
        }
        // The others go from the last one on, until the picked one has room.
        while count > 0 {
            let others: CGFloat = widths.prefix(count).reduce(0) { $0 + $1 + spacing }
            let room = count + 1 == widths.count ? 0 : spacing + more
            if others + widths[keeping] + room <= available {
                break
            }
            count -= 1
        }
        return Array(0..<count) + [keeping]
    }
}
