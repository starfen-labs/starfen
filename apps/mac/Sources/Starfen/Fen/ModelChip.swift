import StarfenKit
import SwiftUI

/// A model, as a piece of glass with its maker's mark. Under the pointer, that turns into the way to take it out of there.
struct ModelChip: View {
    let name: String
    /// Whose mark it has. Among the models of one provider, none of them needs one.
    var provider: Provider?
    var isSmall = false
    /// Whether it is the one that answers: then its glass is lit.
    var isLit = false
    /// One whose account is signed out can't be asked.
    var isReady = true
    var about = ""
    /// Takes it out. Nil where it has to stay.
    var leave: (() -> Void)?
    /// What a click on it does, if anything.
    var action: (() -> Void)?
    @Environment(\.theme) private var theme
    @State private var isOver = false

    private var height: CGFloat { isSmall ? 28 : 32 }

    var body: some View {
        let hasCross = isOver && leave != nil
        Button { action?() } label: {
            HStack(spacing: 8) {
                if let provider { ProviderMark(provider, size: 16).opacity(hasCross ? 0 : 1).scaleEffect(hasCross ? 0.6 : 1) }
                Text(name).font(.ui(isSmall ? 12.5 : 13, isSmall ? .medium : .semibold)).lineLimit(1).truncationMode(.middle)
                    .offset(x: isSmall && hasCross ? 6 : 0)
            }
            .foregroundStyle(isLit ? theme.word(on: .violet) : theme.text)
            .padding(.leading, isSmall ? 13 : 10)
            .padding(.trailing, isSmall ? 13 : 14)
            .frame(height: height)
            .frame(maxWidth: 300)
            .background { ground }
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle(scale: action == nil ? 1 : 0.96))
        .overlay(alignment: .leading) {
            if let leave {
                Button(action: leave) {
                    Image(systemName: "xmark").font(.system(size: isSmall ? 8.5 : 9.5, weight: .bold))
                        .foregroundStyle(isLit ? theme.word(on: .violet) : theme.text2)
                        .frame(width: isSmall ? 24 : 36, height: height)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle(scale: 0.85))
                .opacity(hasCross ? 1 : 0)
                .scaleEffect(hasCross ? 1 : 0.6)
                .accessibilityHidden(true)
            }
        }
        .opacity(isReady ? 1 : 0.55)
        .hovers($isOver)
        .animation(Motion.quick, value: hasCross)
        .help(isReady ? about : "Sign in to use it again")
        .accessibilityLabel(name)
        .accessibilityAction(named: "Take it out") { leave?() }
    }

    /// The light goes over from one to the other when another one answers.
    private var ground: some View {
        ZStack {
            Color.clear.glass(.sheet, in: Capsule(), fill: theme.chosen).opacity(isLit ? 0 : 1)
            LitPiece(height: height).opacity(isLit ? 1 : 0)
        }
    }
}

/// The way to one more: the list of all there are comes out of it.
struct PickPlus: View {
    let picking: Picking
    var words = ""
    var isSmall = false
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var isOver = false

    var body: some View {
        let isOpen = model.picking == picking, height: CGFloat = isSmall ? 28 : 32
        Button { model.pick(picking) } label: {
            HStack(spacing: 6) {
                Image(systemName: "plus").font(.system(size: isSmall ? 10.5 : 11.5, weight: .bold)).rotationEffect(.degrees(isOpen ? 45 : 0))
                if !words.isEmpty { Text(words).font(.ui(12.5, .semibold)) }
            }
            .foregroundStyle(theme.text(.violet))
            .padding(.horizontal, words.isEmpty ? 0 : 12)
            .frame(minWidth: height)
            .frame(height: height)
            .background(Capsule().fill(Brand.violet.opacity(isOver || isOpen ? 0.3 : 0.17)))
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle(scale: 0.88))
        .hovers($isOver)
        .animation(Motion.quick, value: isOver)
        .opensPicker(picking, now: model.picking)
        .accessibilityLabel("Add a model")
    }
}

/// For what wasn't there before: it pops up, a little after whatever it is on.
private struct PopsIn: ViewModifier {
    let delay: Double
    @State private var isIn: Bool

    init(isNew: Bool, delay: Double) {
        self.delay = delay
        _isIn = State(initialValue: !isNew)
    }

    func body(content: Content) -> some View {
        content.scaleEffect(isIn ? 1 : 0.5).opacity(isIn ? 1 : 0)
            .onAppear { if !isIn { withAnimation(Motion.spring.delay(delay)) { isIn = true } } }
    }
}

extension View {
    func popsIn(_ isNew: Bool, after delay: Double) -> some View { modifier(PopsIn(isNew: isNew, delay: delay)) }
}

extension AnyTransition {
    /// For a small thing among others of its kind.
    static var pops: AnyTransition {
        .asymmetric(
            insertion: .scale(scale: 0.5).combined(with: .opacity).animation(Motion.spring.delay(0.06)),
            removal: .scale(scale: 0.6).combined(with: .opacity).animation(.easeIn(duration: 0.13))
        )
    }
}
