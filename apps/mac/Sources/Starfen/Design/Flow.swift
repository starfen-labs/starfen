import StarfenKit
import SwiftUI

/// Never wider than the room it is given. A scroll view takes the width of what it scrolls,
/// so one line that is too wide would push the whole window apart. Here it is cut where the room ends.
struct NoWider: Layout {
    /// How much room it is given at most. It takes no more of that than it needs.
    var most = CGFloat.infinity

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let room = min(proposal.width ?? .infinity, most)
        guard room < .infinity else { return subviews.first?.sizeThatFits(proposal) ?? .zero }
        let size = subviews.first?.sizeThatFits(ProposedViewSize(width: room, height: proposal.height)) ?? .zero
        return CGSize(width: min(size.width, room), height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: proposal.height))
    }

    // Whatever is around it lines up with it, and doesn't ask every row of a long list where that lines up.
    func explicitAlignment(of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGFloat? { nil }
    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGFloat? { nil }
}

/// Gives a page that scrolls the height of what is in it, up to the room there is.
struct NoTaller: Layout {
    /// How much room it is given at most.
    var most = CGFloat.infinity

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let all = subviews[0].sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: all.width, height: min(all.height, most, proposal.height ?? .infinity))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// Parts in rows that wrap, as words do.
struct Flow: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat?
    /// Whether the rows end at the right, and take no more room than they need.
    var isTrailing = false

    private struct Row {
        var items: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(in: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + (lineSpacing ?? spacing) * CGFloat(max(0, rows.count - 1))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: isTrailing ? width : proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(in: bounds.width, subviews: subviews) {
            var x = isTrailing ? bounds.maxX - row.width : bounds.minX
            for index in row.items {
                let size = fit(subviews[index], in: bounds.width)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + (lineSpacing ?? spacing)
        }
    }

    /// As wide as it likes to be, but never wider than a whole line: then it has to make do with that.
    private func fit(_ subview: LayoutSubview, in width: CGFloat) -> CGSize {
        let size = subview.sizeThatFits(.unspecified)
        guard size.width > width, width.isFinite else { return size }
        return CGSize(width: width, height: subview.sizeThatFits(ProposedViewSize(width: width, height: nil)).height)
    }

    private func rows(in width: CGFloat, subviews: Subviews) -> [Row] {
        var rows = [Row()]
        for index in subviews.indices {
            let size = fit(subviews[index], in: width)
            var row = rows[rows.count - 1]
            if !row.items.isEmpty, row.width + spacing + size.width > width {
                rows.append(Row())
                row = Row()
            }
            row.width = row.items.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.items.append(index)
            rows[rows.count - 1] = row
        }
        return rows
    }
}

/// A thought: three rounds that grow as they rise from whoever thinks, as in a drawn story.
struct ThoughtMark: View {
    var size: CGFloat = 14

    /// Each round in a box of 24: where it is, and how large.
    static let rounds: [(x: CGFloat, y: CGFloat, radius: CGFloat)] = [(5.2, 18.8, 2.1), (10.6, 13.4, 3.1), (17.2, 7.4, 4.5)]

    var body: some View {
        let unit = size / 24
        ZStack {
            ForEach(0..<Self.rounds.count, id: \.self) { index in
                let round = Self.rounds[index]
                Circle()
                    .frame(width: round.radius * 2 * unit, height: round.radius * 2 * unit)
                    .position(x: round.x * unit, y: round.y * unit)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    /// How bright a round is at a moment, while someone thinks: they light up one after the other.
    static func glow(of index: Int, at time: Double) -> Double {
        0.38 + 0.62 * max(0, sin(time * 3.4 - Double(index) * 1.05))
    }
}

/// A line of the app's own words with `**strong**` parts, which are heavier and get the brightest color.
/// What an agent wrote is for `MarkText`, unless there is room for one line of it only.
func rich(_ text: String, strong: Color, size: CGFloat, weight: Font.Weight = .semibold) -> AttributedString {
    var string = AttributedString()
    for span in Markdown.words(of: text) {
        var part = AttributedString(span.text)
        if span.marks.contains(.strong) {
            part.foregroundColor = strong
            part.font = .ui(size, weight)
        }
        if span.marks.contains(.code) || span.marks.contains(.key) { part.font = .code(size * 0.93) }
        if span.marks.contains(.emphasis) { part.inlinePresentationIntent = .emphasized }
        if span.marks.contains(.struck) { part.strikethroughStyle = .single }
        string += part
    }
    return string
}
