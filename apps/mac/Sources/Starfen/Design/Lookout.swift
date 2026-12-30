import AppKit
import QuartzCore

/// Keeps a scroll view where its reader is when SwiftUI lays its list out anew, and lets each part glide to its new place.
/// The layers do that by themselves, however busy the app is. SwiftUI would move every part of a long list for every picture.
final class Lookout: NSView {
    /// Whether the end is being read, and has to stay in sight.
    var keepsEnd = false
    /// Whether everything is in its new place at once.
    var isStill = false
    /// What the list begins with. A change of it puts something above the rest, or shows another list: nothing glides.
    var beginning: AnyHashable?
    /// What the list was begun afresh with. When that changes, all that was in sight goes, and is seen going.
    var afresh: AnyHashable? {
        didSet { if afresh != nil, afresh != oldValue { leave() } }
    }
    /// The colors that a talk goes in when it is begun afresh.
    var lights: [CGColor] = []
    /// Whether what comes above the rest next was asked for by a click: what is there makes room for it, and is seen to.
    var unrolls = false

    /// How far down the rows begin at most, under what tells that more is on its way.
    private static let head: CGFloat = 40

    /// Whether the user scrolls right now. The hand is followed as it goes.
    var isScrolled: () -> Bool = { false }
    /// Hears where the list was put after a click. The scroll view was told of another place before.
    var puts: (CGFloat) -> Void = { _ in }

    /// Where a layer of the list was, counted from the top of all of it.
    private final class Spot {
        var top: CGFloat = 0
        var height: CGFloat = 0
        /// The way that it was sent on last, and when.
        var way: (from: CGFloat, at: CFTimeInterval)?
    }

    private let spots = NSMapTable<CALayer, Spot>(keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory)
    /// What was on the screen last: how far the list was scrolled, in which room, and what it began with.
    private var shown = (offset: CGFloat(0), room: CGSize.zero, beginning: AnyHashable?.none, count: 0)
    /// What the user clicked: it stays under the pointer when the list changes by that.
    private weak var held: CALayer?
    private var watches: [NSObjectProtocol] = []
    private var turns: CFRunLoopObserver?
    private var isAsked = false
    private var leaving: Leaving?
    /// The cards and bubbles that came since the list was settled last, or that are to go.
    private var ends: [TalkEnd] = []

    /// With `STARFEN_TRACE` set, every place is printed that a list comes to.
    static let traces = ProcessInfo.processInfo.environment["STARFEN_TRACE"] != nil

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { detach() } else { attach() }
    }

    /// Watches the scroll view around this one, and what it scrolls, for a change of size.
    func attach() {
        guard watches.isEmpty, let scroll = enclosingScrollView, let document = scroll.documentView else { return }
        for view in [scroll.contentView, document] {
            view.postsFrameChangedNotifications = true
            watches.append(NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: view, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.settleSoon() }
            })
        }
        // At the end of each turn, right after what changed in it was drawn.
        turns = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 2_000_001) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.see() }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), turns, .commonModes)
        settleSoon()
    }

    private func detach() {
        watches.forEach(NotificationCenter.default.removeObserver)
        watches = []
        if let turns { CFRunLoopRemoveObserver(CFRunLoopGetMain(), turns, .commonModes) }
        turns = nil
        spots.removeAllObjects()
        shown = (0, .zero, nil, 0)
        isAsked = false
    }

    /// Keeps what is at a point of the window where it is, when the list changes next.
    func hold(at point: NSPoint?) {
        let known = (list?.sublayers ?? []).filter { spots.object(forKey: $0) != nil }
        if let at = point.map({ convert($0, from: nil) }) {
            // Not a mere sign, which may turn by the click, nor what only stands beside it.
            let row = known.filter { $0.top <= at.y && at.y <= $0.top + $0.bounds.height && $0.bounds.height >= 12 }
            let clicked = row.filter { $0.frame.minX <= at.x && at.x <= $0.frame.maxX }
            held = (clicked.isEmpty ? row : clicked).min { $0.bounds.height < $1.bounds.height }
        } else {
            // Without a pointer, the first thing in sight stays.
            let y = enclosingScrollView?.contentView.bounds.minY ?? 0
            held = known.filter { $0.top > y }.min { $0.top < $1.top }
        }
    }

    /// A card or a bubble of the talk came, or goes.
    func sees(_ end: TalkEnd) {
        if !ends.contains(where: { $0 === end }) { ends.append(end) }
        settleSoon()
    }

    /// All that is in sight still shows what was there before.
    private func leave() {
        guard let clip = enclosingScrollView?.contentView, let list, spots.count > 0 else { return }
        if Self.traces { print("TRACE leave \(spots.count) parts") }
        leaving = Leaving(of: list, in: room(of: clip), scale: window?.backingScaleFactor ?? 2, lights: lights, isStill: isStill)
        settleSoon()
    }

    /// The part of a list that its page has room for. A page in the middle goes on at both sides, where nobody sees it.
    private func room(of clip: NSClipView) -> NSRect {
        var page = clip.superview
        while let one = page, !(one is PagesView) { page = one.superview }
        return page.map { clip.bounds.intersection(clip.convert($0.bounds, from: $0)) } ?? clip.bounds
    }

    /// The layer that all parts of the list lie in, one beside the other.
    private var list: CALayer? {
        var list = enclosingScrollView?.documentView?.layer
        while let one = list?.sublayers?.first, list?.sublayers?.count == 1, one.bounds.size == list?.bounds.size { list = one }
        return list
    }

    /// What is to be drawn is asked for once the whole layout is over, and before any of it is on the screen. This
    /// has nothing to draw: it asks for that moment.
    private func settleSoon() {
        isAsked = true
        needsDisplay = true
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        guard isAsked else { return }
        isAsked = false
        settle()
    }

    /// How far the first thing in sight went by what came or left above it. Zero if nothing did.
    private func moved(_ layers: [CALayer]) -> CGFloat {
        var first: (top: CGFloat, way: CGFloat)?
        for layer in layers {
            // What tells that more is on its way stands at the very beginning, and stays there.
            guard let spot = spots.object(forKey: layer), spot.top > Self.head, spot.top < first?.top ?? .infinity,
                  spot.top + spot.height > shown.offset, spot.top < shown.offset + shown.room.height else { continue }
            first = (spot.top, layer.top - spot.top)
        }
        return first?.way ?? 0
    }

    private func settle() {
        guard let scroll = enclosingScrollView, let document = scroll.documentView, let list, let layers = list.sublayers else { return }
        let clip = scroll.contentView
        // A short list that stands at the lower end has room above it, as an inset.
        let start = -clip.contentInsets.top
        let end = max(start, document.frame.height - clip.bounds.height)
        let cards = CardTurn.find(ends, in: list)
        ends = []
        var place = clip.bounds.minY
        if keepsEnd {
            place = end
        } else if let held, let spot = spots.object(forKey: held) {
            place = shown.offset + held.top - spot.top
            if let card = cards.first(where: \.opens)?.layer {
                // All of what a click opened comes into sight, above what lies over the lower end of the list.
                let over = document.frame.height - (layers.map { $0.top + $0.bounds.height }.max() ?? 0)
                place = max(place, min(card.top - 12, card.top + card.bounds.height + 12 - clip.bounds.height + over))
            }
            place = min(end, max(start, place))
        } else {
            // What comes above moves the reader along, wherever the hand that scrolls has got to meanwhile.
            place = min(end, place + moved(layers))
        }
        let isHolding = held != nil
        held = nil
        if abs(clip.bounds.minY - place) > 0.5 {
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: place))
            scroll.reflectScrolledClipView(clip)
        }
        if isHolding, !keepsEnd, abs(shown.offset - place) > 0.5 { puts(place) }
        if Self.traces {
            print("TRACE settle at \(Int(clip.bounds.minY)) of \(Int(document.frame.height)) in \(Int(clip.bounds.height)) · was at \(Int(shown.offset)) · keeps \(keepsEnd) held \(isHolding) insets \(Int(clip.contentInsets.top)),\(Int(clip.contentInsets.bottom))")
        }
        let isSame = spots.count > 0 && shown.room == clip.bounds.size && (shown.beginning == beginning || unrolls)
        unrolls = false
        let isSeen = leaving == nil && isSame && !isStill && !isScrolled()
        // One that comes is whole, also if it was folding a moment ago. Where nobody sees a card fold, it is gone at once.
        let back = cards.filter(\.opens)
        for card in back { card.returns() }
        if !isSeen { for card in cards where !card.opens { card.layer.isHidden = true } }
        if let leaving, let ground = clip.layer {
            leaving.show(in: ground, room: room(of: clip))
            self.leaving = nil
            for layer in layers {
                // The list has let go of what was there. Its picture goes instead of it. A card that is back counts as new.
                guard spots.object(forKey: layer) == nil || back.contains(where: { $0.layer === layer }) else { layer.isHidden = true; continue }
                // What comes next comes up where that was.
                layer.arrive(after: leaving.gives, for: 0.45)
                if !isStill { layer.glide(from: 14, after: leaving.gives) }
            }
        } else if isSeen {
            glide(layers, in: clip.bounds, isHolding, cards)
        } else if Shift.isOn, !isStill, !isScrolled(), spots.count > 0, shown.beginning == beginning, shown.room.width == clip.bounds.width {
            // Its room got lower or higher at once. All of it goes along with the lower edge.
            Shift.glide(list, by: clip.bounds.minY - shown.offset, "position.y")
        }
        note(layers)
        shown = (clip.bounds.minY, clip.bounds.size, beginning, layers.count)
    }

    /// Lets each layer go from where it was on the screen to where it is. What is new comes along with what stands before it.
    /// After a click, what grew by it is seen growing.
    private func glide(_ layers: [CALayer], in room: CGRect, _ isHolding: Bool, _ cards: [CardTurn]) {
        /// How far a layer that was there before is from its new place.
        let ways: [CGFloat?] = layers.map { layer in
            spots.object(forKey: layer).map { ($0.top - shown.offset) - (layer.top - room.minY) }
        }
        var before: CGFloat = 0
        // What was sent on its way just before is still on it, and what is new joins it there.
        var last: CALayer?, rest: CGFloat = 0
        var gap: Gap?
        // What comes where a card folds is there once that is as small.
        let late = cards.contains { !$0.opens } ? 0.12 : 0
        note(layers.filter { spots.object(forKey: $0) == nil })
        let now = CACurrentMediaTime()
        for (index, layer) in layers.enumerated() {
            let way = ways[index] ?? before
            let top = layer.top - room.minY
            let isInSight = min(top, top + way) < room.height && max(top, top + way) + layer.bounds.height > 0
            spots.object(forKey: layer)?.way = (ways[index] == nil ? way + rest : way, now)
            if ways[index] != nil {
                (before, gap, last) = (way, nil, layer)
                guard isInSight else { continue }
                if let card = cards.first(where: { $0.layer === layer }) {
                    layer.glide(from: way)
                    // One that was folding and is wanted again opens once more.
                    if card.opens { card.opens(from: room.minY - shown.offset - way) } else { card.folds() }
                } else if let thread = (layer.delegate as? NSView)?.subviews.first as? ThreadView, let spot = spots.object(forKey: layer) {
                    thread.stretch(from: way, height: spot.height - layer.bounds.height)
                } else {
                    layer.glide(from: way)
                    if isHolding, let height = spots.object(forKey: layer)?.height, layer.bounds.height > height + 12 { layer.unveil(from: height) }
                }
            } else {
                if gap == nil {
                    let next = ways[index...].firstIndex { $0 != nil }
                    let end = next.map { layers[$0].top - room.minY } ?? layers[index...].map { $0.top + $0.bounds.height - room.minY }.max() ?? top
                    gap = Gap(from: top, height: end - top, opens: before - (next.flatMap { ways[$0] } ?? 0))
                    rest = last.flatMap { layer in spots.object(forKey: layer).map { layer.rest(from: $0.top) } } ?? 0
                }
                let delay = gap?.delay(at: top, height: layer.bounds.height) ?? 0
                guard isInSight else { continue }
                layer.glide(from: way + rest)
                if let card = cards.first(where: { $0.layer === layer }) {
                    // What it opens out of is as far on its way as this is.
                    card.opens(from: room.minY - shown.offset - way)
                } else if isHolding, let gap, gap.opens > 12, layer.bounds.height > 60 {
                    // Too high to come at one moment: it is seen as far as what is below has made room.
                    layer.unveil(from: gap.height - gap.opens, above: top - gap.from, of: gap.height)
                } else {
                    layer.arrive(after: 0.02 + delay + late)
                }
            }
        }
    }

    /// What is new in one place. It comes into sight from its top, as fast as what is below makes room for it.
    private struct Gap {
        let from: CGFloat
        let height: CGFloat
        /// How much room is still to be made. Where none is, all of it comes at once.
        let opens: CGFloat
        /// The row that was seen to last: where it ends, and when it comes.
        private var row: (end: CGFloat, delay: Double)?

        init(from: CGFloat, height: CGFloat, opens: CGFloat) {
            (self.from, self.height, self.opens) = (from, max(1, height), opens)
        }

        /// When a part of it comes. A bubble comes with all that is in it.
        mutating func delay(at top: CGFloat, height own: CGFloat) -> Double {
            if let row, top < row.end - 1 { return row.delay }
            let share = Double(min(1, max(0, (top - from) / height)))
            let delay = (0.18 * share + 0.1 * pow(share, 6)) * Double(min(1, max(0, opens / height)))
            row = (top + own, delay)
            return delay
        }
    }

    private func note(_ layers: [CALayer]) {
        for layer in layers {
            let spot = spots.object(forKey: layer) ?? Spot()
            (spot.top, spot.height) = (layer.top, layer.bounds.height)
            spots.setObject(spot, forKey: layer)
        }
    }

    /// Remembers what this turn left on the screen, so that a change is seen against that.
    private func see() {
        guard let clip = enclosingScrollView?.contentView, !isAsked else { return }
        shown.offset = clip.bounds.minY
        // A part that came without a change of size, such as what shows under the pointer, isn't new later on.
        if let layers = list?.sublayers, layers.count != shown.count {
            let new = layers.filter { spots.object(forKey: $0) == nil }
            if !new.isEmpty, !isStill { join(new, among: layers) }
            note(new)
            shown.count = layers.count
        }
    }

    /// Other words in a row come a moment after all of the list was sent on its way. They go along with their row.
    private func join(_ new: [CALayer], among layers: [CALayer]) {
        let now = CACurrentMediaTime()
        let going = layers.filter { layer in spots.object(forKey: layer)?.way.map { abs($0.from) > 0.5 && now - $0.at < 0.5 } ?? false }
        guard !going.isEmpty else { return }
        for layer in new {
            let row = going.filter { $0.frame.minY - 1 <= layer.frame.minY && layer.frame.maxY <= $0.frame.maxY + 1 && $0.frame.intersects(layer.frame) }
            guard let row = row.min(by: { $0.bounds.height < $1.bounds.height }), let way = spots.object(forKey: row)?.way else { continue }
            layer.glide(from: way.from, since: way.at)
        }
        // It was drawn already in this turn, and the next one may be long in coming.
        CATransaction.flush()
    }
}

extension CALayer {
    /// Its upper edge, as it is laid out: without what turns or scales it for a moment, which goes on around its middle.
    fileprivate var top: CGFloat { frame.midY - bounds.height / 2 }

    /// How far the screen shows it from the place that it had until now. The one that it has got meanwhile says nothing of that.
    fileprivate func rest(from top: CGFloat) -> CGFloat { presentation().map { $0.top - top } ?? 0 }

    /// Goes to where it is from a place that is that much lower, on top of any way that it is still on.
    func glide(from way: CGFloat, _ key: String = "position.y", after delay: Double = 0, since: CFTimeInterval? = nil, lasting: Double = 0.4, bounce: Double = 0.08) {
        guard abs(way) > 0.5 else { return }
        let glide = CASpringAnimation(perceptualDuration: lasting, bounce: bounce)
        glide.keyPath = key
        glide.fromValue = way
        glide.toValue = 0
        glide.isAdditive = true
        glide.duration = glide.settlingDuration
        glide.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        // The screen may show a picture for a moment just before it begins. Without this that would be the end of the way.
        glide.fillMode = .backwards
        if delay > 0 || since != nil { glide.beginTime = convertTime(since ?? CACurrentMediaTime(), from: nil) + delay }
        add(glide, forKey: nil)
    }

    /// What there is more of it comes into sight from above, as fast as what is below makes room for that.
    /// Where it is new among others, that room begins `above` it, and is `whole` high.
    fileprivate func unveil(from height: CGFloat, above: CGFloat = 0, of whole: CGFloat? = nil) {
        // Its upper edge stays, whichever way the layer counts: some count from below.
        let veil = CALayer(), whole = whole ?? bounds.height, isDown = contentsAreFlipped()
        veil.backgroundColor = .black
        veil.anchorPoint = CGPoint(x: 0, y: isDown ? 0 : 1)
        veil.bounds = CGRect(x: 0, y: 0, width: bounds.width + 80, height: whole)
        veil.position = CGPoint(x: bounds.minX - 40, y: isDown ? bounds.minY - above : bounds.maxY + above)
        if Lookout.traces { print("TRACE unveil \(Int(height)) of \(Int(whole)) above \(Int(above)) · down \(isDown) flipped \(isGeometryFlipped) · \(delegate.map { String(describing: type(of: $0)) } ?? "no view")") }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            if self?.mask === veil { self?.mask = nil }
        }
        mask = veil
        veil.glide(from: max(0, height) - whole, "bounds.size.height")
        CATransaction.commit()
    }

    /// Comes into sight.
    fileprivate func arrive(after delay: Double, for seconds: Double = 0.22) {
        let light = CABasicAnimation(keyPath: "opacity")
        light.fromValue = 0
        light.duration = seconds
        light.beginTime = convertTime(CACurrentMediaTime(), from: nil) + delay
        light.fillMode = .backwards
        light.timingFunction = CAMediaTimingFunction(name: .easeOut)
        add(light, forKey: "arrives")
    }
}

extension ThreadView {
    /// It runs down to whoever is at it: its two ends go their own ways.
    fileprivate func stretch(from way: CGFloat, height: CGFloat) {
        layer?.glide(from: way)
        layer?.glide(from: height, "bounds.size.height")
    }
}
