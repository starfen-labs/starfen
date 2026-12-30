import AppKit
import StarfenKit
import SwiftUI

/// How far something may go, as one drop of glass that says it. A click lets it pour out into all four levels, and soon after
/// one of them is chosen, it draws itself in again.
struct TrustDrop: View {
    let trust: Trust
    /// The furthest that can be chosen here, and what to tell about the levels beyond.
    var most: Trust = .decide
    var why = "Only you can say yes to this"
    @Binding var isOpen: Bool
    let set: (Trust) -> Void
    @State private var closing: Task<Void, Never>?

    /// It goes a little too far and comes back, as what is liquid does.
    private static let pours = Animation.spring(response: 0.42, dampingFraction: 0.82)

    static func light(_ trust: Trust) -> Light {
        switch trust {
        case .off: .mist
        case .look: .glacier
        case .ask: .ember
        case .decide: .green
        }
    }

    var body: some View {
        Poured(out: isOpen ? 1 : 0, isOpen: isOpen, trust: trust, most: most, why: why, press: press)
            .animation(Self.pours, value: isOpen)
            .animation(Motion.quick, value: trust)
            .onChange(of: isOpen) { if !isOpen { closing?.cancel() } }
    }

    private func press(_ level: Trust) {
        guard isOpen else { return withAnimation(Motion.fold) { isOpen = true } }
        if level != trust { withAnimation(Motion.quick) { set(level) } }
        closing?.cancel()
        closing = Task {
            try? await Task.sleep(for: .milliseconds(1100))
            guard !Task.isCancelled else { return }
            withAnimation(Motion.fold) { isOpen = false }
        }
    }
}

/// The four words, as far as they are out by now. The glass lies under the chosen one all the way.
private struct Poured: View, Animatable {
    /// 0 is the drop alone, and 1 is all of them.
    var out: CGFloat
    let isOpen: Bool
    let trust: Trust
    let most: Trust
    let why: String
    let press: (Trust) -> Void
    @Environment(\.theme) private var theme
    @State private var over: Trust?

    var animatableData: CGFloat {
        get { out }
        set { out = newValue }
    }

    private static let height: CGFloat = 28
    /// How much room each word takes, with some on both sides of it.
    private static let rooms: [Trust: CGFloat] = {
        let font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        return Dictionary(uniqueKeysWithValues: Trust.allCases.map { ($0, ($0.title as NSString).size(withAttributes: [.font: font]).width.rounded(.up) + 28) })
    }()

    private func width(_ level: Trust) -> CGFloat { max(0, Self.rooms[level, default: 0] * (level == trust ? 1 : out)) }

    private var place: CGRect {
        let before = Trust.allCases.prefix { $0 != trust }.map(width).reduce(0, +)
        return CGRect(x: before, y: 0, width: width(trust), height: Self.height)
    }

    var body: some View {
        HStack(spacing: 0) { ForEach(Trust.allCases, id: \.self, content: word) }
            .background { Lit(place: place, light: TrustDrop.light(trust), under: trust) }
            .padding(3)
            .background {
                if out > 0.01 { Color.clear.glass(.sheet, in: Capsule(), shadow: false).opacity(min(1, out * 1.6)) }
            }
    }

    private func word(_ level: Trust) -> some View {
        let isOn = level == trust, isBeyond = level > most
        return Button { press(level) } label: {
            Text(level.title).font(.ui(12.5, isOn ? .semibold : .medium))
                .foregroundStyle(isOn ? theme.word(on: TrustDrop.light(level)) : isBeyond ? theme.text3.opacity(0.5) : over == level ? theme.text : theme.text2)
                .fixedSize()
                .turns([isOn, over == level], alignment: .center)
                .frame(width: width(level), height: Self.height)
                .clipped()
                .opacity(isOn ? 1 : min(1, max(0, out * 1.5 - 0.5)))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.95))
        .disabled(isBeyond && isOpen)
        .onHover { isOver in
            if isOver { over = level } else if over == level { over = nil }
        }
        .help(!isOpen ? "" : isBeyond ? why : level.means)
        .accessibilityLabel(level.title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityHidden(!isOn && !isOpen)
    }
}
