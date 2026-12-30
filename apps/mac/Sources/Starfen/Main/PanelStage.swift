import AppKit
import QuartzCore
import SwiftUI

/// The panel that is open, if one is. This alone is made anew when that changes, and not the window around it.
struct Panels: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        PanelStage(overlay: model.overlay).allowsHitTesting(model.overlay != nil)
    }
}

/// What lies over the window: search, the settings, the sky. The window dims at once, and the panel comes as soon as it is
/// made. Layers move both, so nothing stands still while it is made, and nothing under it is laid out again.
private struct PanelStage: NSViewRepresentable {
    let overlay: Overlay?
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @Environment(\.chrome) private var chrome
    @Environment(\.isPicture) private var isPicture
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> PanelStageView { PanelStageView() }

    func updateNSView(_ view: PanelStageView, context: Context) {
        let (model, chrome, isPicture) = (model, chrome, isPicture)
        view.make = { overlay in
            AnyView(Surrounded(place: model.place, model: model, chrome: chrome, isPicture: isPicture, content: AnyView(Panel(overlay: overlay))))
        }
        view.isStill = isPicture
        view.isCalm = reduceMotion
        view.dim.color = NSColor(theme.base).withAlphaComponent(0.55)
        view.close = { model.overlay = nil }
        view.grows = { [weak view] overlay in
            guard let view else { return nil }
            if overlay == .screen { return model.screenFrom.map { (view.convert($0, from: nil), ScreenSheet.place(in: view.bounds.size)) } }
            if overlay == .computer { return model.gearPlace.map { (view.convert($0, from: nil), ComputerSettings.place(in: view.bounds.size)) } }
            guard let gallery = model.gallery, let from = gallery.from else { return nil }
            return (view.convert(from, from: nil), gallery.place(in: view.bounds.size))
        }
        view.show(overlay)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: PanelStageView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 1010, height: 700))
    }
}

private struct Panel: View {
    let overlay: Overlay
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack {
            // A click beside the panel closes it. One on its glass, where nothing is, does nothing.
            Scrim(color: .clear) {
                // The second click of a double click was meant for what opened the panel.
                if NSApp.currentEvent?.clickCount ?? 1 < 2 { model.overlay = nil }
            }
            switch overlay {
            case .search: SearchPanel()
            case .machine: SettingsView()
            case .sky: SkyPlace()
            case .newWork: NewWorkPanel()
            case .session: SessionPanel()
            case .usage: UsagePanel()
            case .computer: ComputerSettings()
            case .screen: ScreenSheet()
            case .workUsage: WorkUsagePanel()
            case .sure: SurePanel()
            case .preview: GalleryPanel()
            case .welcome:
                if let catchup = model.catchup { WelcomeBack(catchup: catchup) }
            }
        }
    }
}

/// Where a panel lies, over the dimmed window. Without one, all that is under this gets the clicks.
final class PanelStageView: NSView {
    /// How much there can be over this in the window: the menu bar and the row with the lights.
    static let over: CGFloat = 80

    fileprivate var make: (Overlay) -> AnyView = { _ in AnyView(EmptyView()) }
    fileprivate var close: () -> Void = {}
    /// Where a file that is looked at was clicked, and where it lies now. The same for the sheets of its computer.
    fileprivate var grows: (Overlay) -> (from: CGRect, to: CGRect)? = { _ in nil }
    fileprivate let dim = Scrim.Dim()
    /// Whether it is there at once, for a picture.
    fileprivate var isStill = false
    /// Whether it only fades, for whoever wants little to move.
    fileprivate var isCalm = false

    private var shown: Overlay?
    private var panel: OwnHost?
    /// The stage with a panel on it, if there is one.
    private static weak var covering: PanelStageView?

    /// Whether a view lies under a panel: there the pointer has nothing to say about it.
    static func covers(_ view: NSView) -> Bool {
        guard let stage = covering, stage.window === view.window else { return false }
        return !view.isDescendant(of: stage)
    }
    /// Makes the panel, once the window has begun to dim.
    private var making: Timer?

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        dim.isHidden = true
        // What a panel makes nothing of comes here too, so this is only for the moment before there is one.
        dim.onClick = { [weak self] in if let self, self.panel == nil { self.close() } }
        addSubview(dim)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not from a file") }

    override func layout() {
        super.layout()
        // In full screen the row with the lights is over this. It dims along with the page.
        let all = CGRect(x: 0, y: -PanelStageView.over, width: bounds.width, height: bounds.height + PanelStageView.over)
        if dim.frame != all { dim.frame = all }
        if let panel, panel.frame != bounds { panel.frame = bounds }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let point = superview.map { convert(point, from: $0) } ?? point
        guard shown != nil, bounds.contains(point) else { return nil }
        return panel?.target(at: point) ?? dim
    }

    /// A key that a panel listens to isn't for one that is on its way out.
    override func performKeyEquivalent(with event: NSEvent) -> Bool { panel?.performKeyEquivalent(with: event) ?? false }

    override func accessibilityChildren() -> [Any]? { panel.map { [$0] } ?? [] }

    fileprivate func show(_ overlay: Overlay?) {
        guard overlay != shown else { return }
        let before = shown, wasOpen = shown != nil
        shown = overlay
        making?.invalidate()
        making = nil
        panel.map { goes($0, to: before) }
        panel = nil
        if wasOpen != (overlay != nil) {
            overlay == nil ? clears() : dims()
            // What is under the panel gives up its say about the pointer, and takes it back afterwards.
            if overlay != nil { Self.covering = self } else if Self.covering === self { Self.covering = nil }
            window?.resetCursorRects()
        }
        guard let overlay else { return }
        if isStill { return bring(overlay) }
        // Making one takes a few frames. The first of them shows already that something comes.
        let timer = Timer(timeInterval: 0.012, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self.map { $0.shown.map($0.bring) } }
        }
        RunLoop.main.add(timer, forMode: .common)
        making = timer
    }

    private func bring(_ overlay: Overlay) {
        making = nil
        let host = OwnHost(rootView: make(overlay))
        host.frame = bounds
        addSubview(host)
        panel = host
        guard !isStill, let layer = host.layer else { return }
        let start = start(of: overlay)
        let grows = CASpringAnimation(perceptualDuration: start == nil ? 0.34 : 0.4, bounce: start == nil ? 0.12 : 0.08)
        layer.comes(from: isCalm ? nil : start ?? small, by: grows)
    }

    private func goes(_ host: OwnHost, to overlay: Overlay?) {
        // Nobody types into what is on its way out.
        if let has = window?.firstResponder as? NSView, has.isDescendant(of: host) { window?.makeFirstResponder(nil) }
        guard !isStill, let layer = host.layer else { return host.removeFromSuperview() }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak host] in host?.removeFromSuperview() }
        let end = overlay.flatMap(start)
        // A sheet goes back whole, and fades only once it is small: fading where it lies, the page shows through its words.
        // A file that is looked at fades on its way, into the same picture.
        let isWhole = end != nil && overlay != .preview && !isCalm
        if isWhole { layer.leaves() } else { layer.fade(to: 0, for: end == nil ? 0.15 : 0.22) }
        if !isCalm {
            let shrinks = isWhole ? CASpringAnimation(perceptualDuration: 0.32, bounce: 0) : CABasicAnimation()
            shrinks.keyPath = "transform"
            shrinks.toValue = end ?? small
            shrinks.duration = isWhole ? 0.36 : end == nil ? 0.15 : 0.22
            if !isWhole { shrinks.timingFunction = CAMediaTimingFunction(name: end == nil ? .easeIn : .easeInEaseOut) }
            shrinks.fillMode = .forwards
            shrinks.isRemovedOnCompletion = false
            layer.add(shrinks, forKey: nil)
        }
        CATransaction.commit()
    }

    /// A little smaller than it is, around its middle. A layer of a view turns and grows around its corner.
    private var small: CATransform3D {
        CATransform3DScale(CATransform3DMakeTranslation(bounds.width * 0.015, bounds.height * 0.015, 0), 0.97, 0.97, 1)
    }

    /// What was clicked in the window, from which a file that is looked at grows. It goes back there too.
    private func start(of overlay: Overlay) -> CATransform3D? {
        guard [.preview, .screen, .computer].contains(overlay), let (from, to) = grows(overlay), to.width > 0 else { return nil }
        let share = max(0.05, from.width / to.width)
        return CATransform3DScale(CATransform3DMakeTranslation(from.midX - to.midX * share, from.midY - to.midY * share, 0), share, share, 1)
    }

    private func dims() {
        dim.isHidden = false
        guard !isStill, let layer = dim.layer else { return }
        layer.fade(from: layer.animation(forKey: CALayer.fades) == nil ? 0 : layer.presentation()?.opacity ?? 0, for: 0.2)
    }

    private func clears() {
        guard !isStill, let layer = dim.layer else { return dim.isHidden = true }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, self.shown == nil else { return }
            self.dim.isHidden = true
            self.dim.layer?.removeAnimation(forKey: CALayer.fades)
        }
        layer.fade(to: 0, for: 0.18)
        CATransaction.commit()
    }
}

/// What lies over all there is and comes out of something in it, such as a list out of the button that was clicked. Layers have it
/// grow: in SwiftUI a field in it would be painted anew for each size on the way, and all of the window would wait for that.
struct ComesOut<Content: View>: NSViewRepresentable {
    let spot: CGRect
    /// How small it is where it comes out, and how much it springs once it is out.
    let small: Double
    let bounce: Double
    /// Whether it is on its way back into what it came out of, as a card is that was answered.
    let isGoing: Bool
    let content: Content
    @Environment(AppModel.self) private var model
    @Environment(\.chrome) private var chrome
    @Environment(\.isPicture) private var isPicture
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(of spot: CGRect, small: Double = 0.3, bounce: Double = 0.24, isGoing: Bool = false, @ViewBuilder content: () -> Content) {
        (self.spot, self.small, self.bounce, self.isGoing, self.content) = (spot, small, bounce, isGoing, content())
    }

    final class Host: OwnHost {
        /// How large it is where it begins, if it hasn't come yet.
        var start: CATransform3D?
        var bounce = 0.24
        var isStill = false
        private var isBack = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil, !isStill else { return }
            layer?.comes(from: start, by: CASpringAnimation(perceptualDuration: 0.36, bounce: bounce))
            isStill = true
        }

        /// Goes back to where it began: whole on its way, and out of sight once it is small. Whoever asked for that takes it away then.
        func goBack() {
            guard !isBack, let layer else { return }
            isBack = true
            guard let start else { return layer.fade(to: 0, for: 0.15) }
            layer.leaves()
            let shrinks = CASpringAnimation(perceptualDuration: 0.32, bounce: 0)
            (shrinks.keyPath, shrinks.toValue, shrinks.duration) = ("transform", start, 0.36)
            // From as large as it is now: it may not be out all the way yet.
            shrinks.fromValue = layer.presentation()?.transform
            (shrinks.fillMode, shrinks.isRemovedOnCompletion) = (.forwards, false)
            layer.add(shrinks, forKey: nil)
        }
    }

    /// The room that it grows in. A layer is moved in the room of the view above its own, and this one counts from above, as the
    /// pages do. The one that SwiftUI gives counts from below: there it came out of a place as far from the bottom as its spot is from the top.
    final class Room: NSView {
        let host: Host

        init(host: Host) {
            self.host = host
            super.init(frame: .zero)
            addSubview(host)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not from a file") }

        override var isFlipped: Bool { true }

        override func resizeSubviews(withOldSize old: NSSize) {
            super.resizeSubviews(withOldSize: old)
            host.frame = bounds
        }
    }

    private var inside: AnyView {
        AnyView(Surrounded(place: model.place, model: model, chrome: chrome, isPicture: isPicture, content: AnyView(content)))
    }

    func makeNSView(context: Context) -> Room {
        let host = Host(rootView: inside)
        host.wantsLayer = true
        (host.isStill, host.bounce) = (isPicture, bounce)
        if !reduceMotion { host.start = CATransform3DScale(CATransform3DMakeTranslation(spot.midX * (1 - small), spot.midY * (1 - small), 0), small, small, 1) }
        return Room(host: host)
    }

    func updateNSView(_ room: Room, context: Context) {
        room.host.rootView = inside
        if isGoing { room.host.goBack() }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView room: Room, context: Context) -> CGSize? { proposal.replacingUnspecifiedDimensions() }
}

extension CALayer {
    static let fades = "fades"

    /// Fades in, and gets to its size from another one, if there is one.
    fileprivate func comes(from start: CATransform3D?, by grows: CASpringAnimation) {
        fade(from: 0, for: 0.18)
        guard let start else { return }
        grows.keyPath = "transform"
        grows.fromValue = start
        grows.duration = grows.settlingDuration
        grows.fillMode = .backwards
        add(grows, forKey: nil)
    }

    /// Comes into sight from how much of it is seen now.
    func fade(from seen: Float, for seconds: Double) {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = seen
        fade.toValue = 1
        fade.duration = seconds
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        fade.fillMode = .backwards
        add(fade, forKey: Self.fades)
    }

    /// Stays whole in sight while it gets small, and is gone before it is where it goes.
    fileprivate func leaves() {
        let seen = animation(forKey: Self.fades) == nil ? 1 : presentation()?.opacity ?? 1
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [seen, seen, 0]
        fade.keyTimes = [0, 0.52, 1]
        fade.duration = 0.2
        fade.fillMode = .forwards
        fade.isRemovedOnCompletion = false
        add(fade, forKey: Self.fades)
    }

    /// Goes out of sight, and stays like that until something is done about it.
    func fade(to left: Float, for seconds: Double) {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = animation(forKey: Self.fades) == nil ? 1 : presentation()?.opacity ?? 1
        fade.toValue = left
        fade.duration = seconds
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        fade.fillMode = .forwards
        fade.isRemovedOnCompletion = false
        add(fade, forKey: Self.fades)
    }
}

/// The dimming behind a panel, as a view of AppKit's own: only that lies over a web page.
struct Scrim: NSViewRepresentable {
    let color: NSColor
    let onClick: () -> Void

    final class Dim: NSView {
        var onClick: (() -> Void)?
        var color = NSColor.clear { didSet { if color != oldValue { layer?.backgroundColor = color.cgColor } } }

        init() {
            super.init(frame: .zero)
            wantsLayer = true
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not from a file") }

        override func mouseDown(with event: NSEvent) { onClick?() }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    func makeNSView(context: Context) -> Dim { Dim() }

    func updateNSView(_ view: Dim, context: Context) {
        view.color = color
        view.onClick = onClick
    }
}
