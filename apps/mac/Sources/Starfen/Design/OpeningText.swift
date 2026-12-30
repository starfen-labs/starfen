import SwiftUI

/// Words that keep to a line or two, and show whole while they are open: the other lines come out from under the first.
/// What is cut has a small arrow at its end, to tell that there is more.
struct OpeningText: View {
    let words: Text
    var size: CGFloat
    /// As quiet as a remark, if nothing else is said.
    var color: Color?
    /// How many lines are there while it is closed.
    var lines: Int
    let isOpen: Bool
    /// Whether the arrow is there. Where a click does something else, it would promise too much.
    var hasArrow = true
    @Environment(\.theme) private var theme
    /// Whether the words are the whole ones: the cut line comes back only once the others are folded away.
    @State private var isWhole = false

    init(_ words: Text, size: CGFloat = 11.5, color: Color? = nil, lines: Int = 1, isOpen: Bool, hasArrow: Bool = true) {
        (self.words, self.size, self.color, self.lines, self.isOpen, self.hasArrow) = (words, size, color, lines, isOpen, hasArrow)
    }

    init(text: String, size: CGFloat = 11.5, isOpen: Bool) { self.init(Text(text), size: size, isOpen: isOpen) }

    var body: some View {
        FirstLines(line: size * 1.22, open: isOpen ? 1 : 0) {
            words.lineLimit(lines).opacity(isWhole ? 0 : 1)
            words.fixedSize(horizontal: false, vertical: true).opacity(isWhole ? 1 : 0).accessibilityHidden(true)
            if hasArrow {
                Image(systemName: "chevron.down").font(.system(size: size * 0.74, weight: .semibold))
                    .foregroundStyle(theme.text3)
                    .rotationEffect(.degrees(isOpen ? -180 : 0)).accessibilityHidden(true)
            }
        }
        .font(.ui(size))
        .lineSpacing(2)
        .multilineTextAlignment(.leading)
        .foregroundStyle(color ?? theme.text3)
        .clipped()
        .onChange(of: isOpen, initial: true) {
            if isOpen { isWhole = true }
        }
        .task(id: isOpen) {
            guard !isOpen, isWhole else { return }
            try? await Task.sleep(for: .milliseconds(380))
            if !Task.isCancelled { isWhole = false }
        }
    }
}

/// Lays out words twice, cut and whole, and goes from the height of the one to that of the other.
private struct FirstLines: Layout {
    /// How high one line is.
    let line: CGFloat
    /// 0 for the first lines only, 1 for all of them.
    var open: CGFloat
    var animatableData: CGFloat {
        get { open }
        set { open = newValue }
    }

    /// How wide the words may be, and how high the first lines and all of them are then.
    private struct Measure {
        let width: CGFloat, first: CGFloat, whole: CGFloat
        var isCut: Bool { whole > first + 0.5 }
    }

    /// How much room the arrow takes, if there is one.
    private func mark(_ views: Subviews) -> CGFloat { views.count > 2 ? 18 : 0 }

    /// Only what doesn't fit makes room for the arrow.
    private func measure(_ width: CGFloat?, _ views: Subviews) -> Measure {
        let ideal = views[0].sizeThatFits(.unspecified), mark = mark(views)
        // While the room is shared out, it is asked how it would be with next to none. Nobody wants a word on each line then.
        guard let width, width > 40 + mark else { return Measure(width: width ?? ideal.width, first: ideal.height, whole: ideal.height) }
        func high(_ view: LayoutSubview, _ width: CGFloat) -> CGFloat { view.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
        let all = Measure(width: min(width, ideal.width), first: high(views[0], width), whole: high(views[1], width))
        guard all.isCut, mark > 0 else { return all }
        let words = width - mark
        return Measure(width: words, first: high(views[0], words), whole: high(views[1], words))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let own = measure(proposal.width, subviews)
        return CGSize(width: own.isCut ? own.width + mark(subviews) : own.width, height: own.first + (own.whole - own.first) * open)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let own = measure(bounds.width, subviews)
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(width: own.width, height: own.first))
        subviews[1].place(at: bounds.origin, proposal: ProposedViewSize(width: own.width, height: own.whole))
        guard subviews.count > 2 else { return }
        // Where there is nothing more to tell, the arrow is out of sight.
        let mark = CGPoint(x: own.isCut ? bounds.maxX - mark(subviews) / 2 : bounds.maxX + 200, y: bounds.minY + own.first - line / 2 + 0.5)
        subviews[2].place(at: mark, anchor: .center, proposal: .unspecified)
    }
}

/// The part of a row that opens its sentence with a click.
struct OpensStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(Rectangle()).opacity(configuration.isPressed ? 0.6 : 1)
    }
}
