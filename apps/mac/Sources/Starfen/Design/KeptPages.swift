import AppKit
import QuartzCore
import StarfenKit
import SwiftUI

/// Where a page is: in front of the user, or kept behind the one that is. All that is in the page has the same one of these,
/// so when that changes only those hear of it who ask.
final class PagePlace {
    @Told fileprivate(set) var isFront: Bool
    /// The page that this one is a part of, and the app that it is in.
    fileprivate weak var around: PagePlace?
    private weak var model: AppModel?
    /// What is done once the page is in front.
    private var waits: [() -> Void] = []
    /// How far the page goes on at each side of the room that it has, where nobody sees it.
    @Told fileprivate(set) var margin: CGFloat = 0
    /// What the page wears, if it doesn't simply wear what the app does. Whoever asks for a part of it is told only of that.
    @Told fileprivate var dress: Dress? = nil {
        didSet { (sky, glassWorn) = (dress?.sky, dress?.glass) }
    }
    @Told fileprivate(set) var sky: Sky? = nil
    @Told private var glassWorn: Glass? = nil

    var worn: Dress? { dress ?? model?.dress }
    var glass: Glass? { glassWorn ?? model?.dress.glass }

    init(model: AppModel? = nil, around: PagePlace? = nil, isFront: Bool = true) {
        (self.model, self.around, _isFront) = (model, around, Told(wrappedValue: isFront))
    }

    fileprivate var isInFront: Bool { isFront && around?.isInFront ?? true }
    fileprivate var isResting: Bool { !isInFront || model?.isResting ?? false }
    /// Whether it is behind another page right now. Whoever asks isn't told when that changes.
    var isBehind: Bool { !$isFront || around?.isBehind ?? false }

    /// The page itself, or the one around it, that is behind another.
    private var behind: PagePlace? { $isFront ? around?.behind : self }

    /// Has something done as soon as the page is in front, with all that it is a part of.
    fileprivate func whenInFront(_ work: @escaping () -> Void) {
        guard let behind else { return work() }
        behind.waits.append { [weak self] in self?.whenInFront(work) }
    }

    fileprivate func comesToFront() {
        isFront = true
        let waits = waits
        self.waits = []
        waits.forEach { $0() }
    }
}

private struct PagePlaceKey: EnvironmentKey {
    static let defaultValue = PagePlace()
}

extension EnvironmentValues {
    var pagePlace: PagePlace {
        get { self[PagePlaceKey.self] }
        set { self[PagePlaceKey.self] = newValue }
    }

    /// Whether the page around this is in front. One that is kept behind another has nothing to ask for.
    var isInFront: Bool { pagePlace.isInFront }
    /// Whether nobody looks, so that nothing has to move: the user is in another app, or at another page.
    var isResting: Bool { pagePlace.isResting }
}

/// What a page read last of all that the app knows, for as long as it is behind another one.
final class Last<Value> {
    private var value: Value?

    /// How it is now, or in a page behind another one how it was. Such a page is told once it is in front again, and one
    /// that is in front isn't told of leaving: that costs it nothing.
    func read(in place: PagePlace, _ now: () -> Value) -> Value {
        if let value, place.isBehind, !place.isInFront { return value }
        let now = now()
        value = now
        return now
    }
}

/// A part of what the app knows, for a page that stays when it is left. In front it follows each change. Behind another page
/// it goes on with what it had, so that nothing is worked out where nobody looks.
@propertyWrapper struct Held<Value>: DynamicProperty {
    private let now: (AppModel) -> Value
    @Environment(AppModel.self) private var model
    @Environment(\.pagePlace) private var place
    @State private var last = Last<Value>()

    init(_ now: @escaping (AppModel) -> Value) { self.now = now }

    var wrappedValue: Value { last.read(in: place) { now(model) } }
}

/// Shows one of several pages, and keeps the others as they were left: going back to one takes no time.
/// A page reads what it shows from the model by itself, since only its name is told to it from outside.
struct KeptPages<Name: Hashable, Page: View>: View {
    let front: Name
    /// The pages as they stand beside each other, or under each other: one comes in from the side where it is.
    var among: [Name] = []
    var axis = Axis.horizontal
    /// How far a page comes.
    var way: CGFloat = 22
    /// The pages that are made before they are asked for, while nothing else goes on.
    var ahead: [Name] = []
    /// How many are kept besides the one in front.
    var keeps = 4
    /// The ones that are let go of as soon as they are left.
    var forgets: (Name) -> Bool = { _ in false }
    /// The ones that stand in a column in the middle, all of them. When the room beside the list changes, they only move.
    var inMiddle: (Name) -> Bool = { _ in false }
    /// What comes and goes beside the pages, or below. If their room changes at once with it, all in them glides to where it is then.
    var beside: AnyHashable?
    /// What can be done for a page before it is made ahead, a little at a time.
    var readies: @MainActor (Name) async -> Void = { _ in }
    /// Holds all of the pages while none of them is shown, for what goes and comes again.
    var keeper: PagesKeeper?
    @ViewBuilder var page: (Name) -> Page
    @Environment(\.pagePlace) private var around

    var body: some View { PagesStand(pages: self, dress: around.worn) }
}

/// Puts the pages into the window.
private struct PagesStand<Name: Hashable, Page: View>: NSViewRepresentable {
    let pages: KeptPages<Name, Page>
    let dress: Dress?

    @Environment(AppModel.self) private var model
    @Environment(\.chrome) private var chrome
    @Environment(\.isPicture) private var isPicture
    @Environment(\.pagePlace) private var around
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> PagesView {
        // One that is still on its way out can't be in two places.
        if let kept = pages.keeper?.pages, kept.superview == nil { return kept }
        let view = PagesView()
        pages.keeper?.pages = view
        return view
    }

    func updateNSView(_ view: PagesView, context: Context) {
        let (model, chrome, isPicture, page) = (model, chrome, isPicture, pages.page)
        view.make = { name in
            guard let name = name.base as? Name else { return AnyView(EmptyView()) }
            return AnyView(page(name))
        }
        view.model = model
        view.surround = { place, content in AnyView(Surrounded(place: place, model: model, chrome: chrome, isPicture: isPicture, content: content)) }
        view.keeps = pages.keeps
        view.forgets = { [forgets = pages.forgets] in ($0.base as? Name).map(forgets) ?? true }
        view.inMiddle = { [inMiddle = pages.inMiddle] in ($0.base as? Name).map(inMiddle) ?? false }
        view.readies = { [readies = pages.readies] in if let name = $0.base as? Name { await readies(name) } }
        view.isStill = isPicture
        view.isCalm = reduceMotion
        if view.beside != pages.beside {
            if view.beside != nil, context.transaction.animation == nil, !isPicture, !reduceMotion { Shift.begin() }
            view.beside = pages.beside
        }
        view.around = around
        view.ahead = isPicture ? [] : pages.ahead
        view.dress = dress
        view.show(pages.front, from: { [front = pages.front, among = pages.among, axis = pages.axis, way = pages.way] before in
            guard let before = before?.base as? Name, let old = among.firstIndex(of: before), let new = among.firstIndex(of: front) else { return .zero }
            let far = new > old ? way : -way
            return axis == .horizontal ? CGSize(width: far, height: 0) : CGSize(width: 0, height: far)
        })
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: PagesView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 600, height: proposal.height ?? 400)
    }
}

/// Holds pages that come and go together, so that they aren't made anew when they come again.
final class PagesKeeper {
    fileprivate var pages: PagesView?
}

/// What a page finds around itself. It is a window's content of its own, so nothing comes to it from the views around it.
struct Surrounded: View {
    let place: PagePlace
    let model: AppModel
    let chrome: Chrome
    let isPicture: Bool
    let content: AnyView

    var body: some View {
        // How clear the glass is, its views ask the page themselves.
        let theme = Theme(sky: place.sky ?? model.sky)
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .allowsWindowActivationEvents(true)
            .environment(model)
            .environment(\.theme, theme)
            .environment(\.chrome, chrome)
            .environment(\.pagePlace, place)
            .environment(\.stillSky, isPicture || model.isSkyStill)
            .environment(\.isPicture, isPicture)
            .foregroundStyle(theme.text)
            .font(.ui(13))
    }
}

/// A part of the window that is laid out by itself. It has the room that it gets, and never asks for another.
class OwnHost: NSHostingView<AnyView> {
    required init(rootView: AnyView) {
        super.init(rootView: rootView)
        sizingOptions = []
        // Without the window's safe area no list in it is drawn out under the window's title: there it would lie over the
        // bar, and take the clicks on the tabs.
        safeAreaRegions = []
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not from a file") }

    /// The system asks this of the page around, where nothing says that such a click counts.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// What in it gets a click there. One that brings the window to the front does what it is on: the rows of a list would
    /// keep it for the window alone, so the host takes it for them.
    func target(at point: NSPoint) -> NSView? {
        guard let hit = hitTest(point) else { return nil }
        if let window, !window.isKeyWindow, let event = NSApp.currentEvent, event.type == .leftMouseDown,
           !(hit is NSText || hit is NSControl), !hit.acceptsFirstMouse(for: event) { return self }
        return hit
    }
}

/// A view that lays out by itself what is in it, after the page that it is on.
protocol LaysItselfOut {}

/// While the room of the pages changes with what is beside them, or below. They are laid out for the new one once, and each layer goes
/// there from where it was: to lay them out for every size on the way would take longer than the screen has for a picture.
enum Shift {
    private static var until = 0.0
    static var isOn: Bool { CACurrentMediaTime() < until }

    /// It lasts until the pages are laid out, however long that takes, and a moment more for what follows them.
    static func begin() {
        until = .infinity
        DispatchQueue.main.async { until = CACurrentMediaTime() + 0.1 }
    }

    /// What lies in a page that was just laid out is laid out next, however long that one took.
    static func goesOn() { until = max(until, CACurrentMediaTime() + 0.1) }

    /// Where a layer is, and where what is in it begins: a view that cuts off its edges moves its content by that alone.
    struct Place {
        let layer: CALayer, was: CGRect, began: CGPoint

        fileprivate init(_ layer: CALayer) { (self.layer, was, began) = (layer, layer.frame, layer.bounds.origin) }
    }

    /// Where each layer in this one is. What lies in kept pages is theirs to see to.
    static func places(in layer: CALayer) -> [Place] {
        ((layer.sublayers ?? []) + (layer.mask.map { [$0] } ?? [])).flatMap { [Place($0)] + (isWhole($0) ? [] : places(in: $0)) }
    }

    /// Whether what is in a layer is laid out by somebody else, later.
    private static func isWhole(_ layer: CALayer) -> Bool { layer.delegate is PagesView || layer.delegate is LaysItselfOut }

    static func glide(_ place: Place) {
        let (layer, was, now) = (place.layer, place.was, place.layer.frame), isPainted = layer.contents != nil
        // How far a list is scrolled is up to the list (`Lookout`).
        if !(layer.delegate is NSClipView) {
            glide(layer, by: place.began.x - layer.bounds.minX, "bounds.origin.x")
            glide(layer, by: place.began.y - layer.bounds.minY, "bounds.origin.y")
        }
        let isOther = !(layer.delegate is PagesView) && (abs(was.width - now.width) > 0.5 || abs(was.height - now.height) > 0.5)
        // A picture would be stretched on its way to another size.
        if isOther, !isPainted { grow(layer, from: was) } else { go(layer, by: was.minX - now.minX, was.minY - now.minY) }
        guard isOther, isPainted || isWhole(layer) else { return }
        // What is in it is there for the new size at once. How it was goes out over that.
        let fade = CATransition()
        (fade.type, fade.duration, fade.timingFunction) = (.fade, 0.28, CAMediaTimingFunction(name: .easeOut))
        fade.fillMode = .backwards
        layer.add(fade, forKey: kCATransition)
    }

    /// Has a layer go to its new size too. What is in it stays where it is from its corner.
    static func grow(_ layer: CALayer, from was: CGRect) {
        let now = layer.frame, wider = was.width - now.width, higher = was.height - now.height
        go(layer, by: was.minX - now.minX + wider * layer.anchorPoint.x, was.minY - now.minY + higher * layer.anchorPoint.y)
        glide(layer, by: wider, "bounds.size.width")
        glide(layer, by: higher, "bounds.size.height")
    }

    private static func go(_ layer: CALayer, by x: CGFloat, _ y: CGFloat) {
        glide(layer, by: x)
        glide(layer, by: y, "position.y")
    }

    static func glide(_ layer: CALayer, by way: CGFloat, _ key: String = "position.x") {
        layer.glide(from: way, key, lasting: Motion.folds.response, bounce: 0)
    }
}

/// One page as a view of its own. While it is behind another one, what changes in it waits to be laid out until it is in front.
final class PageHost: OwnHost {
    var place = PagePlace()
    private(set) var isAsleep = false
    /// The room that it was laid out for last.
    private var laidOutFor = CGSize.zero
    /// What took the keys when the page was left, and what was selected in it.
    private var typed: (field: WeakView, range: NSRange?)?

    private struct WeakView { weak var view: NSView? }

    /// Where it lies, it is in front of the user from now on, as it was left.
    func steps(toFront isFront: Bool) {
        guard isFront != place.isFront || isFront == isAsleep else { return }
        if isFront {
            wake()
            place.comesToFront()
            alphaValue = 1
            isHidden = false
            takeKeysAgain()
        } else {
            giveUpKeys()
            place.isFront = false
            sleep()
        }
    }

    override func layout() {
        guard !isAsleep else { return }
        let before = Shift.isOn && laidOutFor != bounds.size ? layer.map(Shift.places) : nil
        super.layout()
        laidOutFor = bounds.size
        if let before {
            Shift.goesOn()
            before.forEach(Shift.glide)
        }
        InSight.look(in: self)
    }

    /// Has the page look so. It is told that by itself: if it went by its window, those behind would change with that at once.
    func wear(_ dress: Dress) {
        if place.dress != dress { place.dress = dress }
        if appearance?.name != dress.sky.appearance { appearance = NSAppearance(named: dress.sky.appearance) }
    }

    func sleep() { isAsleep = true }

    func wake() {
        guard isAsleep else { return }
        isAsleep = false
        needsLayout = true
    }

    /// Takes the keys away from a page that is left: nobody types into what can't be seen.
    func giveUpKeys() {
        typed = nil
        guard let window, let has = window.firstResponder as? NSView, has.isDescendant(of: self) else { return }
        // A field is typed in by an editor that the window lends to one after the other.
        let editor = has as? NSTextView
        typed = (WeakView(view: editor?.isFieldEditor == true ? editor?.delegate as? NSView : has), editor?.selectedRange())
        window.makeFirstResponder(nil)
    }

    /// Gives them back when it is in front again, and the words that were selected with them.
    func takeKeysAgain() {
        guard let (field, range) = typed, let view = field.view, let window, view.window === window, window.firstResponder === window else { return }
        typed = nil
        window.makeFirstResponder(view)
        if let editor = window.firstResponder as? NSTextView, let range, NSMaxRange(range) <= (editor.string as NSString).length { editor.setSelectedRange(range) }
    }
}

/// Where the pages lie, one over the other. Only the one in front is seen, and gets the clicks and the keys.
final class PagesView: NSView {
    fileprivate var make: (AnyHashable) -> AnyView = { _ in AnyView(EmptyView()) }
    fileprivate var surround: (PagePlace, AnyView) -> AnyView = { $1 }
    /// The page that all of this is in, if it is in one.
    fileprivate weak var around: PagePlace?
    fileprivate weak var model: AppModel?
    /// What the window wears. The page in front changes with it. Those behind it do one after the other, once nothing else
    /// goes on, or as they come to the front: a hand that moves a slider doesn't wait for what it can't see.
    fileprivate var dress: Dress? {
        didSet {
            guard let dress, dress != oldValue else { return }
            if let front { hosts[front]?.wear(dress) }
            if !left.isEmpty { tidySoon() }
        }
    }
    fileprivate var keeps = 4
    fileprivate var forgets: (AnyHashable) -> Bool = { _ in false }
    fileprivate var inMiddle: (AnyHashable) -> Bool = { _ in false }
    fileprivate var readies: @MainActor (AnyHashable) async -> Void = { _ in }
    /// The page that all is ready for, so that it can be made.
    private var ready: AnyHashable?
    /// Whether one page takes the place of another at once, for a picture.
    fileprivate var isStill = false
    /// Whether a page only fades, for whoever wants little to move.
    fileprivate var isCalm = false
    fileprivate var ahead: [AnyHashable] = []
    fileprivate var beside: AnyHashable?
    /// Where all of this began in the page around it, or in the window, when it was laid out last.
    private var edge = CGFloat.zero

    private var front: AnyHashable?
    private var hosts: [AnyHashable: PageHost] = [:]
    /// The pages by when they were left. The one that was left last stands at the end.
    private var left: [AnyHashable] = []
    /// When a page was made ahead last, in any of these.
    private static var madeAt = 0.0
    /// What waits until there is time for it.
    private var building: Timer?
    private var tidying: Timer?

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        NotificationCenter.default.addObserver(self, selector: #selector(letGo), name: Memory.isShort, object: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not from a file") }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // What lies outside of here is another's, however far a list in a page reaches: the bar above it above all.
        let point = superview.map { convert(point, from: $0) } ?? point
        guard !isHidden, bounds.contains(point), let front else { return nil }
        return hosts[front]?.target(at: point)
    }

    /// A key that a page behind this one listens to isn't for that page now.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        front.flatMap { hosts[$0] }?.performKeyEquivalent(with: event) ?? false
    }

    override func accessibilityChildren() -> [Any]? { front.flatMap { hosts[$0] }.map { [$0] } ?? [] }

    override func layout() {
        super.layout()
        var page = superview
        while let one = page, !(one is PageHost) { page = one.superview }
        let now = convert(NSPoint.zero, to: page).x
        if beside != nil, Shift.isOn { layer.map { Shift.glide($0, by: edge - now) } }
        edge = now
        if let front, let host = hosts[front] { place(host, as: front) }
        if hosts.contains(where: { $1.frame.size != room(of: $0).size }) { tidySoon() }
    }

    /// Where a page lies. One that stands in the middle is as wide as the screen, so that a long talk isn't laid out for every
    /// picture while the list beside it goes. Where its column has no room, it has to be laid out for what there is.
    private func room(of name: AnyHashable) -> NSRect {
        guard inMiddle(name), bounds.width >= Page.column, let width = (window?.screen ?? NSScreen.main)?.frame.width, width > bounds.width else { return bounds }
        return NSRect(x: (bounds.width - width).rounded() / 2, y: 0, width: width, height: bounds.height)
    }

    private func place(_ host: PageHost, as name: AnyHashable) {
        let room = room(of: name), before = host.frame.minX
        if host.frame != room {
            let isShifted = Shift.isOn && name == front && host.frame.width == room.width
            host.frame = room
            if isShifted { host.layer.map { Shift.glide($0, by: before - room.minX) } }
        }
        if host.place.margin != -room.minX { host.place.margin = -room.minX }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            building?.invalidate()
            tidying?.invalidate()
        } else {
            tidySoon(after: isEmpty ? 0.03 : 0.7)
        }
    }

    /// Whether the page in front isn't made yet, since all of this is behind another page.
    private var isEmpty: Bool { front.map { hosts[$0] == nil } ?? false }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        tidySoon()
    }

    // MARK: From one to another

    fileprivate func show(_ name: AnyHashable, from way: (AnyHashable?) -> CGSize) {
        guard name != front else { return }
        let before = front
        let way = way(before)
        front = name
        building?.invalidate()
        building = nil
        left.removeAll { $0 == name }
        if let before {
            left.append(before)
            leave(before)
        }
        // All of this is made ahead itself: its first page comes in a turn of its own, or as soon as the user does.
        if before == nil, !isStill, around?.isBehind == true {
            around?.whenInFront { [weak self] in self?.makeFirst() }
            return tidySoon(after: 0.03)
        }
        // The first page is there with the window. One that was kept, in the room it has now, is there at once.
        if before == nil || isStill || hosts[name].map({ $0.frame.size == room(of: name).size }) == true { return bring(name, from: way) }
        // Making one takes a moment. What was clicked shows first that it was, and then the page is made.
        let timer = Timer(timeInterval: 0.012, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let front = self.front else { return }
                self.building = nil
                self.bring(front, from: way)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        building = timer
    }

    private func makeFirst() {
        guard isEmpty, building == nil, let front else { return }
        bring(front, from: .zero)
        // Behind another page, the system lays nothing out.
        if isHiddenOrHasHiddenAncestor { hosts[front]?.layoutSubtreeIfNeeded() }
    }

    private func bring(_ name: AnyHashable, from way: CGSize) {
        let isFirst = hosts.isEmpty
        let host = hosts[name] ?? add(name, isFront: true)
        place(host, as: name)
        if let dress { host.wear(dress) }
        host.steps(toFront: true)
        if !isFirst, !isStill { host.layer.map { comes($0, from: way) } }
        tidySoon()
    }

    private func add(_ name: AnyHashable, isFront: Bool) -> PageHost {
        let place = PagePlace(model: model, around: around, isFront: isFront)
        place.dress = dress
        let host = PageHost(rootView: surround(place, make(name)))
        host.place = place
        if let dress { host.wear(dress) }
        self.place(host, as: name)
        hosts[name] = host
        addSubview(host)
        return host
    }

    private func leave(_ name: AnyHashable) {
        guard let host = hosts[name] else { return }
        host.steps(toFront: false)
        guard !isStill, let layer = host.layer else { return host.isHidden = true }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self, weak host] in
            guard let self, let host, self.front != name else { return }
            host.isHidden = true
            host.layer?.removeAnimation(forKey: PagesView.goes)
        }
        layer.removeAnimation(forKey: PagesView.comes)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = layer.presentation()?.opacity ?? 1
        fade.toValue = 0
        fade.duration = 0.13
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        fade.fillMode = .both
        fade.isRemovedOnCompletion = false
        layer.add(fade, forKey: PagesView.goes)
        CATransaction.commit()
    }

    private static let comes = "comes", goes = "goes"

    private func comes(_ layer: CALayer, from way: CGSize) {
        let seen = layer.animation(forKey: PagesView.goes) == nil ? 0 : layer.presentation()?.opacity ?? 0
        layer.removeAnimation(forKey: PagesView.goes)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = seen
        fade.toValue = 1
        fade.duration = 0.2
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        fade.fillMode = .backwards
        layer.add(fade, forKey: PagesView.comes)
        guard !isCalm else { return }
        layer.glide(from: way.width, "position.x")
        layer.glide(from: way.height)
    }

    // MARK: While nothing else goes on

    /// Lets go of what was left long ago, and makes what will be asked for next. It waits for a moment in which nobody
    /// does anything, and does one thing at a time.
    private func tidySoon(after seconds: Double = 0.7) {
        tidying?.invalidate()
        let timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.tidy() } }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .default)
        tidying = timer
    }

    /// Keeps only the page in front, since other apps need the memory more. The others are made anew when they are asked for.
    @objc private func letGo() {
        for name in left { hosts.removeValue(forKey: name)?.removeFromSuperview() }
        left = []
        ahead = []
    }

    private func tidy() {
        tidying = nil
        guard window != nil, building == nil else { return }
        guard Quiet.isNow, !inLiveResize else { return tidySoon(after: 0.4) }
        if let old = left.first(where: { forgets($0) || left.count > keeps }) {
            left.removeAll { $0 == old }
            hosts.removeValue(forKey: old)?.removeFromSuperview()
            return tidySoon(after: 0.2)
        }
        // One that isn't there yet, or that isn't as it would be made now.
        let new = isEmpty ? front : left.count < keeps ? ahead.first { $0 != front && hosts[$0] == nil } : nil
        guard !isStill, let next = new ?? left.last(where: isOld) else { return }
        if ready != next, new != nil || hosts[next]?.place.dress?.sky != dress?.sky {
            // What it shows is set first, a little at a time. Whoever wants to see it meanwhile doesn't wait for that.
            ready = next
            Task { [weak self, readies] in
                await readies(next)
                self?.tidySoon(after: 0.02)
            }
            return
        }
        // There are several of these, one in the other. Two pages in one turn would take twice as long.
        guard CACurrentMediaTime() - Self.madeAt > 0.1 else { return tidySoon(after: 0.1) }
        Self.madeAt = CACurrentMediaTime()
        ready = nil
        if next == front { return makeFirst() }
        prepare(next)
        tidySoon(after: 0.35)
    }

    /// Whether a page was made for another room than there is now, or for another look.
    private func isOld(_ name: AnyHashable) -> Bool {
        guard let host = hosts[name] else { return false }
        return host.frame.size != room(of: name).size || host.place.dress != dress
    }

    /// Lays a page out, and has it drawn, behind the one in front.
    private func prepare(_ name: AnyHashable) {
        let host = hosts[name] ?? add(name, isFront: false)
        if !left.contains(name) { left.insert(name, at: 0) }
        if let dress { host.wear(dress) }
        host.wake()
        place(host, as: name)
        host.alphaValue = 0
        host.isHidden = false
        // All of this may be behind another page itself, where the system lays nothing out.
        if isHiddenOrHasHiddenAncestor { host.layoutSubtreeIfNeeded() }
        // Its rows come a few at a time, so it gets a moment for all of them.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self, weak host] in
            guard let self, let host else { return }
            if front != name, isHiddenOrHasHiddenAncestor { host.layoutSubtreeIfNeeded() }
            host.alphaValue = 1
            guard self.front != name else { return }
            host.isHidden = true
            host.sleep()
        }
    }
}

/// Tells when the Mac runs short of memory. What is only kept to be quick goes then.
enum Memory {
    static let isShort = Notification.Name("ai.starfen.memory-is-short")
    private static var source: DispatchSourceMemoryPressure?

    static func watch() {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { NotificationCenter.default.post(name: isShort, object: nil) }
        source.activate()
        self.source = source
    }
}

/// Tells whether the user does something right now. What can wait, waits until they don't.
enum Quiet {
    static var isNow: Bool {
        guard let event = NSApp.currentEvent else { return true }
        return ProcessInfo.processInfo.systemUptime - event.timestamp > 0.5
    }
}
