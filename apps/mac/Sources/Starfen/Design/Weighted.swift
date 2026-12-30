import SwiftUI

/// A row whose parts share the width by weight, as `flex` does on the web.
struct WeightedRow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let height = subviews.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0
        let ideal = subviews.map { $0.sizeThatFits(.unspecified).width }.reduce(0, +) + spacing * CGFloat(max(0, subviews.count - 1))
        return CGSize(width: proposal.width ?? ideal, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let total = subviews.map { $0[Weight.self] }.reduce(0, +)
        let free = bounds.width - spacing * CGFloat(max(0, subviews.count - 1))
        var x = bounds.minX
        for subview in subviews {
            let width = total > 0 ? free * subview[Weight.self] / total : 0
            subview.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width + spacing
        }
    }
}

nonisolated private struct Weight: LayoutValueKey {
    static let defaultValue: CGFloat = 1
}

extension View {
    /// How much of a weighted row this part takes, next to the others.
    func weight(_ weight: CGFloat) -> some View {
        layoutValue(key: Weight.self, value: weight)
    }
}
