import StarfenKit
import SwiftUI

/// Something long on a ground of its own: how it begins, and all of it once that is asked for.
struct LongPage<Content: View>: View {
    let isLong: Bool
    @ViewBuilder var content: Content
    @Environment(\.theme) private var theme
    @State private var isWhole = false

    var body: some View {
        let isCut = isLong && !isWhole
        VStack(spacing: 0) {
            CutLayout(most: isLong ? 236 : nil, open: isWhole ? 1 : 0) { content }
                .clipped()
                .mask {
                    VStack(spacing: 0) {
                        Color.black
                        LinearGradient(colors: [.black, .black.opacity(isCut ? 0 : 1)], startPoint: .top, endPoint: .bottom).frame(height: 40)
                    }
                }
            if isLong {
                Button { withAnimation(Motion.fold) { isWhole.toggle() } } label: {
                    Text(isWhole ? "Show less" : "Show all of it").font(.ui(12, .medium)).foregroundStyle(theme.text2)
                        .turns(isWhole, .swaps)
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(OpensStyle())
            }
        }
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(theme.well))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// One view as high as it is, or up to a height as long as it is closed. It goes from the one to the other.
private struct CutLayout: Layout {
    let most: CGFloat?
    var open: CGFloat

    var animatableData: CGFloat {
        get { open }
        set { open = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let whole = subviews[0].sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        guard let most, whole.height > most else { return whole }
        return CGSize(width: whole.width, height: most + (whole.height - most) * open)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

/// A page of Markdown, such as what a skill says.
struct WordsPage: View {
    let text: String

    var body: some View {
        // About how many lines it takes. A page that is only a little too long is shown whole.
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).reduce(0) { $0 + 1 + $1.count / 72 }
        LongPage(isLong: lines > 17) {
            MarkText(text: text, size: 13).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 13).padding(.vertical, 11)
        }
    }
}

/// The lines that go and come in a text, to be read: each is as long as it is.
struct ChangedWords: View {
    let lines: [DiffLine]
    @Environment(\.theme) private var theme

    init(lines: [DiffLine]) {
        // An empty line tells nobody anything, as long as there are others.
        let words = lines.filter { !$0.text.allSatisfy(\.isWhitespace) }
        self.lines = words.isEmpty ? lines : words
    }

    var body: some View {
        LongPage(isLong: lines.reduce(0) { $0 + 1 + $1.text.count / 60 } > 14) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    let isGone = line.kind == .removed, isNew = line.kind == .added
                    HStack(alignment: .firstTextBaseline, spacing: 9) {
                        Text(isGone ? "−" : isNew ? "+" : " ").font(.code(12, .semibold)).foregroundStyle(theme.text(isGone ? .flare : .green)).frame(width: 9)
                        Text(line.text.isEmpty ? " " : line.text).font(.ui(12.5)).lineSpacing(2)
                            .foregroundStyle(isGone ? theme.text2 : theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 4)
                    .background((isGone ? Brand.flare : Brand.green).opacity(isGone || isNew ? 0.14 : 0))
                    .accessibilityLabel(isGone ? "Goes: \(line.text)" : isNew ? "Comes: \(line.text)" : line.text)
                }
            }
        }
    }
}
