import StarfenKit
import SwiftUI

/// Where the bubble of a box stands: over it, and out of the place where its words begin.
struct AsidePlace: View {
    let box: String
    @Held private var aside: Aside?

    init(box: String) {
        self.box = box
        _aside = Held { $0.asides[box] }
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let aside { AsideBubble(box: box, aside: aside).geometryGroup().transition(Bursts()) }
        }
        .frame(maxWidth: 460)
        .padding(.leading, 48)
        .padding(.bottom, AsideBubble.gap)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What is asked on the side of a talk: a bubble that came out of the box, with a field of its own, so the box stays the
/// talk's. It lies over a part of what was said, and moves none of it.
struct AsideBubble: View {
    let box: String
    let aside: Aside
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @FocusState private var isFocused: Bool
    /// How tall the part over the field is by now, and the field itself. The bubble grows with them, and everything in it goes along.
    @State private var top: CGFloat = 30
    @State private var low: CGFloat?
    /// Whether it had the keys when a panel came to lie over it, to give them back after.
    @State private var hadKeys = false

    /// How long it takes to burst.
    static let bursts = 0.42
    /// How far it is over the box.
    static let gap: CGFloat = 15
    private static let radius: CGFloat = 24
    /// How tall the questions and answers can get. More of them are scrolled.
    private static let most: CGFloat = 320
    /// What is scrolled away fades out at both ends, over so much.
    private static let fade: CGFloat = 12

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                if aside.asks.isEmpty {
                    Text("The conversation won’t remember this").font(.ui(12)).foregroundStyle(theme.text3).lineLimit(1)
                        .padding(.init(top: 14, leading: 18, bottom: 1, trailing: 42))
                        .transition(.swaps)
                } else {
                    told.transition(.swaps)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .frame(height: top)
            line
        }
        .background { Color.clear.glass(.solid, radius: AsideBubble.radius).overlay { SoapFilm(radius: AsideBubble.radius, isAlive: aside.isWaiting) } }
        .overlay(alignment: .topTrailing) {
            Button(action: close) { RoundSign(symbol: "xmark").scaleEffect(0.86) }
                .buttonStyle(PressStyle())
                .help("Close (esc)")
                .accessibilityLabel("Close")
                .padding(6)
        }
        .overlay(alignment: .bottomLeading) { SoapDrops().offset(x: 14, y: 14) }
        .background(BoxWatch(box: box, asked: takeKeys, covers: { covered in
            if covered {
                hadKeys = isFocused
                isFocused = false
            } else if hadKeys {
                isFocused = true
            }
        }, comes: {}))
        .onAppear(perform: takeKeys)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("On the side")
    }

    private var told: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(aside.asks) { ask in
                        AskedAside(ask: ask) { model.answerAside(ask.id, in: work) }
                            .padding(.top, AsideBubble.fade).id(ask.id).transition(.opacity)
                    }
                }
                .padding(.init(top: 2, leading: 18, bottom: AsideBubble.fade, trailing: 42))
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { new in
                    withAnimation(Motion.fold) { top = min(new, AsideBubble.most) }
                }
            }
            // A long answer is read from its question on, once the bubble is as tall as it gets.
            .onScrollGeometryChange(for: [CGFloat].self) { [$0.contentSize.height, $0.containerSize.height] } action: { _, now in
                guard now[0] > now[1] + 1, now[1] >= AsideBubble.most, let last = aside.asks.last else { return }
                withAnimation(Motion.fold) { reader.scrollTo(last.id, anchor: .top) }
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: AsideBubble.fade)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: AsideBubble.fade)
                }
            }
        }
    }

    private var hint: String { aside.asks.isEmpty ? "Ask on the side" : "Ask more" }

    private var line: some View {
        HStack(alignment: .bottom, spacing: 6) {
            HintField(hint, text: draft, axis: .vertical)
                .font(.ui(13.5))
                .lineLimit(1...5)
                .focused($isFocused)
                .onReturn(ask)
                .onKeyPress(.escape) {
                    guard !model.isCovered(box), !FieldDrops.isComposing else { return .ignored }
                    close()
                    return .handled
                }
                .padding(.vertical, 11)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { new in
                    withAnimation(low == nil ? nil : Motion.fold) { low = new }
                }
                .frame(height: low, alignment: .top)
                .clipped()
            if !question.isEmpty {
                SendButton(action: ask).padding(.bottom, 6).transition(.opacity.combined(with: .scale(scale: 0.6)))
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, 8)
        .typesAnywhere()
        .animation(Motion.quick, value: question.isEmpty)
        .onChange(of: isFocused) { _, has in
            guard has else { return }
            model.asideComes = nil
            // The editor is there a moment after the field has the keys.
            Task { FieldDrops.putCaret(in: draft.wrappedValue) }
        }
    }

    private var draft: Binding<String> {
        Binding { model.asides[box]?.draft ?? "" } set: { model.asides[box]?.draft = $0 }
    }

    private var question: String { aside.draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The piece of work that is asked. Nil for the Personal Agent.
    private var work: String? { box == AppModel.fenBox ? nil : box }

    private func ask() {
        let asked = question
        guard !asked.isEmpty, !model.isCovered(box) else { return }
        model.asides[box]?.draft = ""
        model.askAside(asked, in: work)
    }

    private func close() {
        model.closeAside(in: box)
        model.focus = box
    }

    private func takeKeys() {
        guard model.focus == AppModel.asideKey(box) else { return }
        model.focus = nil
        Task { await $isFocused.take() }
    }
}

/// One question on the side, and what came of it.
private struct AskedAside: View {
    let ask: Aside.Ask
    var again: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(ask.question).font(.ui(13.5, .semibold)).foregroundStyle(theme.text)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            switch ask.answer {
            case .waits:
                HStack(spacing: 7) {
                    LiveThought(size: 14)
                    Shimmer(text: "Thinking", font: .ui(13))
                }
                .frame(height: 20)
                .transition(.swaps)
            case .said(let words):
                MarkText(text: words, size: 13.5).transition(.swaps)
            case .failed(let why):
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(why).font(.ui(13)).foregroundStyle(theme.text2).fixedSize(horizontal: false, vertical: true)
                    Button("Ask again", action: again).buttonStyle(.star(.quiet, size: .small)).fixedSize()
                }
                .transition(.swaps)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: The bubble itself

extension Theme {
    /// The colors that light has on so thin a skin as that of a soap bubble.
    fileprivate var soap: AngularGradient {
        let colors: [Light] = [.glacier, .violet, .pink, .ember, .green, .glacier]
        return AngularGradient(colors: colors.map(\.color), center: .center, angle: .degrees(200))
    }
}

/// The skin of the bubble: its colors at the edge, and a light that goes around while there is an answer to come.
private struct SoapFilm: View {
    let radius: CGFloat
    let isAlive: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            shape.strokeBorder(theme.soap, lineWidth: 7).blur(radius: 6).opacity(theme.sky == .night ? 0.42 : 0.36).clipShape(shape)
            shape.strokeBorder(theme.soap, lineWidth: 1.25).opacity(theme.sky == .night ? 0.7 : 0.85)
            if isAlive { LiveRim(shape: shape, phase: .thinking, width: 2).transition(.opacity.animation(.easeOut(duration: 0.3))) }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Two drops between the bubble and the box that it came out of.
private struct SoapDrops: View {
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack(alignment: .topLeading) {
            drop(11).offset(x: 8)
            drop(5).offset(x: 2, y: 11)
        }
        .frame(width: 20, height: 17, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func drop(_ size: CGFloat) -> some View {
        Color.clear.frame(width: size, height: size)
            .glass(.solid, in: Circle(), shadow: false)
            .overlay(Circle().strokeBorder(theme.soap, lineWidth: 1).opacity(0.7))
    }
}

/// It swells up out of the box, and goes as a soap bubble does: it bursts, and a few drops fly off.
private struct Bursts: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View { content.modifier(Bursting(phase: phase)) }

    private struct Bursting: ViewModifier {
        let phase: TransitionPhase
        @Environment(\.theme) private var theme
        @Environment(\.accessibilityReduceMotion) private var isCalm

        func body(content: Content) -> some View {
            let (isGone, isToCome) = (phase == .didDisappear, phase == .willAppear)
            content
                .animation(.easeOut(duration: 0.13)) { $0.opacity(isGone ? 0 : 1).scaleEffect(isGone && !isCalm ? 1.03 : 1) }
                .scaleEffect(isToCome && !isCalm ? 0.16 : 1, anchor: UnitPoint(x: 0.05, y: 1.1))
                .opacity(isToCome ? 0 : 1)
                .overlay {
                    if !isCalm { Spray(share: isGone ? 1 : 0).fill(theme.soap).allowsHitTesting(false) }
                }
        }
    }
}

/// The drops that fly off the edge of a bubble as it bursts. They get smaller as they go.
private struct Spray: Shape {
    /// How much of their way is behind them.
    var share: CGFloat

    var animatableData: CGFloat {
        get { share }
        set { share = newValue }
    }

    func path(in room: CGRect) -> Path {
        var path = Path()
        guard share > 0, share < 1 else { return path }
        let (count, around) = (26, 2 * (room.width + room.height))
        for index in 0..<count {
            let odd = (CGFloat(index) * 0.618).truncatingRemainder(dividingBy: 1)
            let (edge, out) = Spray.place((CGFloat(index) + odd * 0.6) / CGFloat(count) * around, on: room)
            let way = (10 + 44 * odd) * share, size = (4 + 7 * (1 - odd)) * pow(1 - share, 0.7)
            path.addEllipse(in: CGRect(x: edge.x + out.dx * way - size / 2, y: edge.y + out.dy * way - size / 2, width: size, height: size))
        }
        return path
    }

    /// A place so far along the edge, and the way out from there.
    private static func place(_ far: CGFloat, on room: CGRect) -> (CGPoint, CGVector) {
        let (wide, high) = (room.width, room.height)
        let edge: CGPoint, out: CGVector
        switch far {
        case ..<wide: (edge, out) = (CGPoint(x: far, y: 0), CGVector(dx: 0, dy: -1))
        case ..<(wide + high): (edge, out) = (CGPoint(x: wide, y: far - wide), CGVector(dx: 1, dy: 0))
        case ..<(2 * wide + high): (edge, out) = (CGPoint(x: 2 * wide + high - far, y: high), CGVector(dx: 0, dy: 1))
        default: (edge, out) = (CGPoint(x: 0, y: 2 * (wide + high) - far), CGVector(dx: -1, dy: 0))
        }
        // Away from the middle too, so that they spread.
        let spread = CGVector(dx: (edge.x / max(wide, 1) - 0.5) * 0.9, dy: (edge.y / max(high, 1) - 0.5) * 0.9)
        return (CGPoint(x: room.minX + edge.x, y: room.minY + edge.y), CGVector(dx: out.dx + spread.dx, dy: out.dy + spread.dy))
    }
}
