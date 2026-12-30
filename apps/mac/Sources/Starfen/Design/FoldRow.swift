import SwiftUI

/// A row that says what something is and what it comes to, and all about it under that once it is clicked. Every row that
/// opens looks like this one, so nobody has to try what a click does.
struct FoldRow<Trailing: View, Inside: View>: View {
    let symbol: String
    let title: String
    /// Stands for the symbol, such as the mark of whoever this is.
    var icon: AnyView?
    /// What it comes to, in a word or two.
    var value = ""
    var isFirst = false
    /// Whether an arrow tells that it opens. Where what is set right here opens along with it, that says so itself.
    var hasArrow = true
    @Binding var isOpen: Bool
    /// What is set right here, without opening the row.
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var inside: Inside
    @Environment(\.theme) private var theme
    @State private var isOver = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 11) {
                    Group {
                        if let icon { icon } else { Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(theme.text2) }
                    }
                    .frame(width: RowLine.mark)
                    Text(title).font(.ui(13.5, .medium)).lineLimit(1).layoutPriority(1)
                    Spacer(minLength: 6)
                    if !value.isEmpty {
                        Text(value).font(.ui(12.5)).foregroundStyle(theme.text3).lineLimit(1).truncationMode(.middle)
                            .turns(value, alignment: .trailing)
                    }
                }
                .allowsHitTesting(false)
                trailing
                if hasArrow {
                    Image(systemName: "chevron.down").font(.system(size: 9.5, weight: .bold)).foregroundStyle(theme.text3)
                        .rotationEffect(.degrees(isOpen ? -180 : 0))
                        .frame(width: 14)
                        .allowsHitTesting(false)
                }
            }
            .padding(.horizontal, RowLine.edge)
            .frame(height: 46)
            .animation(Motion.quick, value: value)
            // All of the row is the button, but for what is set on it.
            .background {
                Button { withAnimation(Motion.fold) { isOpen.toggle() } } label: {
                    RoundedRectangle(cornerRadius: 11, style: .continuous).fill(theme.ink.opacity(isOver ? 0.05 : 0))
                        .padding(4).contentShape(Rectangle())
                }
                .buttonStyle(OpensStyle())
                .accessibilityLabel(value.isEmpty ? title : "\(title), \(value)")
                .accessibilityValue(isOpen ? "Open" : "Closed")
            }
            .hovers($isOver)
            if isOpen {
                VStack(alignment: .leading, spacing: 0) { inside }
                    .padding(.init(top: 1, leading: RowLine.words, bottom: 16, trailing: RowLine.edge))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.unfolds)
            }
        }
        // What comes in goes along with the row, when another one closes above it at the same time.
        .geometryGroup()
        .clipped()
        .overlay(alignment: .top) { if !isFirst { RowLine() } }
        .comesIntoSight(isOpen)
        .accessibilityElement(children: .contain)
    }
}

extension FoldRow where Trailing == EmptyView {
    init(symbol: String, title: String, icon: AnyView? = nil, value: String = "", isFirst: Bool = false, isOpen: Binding<Bool>, @ViewBuilder inside: () -> Inside) {
        self.init(symbol: symbol, title: title, icon: icon, value: value, isFirst: isFirst, isOpen: isOpen, trailing: { EmptyView() }, inside: inside)
    }
}

/// The hair between two rows of a sheet, which begins where their words do.
struct RowLine: View {
    static let edge: CGFloat = 15, mark: CGFloat = 18
    static let words = edge + mark + 11
    @Environment(\.theme) private var theme

    var body: some View { theme.edge.frame(height: 1).padding(.leading, RowLine.words) }
}

/// What a row tells once it is open: a sentence or two, to read.
struct FoldWords: View {
    let words: Text
    @Environment(\.theme) private var theme

    init(_ text: String) { words = Text(text) }
    init(_ words: Text) { self.words = words }

    var body: some View {
        words.font(.ui(12.5)).lineSpacing(3).foregroundStyle(theme.text2)
            .frame(maxWidth: 460, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension Binding where Value == String? {
    /// Whether one of several is the open one. Where they are rows of one sheet, one at a time is.
    func isAt(_ one: String) -> Binding<Bool> {
        Binding<Bool> { wrappedValue == one } set: { wrappedValue = $0 ? one : nil }
    }
}
