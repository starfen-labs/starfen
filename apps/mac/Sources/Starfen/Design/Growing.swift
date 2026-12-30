import SwiftUI

/// The lowest part of a room, or one that reaches out of it at the top.
private struct LowerPart: Shape {
    var height: CGFloat

    var animatableData: CGFloat {
        get { height }
        set { height = newValue }
    }

    func path(in room: CGRect) -> Path {
        Path(CGRect(x: room.minX, y: room.maxY - height, width: room.width, height: height))
    }
}

/// For words that stand on their last line, and get more lines or fewer: they take that room at once, so that the talk
/// above is laid out only once, and are seen on their way there. What is new comes into sight from below.
private struct GrowsUp: ViewModifier {
    /// How tall they are, and how much of that is seen by now.
    @State private var height: CGFloat = 0
    @State private var shown: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { new in
                height = new
                withAnimation(shown == 0 ? nil : Motion.fold) { shown = new }
            }
            .offset(y: height - shown)
            .clipShape(LowerPart(height: shown))
    }
}

/// The glass under such words, which goes along with them.
private struct GlassThatGrowsUp: ViewModifier {
    let kind: GlassKind
    let radius: CGFloat
    @State private var shown: CGFloat?

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { new in
                withAnimation(shown == nil ? nil : Motion.fold) { shown = new }
            }
            .background(alignment: .bottom) {
                Color.clear.frame(height: shown).glass(kind, radius: radius)
            }
    }
}

extension View {
    /// For the words in a box that stands at the end of a page: see `GrowsUp`.
    func growsUp() -> some View { modifier(GrowsUp()) }

    /// For the box itself.
    func glassThatGrowsUp(_ kind: GlassKind = .control, radius: CGFloat) -> some View { modifier(GlassThatGrowsUp(kind: kind, radius: radius)) }
}
