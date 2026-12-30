import AppKit
import StarfenKit
import SwiftUI

/// What came before the things that a list shows, when it is read a page at a time from its end.
struct Earlier {
    /// Whether there is anything before what is shown.
    var isThere: Bool
    var isBeingRead: Bool
    /// The first thing shown. When that is another, something was put above, and the reader is moved along with their place.
    var first: String?
    /// Asks for the page before.
    var read: () -> Void
}

/// Keeps a scroll view at its end for whoever reads the end, and whoever scrolled back keeps their place:
/// as more is written, as the room changes, and as earlier things are put above. Near its beginning it asks for those.
struct StaysAtEnd: ViewModifier {
    /// How many times the user spoke in it from here. Whoever says more is shown the end again.
    var said: Int?
    var earlier: Earlier?
    /// What it was begun afresh with. When that changes, all that was in sight goes, and is seen going.
    var afresh: AnyHashable?
    /// The light it goes in then.
    var light = Light.violet

    @State private var position = ScrollPosition(edge: .bottom)
    @State private var readsEnd = true
    @State private var isNearStart = false
    /// Whether there ever was more before it. Then the little that was read so far stands at the lower end, where it stays
    /// when the rest comes above it.
    @State private var hadEarlier = false
    @State private var watch = Watch()
    @State private var hand = ListHand()
    @Environment(\.isInFront) private var isInFront
    @Environment(AppModel.self) private var model

    /// How far from the end still counts as reading it.
    private static let near: CGFloat = 24
    /// With `STARFEN_TRACE` set, every move is printed, to see why a view is where it is.
    private static let traces = ProcessInfo.processInfo.environment["STARFEN_TRACE"] != nil

    private final class Watch {
        var sizedAt = Date.distantPast
        var offset: CGFloat = 0
    }

    /// What a list begins with: a change of it means that something was put above, or taken from there.
    private struct Beginning: Hashable {
        var first: String?
        var hasEarlier = false
    }

    private struct Extent: Equatable {
        var offset: CGFloat
        var content: CGFloat
        var container: CGFloat
        var width: CGFloat

        init(_ geometry: ScrollGeometry) {
            offset = geometry.contentOffset.y
            content = geometry.contentSize.height
            container = geometry.containerSize.height
            width = geometry.containerSize.width
        }

        /// How much of it lies below what is in sight.
        var below: CGFloat { content - container - offset }
        /// Whether the beginning is within a screen of what is in sight: the page before is asked for by then.
        var isNearStart: Bool { offset < max(320, container) }
    }

    func body(content: Content) -> some View {
        let beginning = Beginning(first: earlier?.first, hasEarlier: earlier?.isThere ?? false)
        let ask = AskEarlier(
            isNear: isNearStart, isInFront: isInFront, isThere: earlier?.isThere ?? false, isBeingRead: earlier?.isBeingRead ?? false, first: earlier?.first
        )
        content
            .environment(\.readsEnd, readsEnd)
            .environment(\.listHand, hand)
            .environment(\.listBeginning, beginning)
            .environment(\.listAfresh, ListAfresh(id: afresh, light: light))
            .scrollPosition($position)
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .defaultScrollAnchor(readsEnd ? .bottom : .top, for: .sizeChanges)
            .defaultScrollAnchor(hadEarlier || earlier?.isThere == true ? .bottom : .top, for: .alignment)
            .onScrollPhaseChange { _, phase, context in
                hand.isScrolling = phase != .idle
                if Self.traces { print("TRACE end phase \(phase) below \(Int(Extent(context.geometry).below))") }
                if phase == .idle { reads(Extent(context.geometry).below < Self.near) }
            }
            .onScrollGeometryChange(for: Extent.self) { Extent($0) } action: { old, new in
                let sized = old.content != new.content || old.container != new.container
                if Self.traces { print("TRACE end offset \(Int(new.offset)) content \(Int(new.content)) room \(Int(new.container)) below \(Int(new.below)) reads \(readsEnd) scrolling \(hand.isScrolling)") }
                if sized { watch.sizedAt = Date() }
                watch.offset = new.offset
                if isNearStart != new.isNearStart { isNearStart = new.isNearStart }
                if !hand.isScrolling, !hand.isHolding, sized || Date().timeIntervalSince(watch.sizedAt) < 0.3 {
                    // The system keeps the place by the content alone. When the room changes, the end slips away.
                    if readsEnd, new.below > 0.5 { position.scrollTo(edge: .bottom) }
                } else {
                    // The hand decides, and is followed as it goes.
                    reads(new.below < Self.near)
                }
            }
            .task(id: ask) {
                guard ask.isDue else { return }
                // A list that is only just laid out is at its beginning for a moment, before it is shown its end. Whoever
                // scrolls there only waits until the page that came last is laid out.
                try? await Task.sleep(for: .milliseconds(hand.isScrolling ? 30 : 120))
                // A window that nobody sees isn't laid out either: it waits as well.
                while !Task.isCancelled, !model.isSeen { try? await Task.sleep(for: .seconds(1), tolerance: .seconds(0.5)) }
                guard !Task.isCancelled else { return }
                earlier?.read()
            }
            .onAppear {
                hand.lets = { place in
                    reads(false)
                    // A scroll view that was put at its end goes on to look for it, until it is told of another place.
                    position.scrollTo(y: place ?? watch.offset)
                }
            }
            .onChange(of: earlier?.isThere, initial: true) { _, isThere in
                if isThere == true, !hadEarlier { hadEarlier = true }
            }
            // One that was begun afresh is as short as it is, and begins at the top.
            .onChange(of: afresh) { hadEarlier = earlier?.isThere == true }
            .onChange(of: said) {
                reads(true)
                position.scrollTo(edge: .bottom)
            }
    }

    private func reads(_ end: Bool) {
        if readsEnd != end { readsEnd = end }
    }
}

extension View {
    /// For a scroll view of things in the order they came: see `StaysAtEnd`. Its content takes `keepsEnd()`.
    func staysAtEnd(said: Int? = nil, earlier: Earlier? = nil, afresh: AnyHashable? = nil, light: Light = .violet) -> some View {
        modifier(StaysAtEnd(said: said, earlier: earlier, afresh: afresh, light: light))
    }

    /// For what is inside such a scroll view: holds the real end in sight, which SwiftUI alone loses.
    /// A line in it that is too wide is cut, and doesn't make the scroll view wider than its room.
    func keepsEnd() -> some View {
        NoWider { self }.background(EndKeeper())
    }
}

/// What a list, those in it, and the one who looks after it tell each other about how it is read.
final class ListHand {
    /// Whether the user scrolls the list right now.
    fileprivate(set) var isScrolling = false
    fileprivate weak var lookout: Lookout?
    fileprivate var lets: (CGFloat?) -> Void = { _ in }
    private var heldAt = Date.distantPast

    /// Whether something was clicked just now that changes what the list shows.
    fileprivate var isHolding: Bool { Date().timeIntervalSince(heldAt) < 0.3 }

    /// For whoever changes what the list shows by a click: what was clicked stays under the pointer.
    func hold() {
        let event = NSApp.currentEvent
        let isClick = event.map { [.leftMouseUp, .leftMouseDown].contains($0.type) } ?? false
        lookout?.hold(at: isClick ? event?.locationInWindow : nil)
        heldAt = Date()
        lets(nil)
    }

    /// For a card that a click opens or closes. Whoever reads the end goes on to, and anybody else keeps their place.
    func turns() {
        if lookout?.keepsEnd != true { hold() }
    }

    /// For whoever puts more above the rest by a click: what is there makes room for it.
    func unroll() { lookout?.unrolls = true }

    /// For a card or a bubble of the talk, when it comes and when it goes.
    func sees(_ end: TalkEnd) { lookout?.sees(end) }
}

private struct ListHandKey: EnvironmentKey {
    static let defaultValue: ListHand? = nil
}

private struct ListBeginningKey: EnvironmentKey {
    static let defaultValue: AnyHashable? = nil
}

/// What a list was begun afresh with, and the light that what was there goes in.
private struct ListAfresh: Equatable {
    var id: AnyHashable?
    var light = Light.violet
}

private struct ListAfreshKey: EnvironmentKey {
    static let defaultValue = ListAfresh()
}

extension EnvironmentValues {
    /// What the list around this was begun afresh with.
    fileprivate var listAfresh: ListAfresh {
        get { self[ListAfreshKey.self] }
        set { self[ListAfreshKey.self] = newValue }
    }

    /// How the list around this is read.
    var listHand: ListHand? {
        get { self[ListHandKey.self] }
        set { self[ListHandKey.self] = newValue }
    }

    /// What the list around this begins with.
    fileprivate var listBeginning: AnyHashable? {
        get { self[ListBeginningKey.self] }
        set { self[ListBeginningKey.self] = newValue }
    }
}

private struct ReadsEndKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Whether the scroll view around this is being read at its end.
    var readsEnd: Bool {
        get { self[ReadsEndKey.self] }
        set { self[ReadsEndKey.self] = newValue }
    }
}

/// Puts one who looks after it behind a list.
private struct EndKeeper: NSViewRepresentable {
    @Environment(\.readsEnd) private var readsEnd
    @Environment(\.listHand) private var hand
    @Environment(\.listBeginning) private var beginning
    @Environment(\.listAfresh) private var afresh
    @Environment(\.theme) private var theme
    @Environment(\.isPicture) private var isPicture
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> Lookout { Lookout() }

    func updateNSView(_ view: Lookout, context: Context) {
        view.keepsEnd = readsEnd
        view.isStill = isPicture || reduceMotion
        view.beginning = beginning
        view.isScrolled = { [weak hand] in hand?.isScrolling ?? false }
        view.puts = { [weak hand] in hand?.lets($0) }
        hand?.lookout = view
        view.lights = theme.leaving(afresh.light)
        view.afresh = afresh.id
        view.attach()
    }
}
