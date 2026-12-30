import AppKit
import SwiftUI

extension View {
    /// Has the page follow what opens at its lower edge, until all of that is in sight, or its first line is at the top.
    func comesIntoSight(_ isOpen: Bool) -> some View { modifier(IntoSight(isOpen: isOpen)) }
}

private struct IntoSight: ViewModifier {
    let isOpen: Bool
    @State private var page = PageGlide()

    /// Where it is once it is open. SwiftUI knows that as soon as it begins to open.
    private nonisolated struct Place: Equatable {
        var isOpen = false
        /// How far its first line is from the top of what is in sight, and how much of it is below the end of that.
        var above: CGFloat = 0
        var hidden: CGFloat = 0
    }

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: Place.self) { [isOpen] proxy in
                guard isOpen, let seen = proxy.bounds(of: .scrollView) else { return Place() }
                return Place(isOpen: true, above: -seen.minY, hidden: proxy.size.height - seen.maxY)
            } action: { [page] old, new in
                if new.isOpen, !old.isOpen { page.move(by: min(new.hidden + 14, new.above - 14)) }
            }
            .background(PageMark(page: page))
    }
}

/// Moves a page at the pace at which things open on it.
@MainActor private final class PageGlide: NSObject {
    weak var mark: NSView?
    private var link: CADisplayLink?
    private var start: CFTimeInterval = 0
    private var from: CGFloat = 0
    private var way: CGFloat = 0
    private var last: CGFloat = 0

    func move(by way: CGFloat) {
        guard way > 0.5, let mark, let clip = mark.enclosingScrollView?.contentView else { return }
        stop()
        (start, from, last) = (0, clip.bounds.minY, clip.bounds.minY)
        self.way = way
        let link = mark.displayLink(target: self, selector: #selector(step))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func step(_ link: CADisplayLink) {
        // Whoever scrolls meanwhile has the page.
        guard let scroll = mark?.enclosingScrollView, abs(scroll.contentView.bounds.minY - last) < 1 else { return stop() }
        if start == 0 { start = link.timestamp }
        let clip = scroll.contentView, time = link.targetTimestamp - start
        var place = clip.bounds
        place.origin.y = from + Motion.folds.value(target: way, time: time)
        clip.scroll(to: clip.constrainBoundsRect(place).origin)
        scroll.reflectScrolledClipView(clip)
        last = clip.bounds.minY
        if time > 0.6 { stop() }
    }

    private func stop() {
        link?.invalidate()
        link = nil
    }
}

private struct PageMark: NSViewRepresentable {
    let page: PageGlide

    final class Point: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Point { Point() }
    func updateNSView(_ view: Point, context: Context) { page.mark = view }
}
