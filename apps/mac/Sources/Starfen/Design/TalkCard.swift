import AppKit
import QuartzCore
import SwiftUI

extension View {
    /// A card in a talk. It opens out of the bubble that told what its agent was at, and folds into the next one.
    func talkCard(in shape: some InsettableShape, light: Light? = nil) -> some View {
        // Its words are one layer and all of it is another, so that each can go as a whole.
        compositingGroup().glass(.sheet, in: shape, light: light).background(TalkEndMark(isCard: true)).compositingGroup()
    }

    /// What stays of a card once it is decided: the card folds into this, and opens out of it.
    func talkSettled(in shape: some InsettableShape) -> some View {
        glass(.sheet, in: shape).background(TalkEndMark(isCard: false)).compositingGroup()
    }

    /// The bubble that tells what an agent is at: where a card opens out of, and what it folds into.
    func talkBubble() -> some View { background(TalkEndMark(isCard: false)) }

    /// For what stands beside a card in its row: it is gone while the card still folds.
    func leavesTheCard() -> some View { modifier(LeavesTheCard()) }
}

private struct LeavesTheCard: ViewModifier {
    @Environment(\.isGone) private var isGone

    func body(content: Content) -> some View { content.opacity(isGone ? 0 : 1).animation(.easeOut(duration: 0.12), value: isGone) }
}

extension AnyTransition {
    /// For a row of a talk that is a card: it is there until it has folded into what comes next.
    static var foldsIntoNext: AnyTransition {
        .asymmetric(
            insertion: .identity,
            removal: .modifier(active: Goes(share: 1, isGone: true), identity: Goes()).animation(Animation(Lasts(seconds: 0.4)))
        )
    }

    /// For the bubble that tells what an agent is at: a card that comes instead opens out of where that is seen.
    static var opensIntoNext: AnyTransition {
        .asymmetric(
            insertion: .identity,
            removal: .modifier(active: Goes(isGone: true), identity: Goes()).combined(with: .opacity).animation(.easeOut(duration: 0.12))
        )
    }
}

/// Tells what is in a row that it is taken out of the talk, and is there for as long as that takes.
private struct Goes: ViewModifier, Animatable {
    var share = 0.0
    var isGone = false
    var animatableData: Double {
        get { share }
        set { share = newValue }
    }

    func body(content: Content) -> some View { content.environment(\.isGone, isGone).allowsHitTesting(!isGone) }
}

/// Changes nothing until its time is over.
private struct Lasts: CustomAnimation {
    let seconds: Double

    func animate<V: VectorArithmetic>(value: V, time: TimeInterval, context: inout AnimationContext<V>) -> V? { time < seconds ? .zero : nil }
}

private struct IsGoneKey: EnvironmentKey {
    static let defaultValue = false
}

private struct CardKey: EnvironmentKey {
    static let defaultValue = ""
}

extension EnvironmentValues {
    /// Whether the row around this was taken out of its talk, and is only on its way.
    fileprivate var isGone: Bool {
        get { self[IsGoneKey.self] }
        set { self[IsGoneKey.self] = newValue }
    }

    /// What a card and what stays of it are both known by.
    var cardKey: String {
        get { self[CardKey.self] }
        set { self[CardKey.self] = newValue }
    }
}

private struct TalkEndMark: NSViewRepresentable {
    let isCard: Bool
    @Environment(\.listHand) private var hand
    @Environment(\.isGone) private var isGone
    @Environment(\.cardKey) private var key

    func makeNSView(context: Context) -> TalkEnd { TalkEnd() }

    func updateNSView(_ view: TalkEnd, context: Context) { view.show(isCard: isCard, isGone: isGone, key: key, for: hand) }
}

/// Lies behind a card or a bubble of a talk, and tells whoever looks after the talk (`Lookout`) that it came or goes.
final class TalkEnd: NSView {
    private(set) var isCard = false
    private(set) var isGone = false
    private(set) var key = ""
    private weak var hand: ListHand?

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    fileprivate func show(isCard: Bool, isGone: Bool, key: String, for hand: ListHand?) {
        // One that was on its way out can be wanted again before it is gone. Then it comes once more, as the same view.
        let turns = isGone != self.isGone && (isGone || window != nil)
        (self.isCard, self.isGone, self.key, self.hand) = (isCard, isGone, key, hand)
        if turns { hand?.sees(self) }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil, !isGone { hand?.sees(self) }
    }

    /// Where it is in a list, once all that moves there has come to rest.
    fileprivate func place(in list: CALayer) -> CGRect? { layer.map { list.convert($0.bounds, from: $0) } }

    /// The part of a list that this lies in.
    fileprivate func part(of list: CALayer) -> NSView? {
        var part: NSView? = self
        while let one = part, one.layer?.superlayer !== list { part = one.superview }
        return part
    }
}

/// A card that opens out of what stood at the end of the talk before, or folds into what stands there next.
struct CardTurn {
    let opens: Bool
    /// The layer of the list that is the card.
    let layer: CALayer
    private let sheet: SheetView
    private let words: [CALayer]
    private let place: CGRect
    /// What it comes out of or goes into, and whether that is another card.
    private var other: CGRect?
    private var isToCard = false

    static func find(_ ends: [TalkEnd], in list: CALayer) -> [CardTurn] {
        ends.filter(\.isCard).compactMap { end in
            guard var turn = CardTurn(end, in: list) else { return nil }
            // One that comes takes the place of one that goes, and the other way around: of its own small one before any other.
            let others = ends.filter { $0.isGone != end.isGone }
            let own = others.last { !$0.key.isEmpty && $0.key == end.key }
            let other = own ?? others.last { !$0.isCard && $0.key.isEmpty } ?? others.last(where: \.isCard)
            (turn.other, turn.isToCard) = (other?.place(in: list), other?.isCard ?? false)
            return turn
        }
    }

    private init?(_ end: TalkEnd, in list: CALayer) {
        guard let part = end.part(of: list), let layer = part.layer, let place = end.place(in: list),
              let sheet = part.subviews.lazy.compactMap({ $0.subviews.first as? SheetView }).first else { return nil }
        (opens, self.layer, self.sheet, self.place) = (!end.isGone, layer, sheet, place)
        words = (layer.sublayers ?? []).filter { $0 !== sheet.superview?.layer && $0 !== end.superview?.layer }
    }

    /// Where the small one is in the room of the card. Without one, it is as large as a bubble mostly is.
    private func small(_ way: CGFloat = 0) -> CGRect {
        other?.offsetBy(dx: -place.minX, dy: way - place.minY) ?? CGRect(x: 0, y: 0, width: min(132, place.width), height: 37)
    }

    /// Takes back what folding left on it. One that is wanted again before it was gone is the same layers, and those stay
    /// small and out of sight for good otherwise.
    func returns() {
        layer.isHidden = false
        sheet.unfolds()
        for part in words {
            part.unfolds()
            part.mask = nil
        }
    }

    /// Grows out of the small one, which was that much lower on the screen than it is in the list now.
    func opens(from way: CGFloat) {
        let small = small(way)
        if Lookout.traces { print("TRACE card opens from \(small) of \(place), other \(other.map { "\($0)" } ?? "none"), way \(way)") }
        sheet.turn(small, opens: true)
        for part in words {
            part.veil(outline(small, for: part), outline(sheet.bounds, for: part), opens: true)
            part.fade(from: 0, after: 0.1, for: 0.2)
        }
    }

    /// Its words go, and the sheet gets as small as what comes next, which is there by then.
    func folds() {
        let small = small()
        sheet.turn(small, opens: false)
        sheet.layer?.fade(from: 1, after: isToCard ? 0 : other == nil ? 0.08 : 0.2, for: 0.16)
        for part in words {
            part.veil(outline(small, for: part), outline(sheet.bounds, for: part), opens: false)
            part.fade(from: 1, after: 0, for: 0.13)
        }
    }

    private func outline(_ room: CGRect, for part: CALayer) -> CGPath {
        sheet.outline(sheet.layer.map { part.convert(room, from: $0) } ?? room, 0)
    }
}

extension CALayer {
    /// Comes into sight, or goes out of it for good.
    func fade(from before: Double, after delay: Double, for seconds: Double) {
        let fade = CABasicAnimation(keyPath: "opacity")
        (fade.fromValue, fade.toValue, fade.duration) = (before, 1 - before, seconds)
        fade.beginTime = convertTime(CACurrentMediaTime(), from: nil) + delay
        fade.fillMode = .both
        fade.isRemovedOnCompletion = before == 0
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        add(fade, forKey: "fades")
    }

    /// Takes back what stayed on it of going out of sight, and of getting small.
    func unfolds() {
        for key in animationKeys() ?? [] where key == "fades" || key.hasPrefix("folds.") { removeAnimation(forKey: key) }
    }

    /// Shows only what lies on the sheet, however large that is on its way.
    fileprivate func veil(_ small: CGPath, _ full: CGPath, opens: Bool) {
        let veil = CAShapeLayer()
        veil.path = full
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            if opens, self?.mask === veil { self?.mask = nil }
        }
        mask = veil
        veil.turn("path", small, full, opens: opens)
        CATransaction.commit()
    }

    /// Goes from what it is while it is small to what it is, or the other way around, and stays. It takes as long as the talk
    /// around it does to make room.
    func turn(_ key: String, _ small: Any, _ full: Any, opens: Bool, adds: Bool = false) {
        let turn = CASpringAnimation(perceptualDuration: 0.4, bounce: 0.08)
        (turn.keyPath, turn.isAdditive, turn.fillMode, turn.isRemovedOnCompletion) = (key, adds, .both, opens)
        (turn.fromValue, turn.toValue) = opens ? (small, full) : (full, small)
        turn.duration = turn.settlingDuration
        turn.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        // What stays goes by a name, so that it can be taken back.
        add(turn, forKey: opens ? nil : "folds.\(key)")
    }

    /// The same for where it is, and how large.
    func turn(_ small: CGRect, opens: Bool) {
        let wider = small.width - frame.width, higher = small.height - frame.height
        for (key, way) in [
            ("position.x", small.minX - frame.minX + wider * anchorPoint.x), ("position.y", small.minY - frame.minY + higher * anchorPoint.y),
            ("bounds.size.width", wider), ("bounds.size.height", higher),
        ] where abs(way) > 0.5 { turn(key, way, 0, opens: opens, adds: true) }
    }
}
