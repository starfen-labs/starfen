import AppKit
import QuartzCore
import StarfenKit
import SwiftUI

/// Several pieces of work side by side, each with all of its talk. The columns go on and on to the right.
struct ColumnsPage: View {
    @Held({ $0.board.goal }) private var goal: WorkBoard.Goal?
    @Environment(\.pagePlace) private var around
    @Environment(AppModel.self) private var model

    var body: some View {
        // Also behind another page: what was held here for a moment isn't to be seen when this one comes again.
        let columns = model.board.shown
        // What stood there can be gone: deleted, or closed in the app where it ran.
        ColumnsStand(columns: columns, goal: goal, awaited: model.board.awaited, dress: around.worn)
            .onChange(of: columns, initial: true) { if model.workView == .beside { model.board.settle() } }
    }
}

private struct SnugKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Whether a talk stands in a column, where it has little room at its sides.
    var isSnug: Bool {
        get { self[SnugKey.self] }
        set { self[SnugKey.self] = newValue }
    }
}

// MARK: One of them

/// A piece of work in a column of its own: its head, and under that its talk.
private struct Column: View {
    let id: String

    var body: some View {
        KeptOutline(id: id) { ColumnSheet(work: $0) }
    }
}

private struct ColumnSheet: View {
    let work: Work
    @Environment(AppModel.self) private var model
    @Held private var isChosen: Bool
    @Held private var isUnseen: Bool
    @Environment(\.theme) private var theme

    init(work: Work) {
        self.work = work
        let id = work.id
        _isChosen = Held { $0.currentOutline?.id == id }
        _isUnseen = Held { $0.unseen.contains(id) }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous), tint = work.tint(isUnseen: isUnseen)
        VStack(spacing: 0) {
            ColumnHead(work: work, tint: tint)
            KeptWork(id: work.id) { WorkChat(work: $0) }.environment(\.isSnug, true)
        }
        .clipShape(shape)
        .glass(.sheet, radius: 20)
        .overlay {
            shape.strokeBorder(tint?.color ?? Brand.violet, lineWidth: tint != nil && isChosen ? 2 : 1.5)
                .opacity(tint != nil ? 0.62 : isChosen ? 0.55 : 0)
                .animation(Motion.quick, value: [isChosen, tint != nil])
                .allowsHitTesting(false)
        }
        .behindIsland(of: work, isColumn: true)
        .reads(work, in: model)
    }
}

/// Who, what and where, and how it's going. It can be dragged, and a double click shows it alone.
private struct ColumnHead: View {
    let work: Work
    let tint: Light?
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @Held({ $0.board.standing.works.count > 1 }) private var hasOthers: Bool
    @Held({ $0.board.drag != nil }) private var isDragging: Bool
    @Held private var isNamed: Bool
    @State private var isOver = false

    init(work: Work, tint: Light?) {
        (self.work, self.tint) = (work, tint)
        let here = Renaming(work: work.id, place: .lane)
        _isNamed = Held { $0.renaming == here }
    }

    var body: some View {
        let showsClose = isOver && hasOthers && !isDragging
        HStack(spacing: 10) {
            Group {
                if isNamed {
                    name.transition(.uncovers)
                } else {
                    Button {
                        if !model.board.wasDragged, NSApp.currentEvent?.clickCount == 2 { model.board.turn(to: .one) }
                    } label: { name }
                        .buttonStyle(PressStyle(scale: 1) { model.board.press(.work(work.id), inList: false) })
                        .help("Drag it to another place. Double-click to see it alone.")
                        .transition(.identity)
                }
            }
            IslandRoom(work: work, gap: 10)
            // One sign at a time: how it goes, and under the pointer what closes it. What is done needs none, its light says so.
            ZStack {
                if !work.state.isDone || work.wentWrong { WorkMark(work: work).opacity(showsClose ? 0 : 1).transition(.opacity) }
                Button { model.board.close(work.id) } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(theme.text2)
                        .frame(width: 24, height: 24).background(Circle().fill(theme.ink.opacity(0.09))).contentShape(Circle())
                }
                .buttonStyle(PressStyle(scale: 0.88))
                .help("Close this column. The work goes on, and stays in the list.")
                .accessibilityLabel("Close the column of \(work.title)")
                .opacity(showsClose ? 1 : 0).scaleEffect(showsClose ? 1 : 0.8).allowsHitTesting(showsClose)
            }
            .frame(width: 24, height: 24)
        }
        .padding(.init(top: 9, leading: 13, bottom: 9, trailing: 10))
        .hovers($isOver)
        .background((tint?.color ?? .clear).opacity(0.26).animation(Motion.glide, value: tint))
        .overlay(alignment: .bottom) { theme.edge.frame(height: 1) }
        .contextMenu { WorkMenu(work: work, place: .lane) }
        .animation(Motion.hover, value: showsClose)
        .animation(Motion.quick, value: work.state.isDone)
    }

    private var name: some View {
        HStack(spacing: 10) {
            AgentIcon(agent: work.agent, name: model.agentName(for: work))
            VStack(alignment: .leading, spacing: 1) {
                WorkTitle(work: work, place: .lane, size: 13.5)
                HStack(spacing: 4) {
                    if let there = work.elsewhere { AppSign(there: there, size: 9.5).foregroundStyle(theme.text3) }
                    PathText(work.folder, size: 11.5)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

// MARK: Where they stand

private struct ColumnsStand: NSViewRepresentable {
    let columns: WorkColumns
    let goal: WorkBoard.Goal?
    let awaited: String?
    let dress: Dress?
    @Environment(AppModel.self) private var model
    @Environment(\.chrome) private var chrome
    @Environment(\.isPicture) private var isPicture
    @Environment(\.pagePlace) private var around
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> ColumnsView { ColumnsView() }

    func updateNSView(_ view: ColumnsView, context: Context) {
        let (model, chrome, isPicture) = (model, chrome, isPicture)
        view.make = { id, place in AnyView(Surrounded(place: place, model: model, chrome: chrome, isPicture: isPicture, content: AnyView(Column(id: id)))) }
        (view.model, view.around, view.isStill, view.isCalm) = (model, around, isPicture, reduceMotion)
        view.dress = dress
        view.show(columns, goal: goal, awaited: awaited)
        model.board.stage = view
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: ColumnsView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 780, height: 600))
    }
}

/// Holds the columns, each a page of its own that is laid out by itself. Those out of sight sleep. The place of each changes
/// at once, and its layer glides there: nothing is laid out for the sizes on the way.
final class ColumnsView: NSView, LaysItselfOut {
    /// The room between the columns and the edges of the page.
    private static let edges = NSEdgeInsets(top: 4, left: 14, bottom: 14, right: 14)
    /// How far they are seen above the page. A shadow would be cut off there otherwise.
    private static let above: CGFloat = 16
    /// How many are kept. Those that were in sight long ago are made anew.
    private static let most = 9

    fileprivate var make: (String, PagePlace) -> AnyView = { _, _ in AnyView(EmptyView()) }
    fileprivate weak var model: AppModel?
    fileprivate weak var around: PagePlace?
    fileprivate var isStill = false
    fileprivate var isCalm = false
    fileprivate var dress: Dress? {
        didSet {
            guard let dress, dress != oldValue else { return }
            for host in hosts.values where host.place.isFront { host.wear(dress) }
            stands.values.forEach { $0.wear(dress) }
            mark.wear()
            raised.wear(dress)
            makeSoon(after: 0.7)
        }
    }

    private final class Ground: NSView {
        override var isFlipped: Bool { true }
    }

    /// Takes each event as it is handed one. By itself it would wait for them where they never come: see `swipe`.
    private final class Rail: NSScrollView {
        override class var isCompatibleWithResponsiveScrolling: Bool { false }
    }

    private let scroll = Rail(), ground = Ground(), mark = SpotLight(), raised = RaisedSheet()
    private var columns = WorkColumns()
    private var goal: WorkBoard.Goal?
    private var places: [String: CGRect] = [:]
    private var hosts: [String: PageHost] = [:]
    /// What is seen of a column until it is made.
    private var stands: [String: PlainSheet] = [:]
    /// The room that all was laid out for last.
    private var laidOutFor = CGSize.zero
    /// Until when what lies on the way to somewhere is in sight.
    private var travels: (to: Double, from: CGFloat)?
    private var making: Timer?
    private var presses: Any?
    /// Whether the fingers that are on the trackpad move the columns. Nil until they tell where they go.
    private var isSwiped: Bool?
    /// The column that was pressed, until the button is let go of.
    private var pressed: String?
    /// What is held over the page. Its column is empty until it is dropped.
    private var awaited: String?
    /// The column that the hand carries, how far from its left edge it is held, and where the hand is on the page.
    private var carried: (work: String, grip: CGFloat, x: CGFloat)?

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        scroll.drawsBackground = false
        (scroll.hasHorizontalScroller, scroll.hasVerticalScroller) = (false, false)
        (scroll.horizontalScrollElasticity, scroll.verticalScrollElasticity) = (.allowed, .none)
        scroll.automaticallyAdjustsContentInsets = false
        scroll.documentView = ground
        ground.wantsLayer = true
        addSubview(scroll)
        ground.addSubview(mark)
        ground.addSubview(raised)
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        NotificationCenter.default.addObserver(self, selector: #selector(letGo), name: Memory.isShort, object: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not from a file") }

    // MARK: Who gets the clicks and the keys

    override func hitTest(_ point: NSPoint) -> NSView? {
        let point = superview.map { convert(point, from: $0) } ?? point
        guard !isHidden, bounds.contains(point) else { return nil }
        let at = convert(point, to: ground)
        guard let work = places.first(where: { $0.value.contains(at) })?.key, let host = hosts[work], !host.isHidden else { return scroll }
        return host.target(at: at) ?? scroll
    }

    /// A key is for the one that is looked at.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        (model?.currentOutline?.id).flatMap { hosts[$0] }?.performKeyEquivalent(with: event) ?? false
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let presses { NSEvent.removeMonitor(presses) }
        presses = window == nil ? nil : NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .leftMouseUp, .scrollWheel]) { [weak self] event in
            guard event.type == .scrollWheel else {
                self?.press(event)
                return event
            }
            return event.window === self?.window && self?.swipe(event, at: event.locationInWindow) == true ? nil : event
        }
        if window == nil { making?.invalidate() } else { makeSoon() }
    }

    /// Two fingers that go sideways move the columns, wherever over them they are. Long lines that can be read sideways come
    /// first. Which it is counts until the fingers are off, and for as long as it rolls on.
    func swipe(_ event: NSEvent, at point: NSPoint) -> Bool {
        if event.phase.isDisjoint(with: [.changed, .ended, .cancelled]), event.momentumPhase.isEmpty { isSwiped = nil }
        if isSwiped == nil {
            let x = abs(event.scrollingDeltaX), y = abs(event.scrollingDeltaY)
            guard x + y > 0 else { return false }
            isSwiped = x > y && most > 1 && !isHiddenOrHasHiddenAncestor && bounds.contains(convert(point, from: nil)) && !isWide(at: point)
        }
        guard isSwiped == true else { return false }
        scroll.scrollWheel(with: event)
        return true
    }

    /// Whether something at a point of the window goes on sideways itself.
    private func isWide(at point: NSPoint) -> Bool {
        guard let content = window?.contentView, let hit = content.hitTest(content.superview?.convert(point, from: nil) ?? point) else { return true }
        // Above the columns lies something else, such as a panel.
        guard hit.isDescendant(of: self) else { return true }
        var next = hit.enclosingScrollView
        while let one = next, one !== scroll {
            if let inside = one.documentView, inside.frame.width > one.contentView.bounds.width + 1 { return true }
            next = one.superview?.enclosingScrollView
        }
        return false
    }

    /// Whoever presses anything in a column looks at that one from then on.
    private func press(_ event: NSEvent) {
        if event.type == .leftMouseUp { return AfterEvent.run { [weak self] in self?.comesWhole() } }
        guard event.window === window, !isHiddenOrHasHiddenAncestor, let content = window?.contentView else { return }
        guard let hit = content.hitTest(content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow) else { return }
        guard let work = hosts.first(where: { hit === $1 || hit.isDescendant(of: $1) })?.key else { return }
        AfterEvent.run { [weak self] in
            guard let self, let board = model?.board, places[work] != nil else { return }
            pressed = work
            board.choose(work, takesKeys: !hasKeys(work))
            // Whoever selects words has let go already.
            if NSEvent.pressedMouseButtons & 1 == 0 { comesWhole() }
        }
    }

    /// One that was pressed where it is cut off comes into sight, once the hand is off it.
    private func comesWhole() {
        guard let work = pressed else { return }
        pressed = nil
        if model?.board.drag == nil { model?.board.reveal(work) }
    }

    private func hasKeys(_ work: String) -> Bool {
        guard let host = hosts[work], let has = window?.firstResponder as? NSView else { return false }
        return has.isDescendant(of: host)
    }

    // MARK: Their places

    private var room: CGSize { Self.room(of: bounds).size }
    /// How far the columns were moved.
    fileprivate var start: CGFloat { clip.bounds.minX }

    /// Where they stand on a page.
    fileprivate static func room(of page: CGRect) -> CGRect {
        CGRect(x: page.minX + edges.left, y: page.minY + edges.top, width: max(1, page.width - edges.left - edges.right), height: max(1, page.height - edges.top - edges.bottom))
    }
    private var clip: NSClipView { scroll.contentView }
    private var most: CGFloat { max(0, columns.length(in: room.width) - room.width) }

    fileprivate func show(_ columns: WorkColumns, goal: WorkBoard.Goal?, awaited: String?) {
        let isNew = goal != self.goal, isOther = awaited != self.awaited
        (self.goal, self.awaited) = (goal, awaited)
        if columns != self.columns {
            self.columns = columns
            if laidOutFor != .zero { settle(isChange: true, to: isNew ? goal?.work : nil) }
        } else if isNew, let goal {
            go(to: goal.work)
        }
        guard isOther, laidOutFor != .zero else { return }
        light()
        see()
    }

    /// The empty column lights up.
    private func light() { mark.go(to: awaited.flatMap { places[$0] }, softly: !isStill) }

    override func layout() {
        super.layout()
        guard bounds.size != laidOutFor, bounds.width > 60 else { return }
        let isFirst = laidOutFor == .zero
        settle(isChange: false, to: isFirst ? model?.currentOutline?.id : nil)
    }

    /// Puts all where they belong now. What was there before glides there from where it was seen.
    private func settle(isChange: Bool, to goal: String?) {
        let isFirst = laidOutFor == .zero, was = places, before = clip.bounds.minX, oldRoom = laidOutFor
        laidOutFor = bounds.size
        let room = room, width = columns.length(in: room.width) + Self.edges.left + Self.edges.right
        places = columns.places(in: room).mapValues { $0.offsetBy(dx: Self.edges.left, dy: Self.edges.top + Self.above) }
        scroll.frame = NSRect(x: 0, y: -Self.above, width: bounds.width, height: bounds.height + Self.above)
        ground.frame = NSRect(x: 0, y: 0, width: max(width, bounds.width), height: bounds.height + Self.above)
        // The place that was seen first stays first where the room changed, and whatever is asked for is there whole.
        var x = min(max(0, before), most)
        if !isChange, !isFirst, oldRoom.width != bounds.width, let first = model?.currentOutline?.id { x = columns.way(to: first, from: x, in: room.width) }
        if let goal { x = columns.way(to: goal, from: x, in: room.width) }
        if x != before { clip.setBoundsOrigin(NSPoint(x: x, y: 0)) }
        let glides = !isStill && !isFirst && (isChange || Shift.isOn)
        if isChange, glides { Shift.begin() }
        for (work, host) in hosts {
            guard let place = places[work] else { goes(host, of: work); continue }
            // The one in the hand is where the hand is, wherever its place is now.
            if work == carried?.work { host.setFrameSize(place.size) } else { move(host, to: place, from: was[work], by: glides ? x - before : nil) }
        }
        follow()
        for (work, sheet) in stands {
            guard let place = places[work] else { stands.removeValue(forKey: work)?.removeFromSuperview(); continue }
            move(sheet, to: place, from: was[work], by: glides ? x - before : nil)
        }
        if glides, x != before {
            // The light that goes out where something was dropped goes along with the page.
            mark.layer.map { Shift.glide($0, by: x - before) }
            travel(from: before)
        }
        light()
        model?.board.note(hasMore: most > 1)
        see()
    }

    /// `way` is how far all has moved with the page meanwhile. Nil if nothing is to glide.
    private func move(_ view: NSView, to place: CGRect, from old: CGRect?, by way: CGFloat?) {
        let was = old ?? place
        view.frame = place
        guard let way, let layer = view.layer else { return }
        Shift.glide(layer, by: was.minX - place.minX + way)
    }

    /// Glides to a column that isn't whole in sight, no further than needed.
    private func go(to work: String) {
        guard laidOutFor != .zero else { return }
        let before = clip.bounds.minX, x = columns.way(to: work, from: before, in: room.width)
        guard abs(x - before) > 0.5 else { return }
        clip.setBoundsOrigin(NSPoint(x: x, y: 0))
        if !isStill, !isCalm { ground.layer?.glide(from: x - before, "position.x", lasting: 0.52, bounce: 0) }
        travel(from: before)
        see()
    }

    private func travel(from x: CGFloat) {
        travels = (CACurrentMediaTime() + 0.6, x)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.62) { [weak self] in
            guard let self, let travels, CACurrentMediaTime() >= travels.to else { return }
            self.travels = nil
            see()
        }
    }

    // MARK: Those in sight

    /// What of the ground is seen, with all that lies on the way there.
    private var sight: CGRect {
        let now = clip.bounds
        guard let travels else { return now }
        return now.union(now.offsetBy(dx: travels.from - now.minX, dy: 0))
    }

    @objc private func scrolled() { if laidOutFor != .zero { see() } }

    func isInSight(_ work: String) -> Bool { places[work].map { $0.insetBy(dx: 12, dy: 0).intersects(sight) } ?? false }

    /// Wakes those that came into sight, and has the others sleep.
    private func see() {
        var isMissing = false
        for work in columns.works {
            let isSeen = isInSight(work) || work == carried?.work
            if let host = hosts[work] {
                if isSeen, let dress, !host.place.isFront { host.wear(dress) }
                host.steps(toFront: isSeen)
                if !isSeen { host.isHidden = true }
            } else if isSeen, work != awaited {
                isMissing = true
                stand(work)
            }
        }
        if isMissing { if isStill { while makeNext(inSight: true) {} } else { makeSoon() } } else { makeSoon(after: 0.7) }
        tellMap()
    }

    /// Tells the small picture of all columns which of them are in sight.
    func tellMap() {
        let count = columns.works.count, room = room.width
        model?.board.map?.see(from: clip.bounds.minX, in: room, of: count, step: WorkColumns.width(of: count, in: room) + WorkColumns.gap)
    }

    private func stand(_ work: String) {
        guard stands[work] == nil, let place = places[work], !isStill else { return }
        let sheet = PlainSheet(frame: place)
        if let dress { sheet.wear(dress) }
        ground.addSubview(sheet, positioned: .below, relativeTo: mark)
        stands[work] = sheet
        sheet.layer?.comes(for: 0.16)
    }

    // MARK: Made one at a time

    private func makeSoon(after seconds: Double = 0.012) {
        making?.invalidate()
        let timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.window != nil, self.laidOutFor != .zero else { return }
                self.making = nil
                if self.makeNext(inSight: true) { return self.makeSoon() }
                // Those out of sight are made while nobody does anything, so that a swipe finds them there.
                guard Quiet.isNow, !self.inLiveResize else { return self.makeSoon(after: 0.4) }
                if self.around?.isBehind != true, self.makeNext(inSight: false) || self.dressNext() { self.makeSoon(after: 0.35) }
            }
        }
        RunLoop.main.add(timer, forMode: seconds < 0.1 ? .common : .default)
        making = timer
    }

    /// Makes one column that isn't there yet. The one that is looked at comes first, and of the others the nearest.
    private func makeNext(inSight isSeen: Bool) -> Bool {
        let missing = columns.works.filter { hosts[$0] == nil && $0 != awaited && isInSight($0) == isSeen }
        let middle = clip.bounds.midX, open = model?.currentOutline?.id
        guard isSeen || hosts.count < Self.most else { return false }
        guard let next = missing.first(where: { $0 == open }) ?? missing.min(by: { abs(places[$0]!.midX - middle) < abs(places[$1]!.midX - middle) }) else { return false }
        let place = PagePlace(model: model, around: around, isFront: isSeen), host = PageHost(rootView: make(next, place))
        host.place = place
        if let dress { host.wear(dress) }
        host.frame = places[next]!
        hosts[next] = host
        ground.addSubview(host, positioned: .below, relativeTo: mark)
        if hosts.count > Self.most, let old = hosts.first(where: { !$1.place.isFront && $0 != open }) {
            old.value.removeFromSuperview()
            hosts[old.key] = nil
        }
        if isSeen {
            if !isStill { host.layer?.comes(for: 0.2) }
            stands.removeValue(forKey: next)?.leaves(for: 0.2)
        } else {
            // It is laid out, and drawn, before it is asked for. Then it sleeps.
            host.alphaValue = 0
            host.layoutSubtreeIfNeeded()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak host] in
                guard let host, !host.place.isFront else { return }
                host.isHidden = true
                host.sleep()
            }
        }
        return true
    }

    /// Those out of sight get what the window wears one after the other.
    private func dressNext() -> Bool {
        guard let dress, let old = hosts.values.first(where: { $0.place.worn != dress }) else { return false }
        old.wear(dress)
        return true
    }

    /// A column that was closed goes out where it stood.
    private func goes(_ host: PageHost, of work: String) {
        hosts[work] = nil
        host.steps(toFront: false)
        guard !isStill, !host.isHidden, let layer = host.layer else { return host.removeFromSuperview() }
        CATransaction.begin()
        CATransaction.setCompletionBlock { host.removeFromSuperview() }
        layer.goes(for: 0.18)
        CATransaction.commit()
    }

    /// Other apps need the memory more.
    @objc private func letGo() {
        for (work, host) in hosts where !host.place.isFront {
            host.removeFromSuperview()
            hosts[work] = nil
        }
    }

    /// Where it stands, for a probe.
    var told: String {
        "at \(Int(clip.bounds.minX)) of \(Int(most)) · in sight \(columns.works.filter(isInSight).count) of \(columns.works.count) · made \(hosts.count), awake \(hosts.values.filter { !$0.isAsleep }.count) · to be made \(stands.count)"
    }

    // MARK: While something is dragged over them

    /// The place that is under a point of the window, once there is room for what is held there.
    func spot(at point: NSPoint, holding work: String, among columns: WorkColumns) -> Int {
        columns.spot(at: ground.convert(point, from: nil).x - Self.edges.left, holding: work, in: room.width)
    }

    /// Where the head of a column is in the window, as soon as all of it is in sight.
    func head(of work: String) -> NSRect? {
        guard let place = places[work] else { return nil }
        let x = columns.way(to: work, from: clip.bounds.minX, in: room.width)
        return convert(NSRect(x: place.minX - x, y: Self.edges.top + 3, width: min(place.width, Sidebar.width - 16), height: 46), to: nil)
    }

    /// The hand has a column by its head. From now on it lies over all others, and goes along.
    func lift(_ work: String, at point: NSPoint) {
        guard let place = places[work], let host = hosts[work] else { return }
        carried = (work, ground.convert(point, from: nil).x - place.minX, convert(point, from: nil).x)
        raised.layer?.zPosition = 2
        host.layer?.zPosition = 3
        raised.lies(at: place, isThere: true)
    }

    func carry(to point: NSPoint) {
        carried?.x = convert(point, from: nil).x
        follow()
    }

    /// The carried column is where the hand is, no further than the first place and the last.
    private func follow() {
        guard let carried, let place = places[carried.work], let host = hosts[carried.work] else { return }
        let most = columns.length(in: room.width) - place.width
        host.setFrameOrigin(NSPoint(x: Self.edges.left + min(max(0, clip.bounds.minX + carried.x - carried.grip - Self.edges.left), most), y: place.minY))
        raised.frame = host.frame
    }

    /// The place that it would get where the hand has it.
    func place(of work: String) -> Int? {
        guard let host = hosts[work], work == carried?.work else { return nil }
        return columns.place(of: work, carriedTo: host.frame.minX - Self.edges.left, in: room.width)
    }

    /// The hand let go of it: it glides to its place, and lies among the others again.
    func putDown() {
        guard let carried else { return }
        self.carried = nil
        guard let place = places[carried.work], let host = hosts[carried.work] else { return raised.lies(at: raised.frame, isThere: false) }
        let way = host.frame.minX - place.minX
        host.frame = place
        raised.lies(at: place, isThere: false)
        for view in [host, raised] { view.layer.map { Shift.glide($0, by: way) } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self, weak host] in if self?.carried?.work != carried.work { host?.layer?.zPosition = 0 } }
    }

    /// Goes on to the side while something is held near an edge. Whether there was more on that side.
    func scrolls(at point: NSPoint) -> Bool {
        let at = convert(point, from: nil), x = clip.bounds.minX
        let way: CGFloat = at.x > bounds.maxX - 70 ? 9 : at.x < 50 ? -9 : 0, next = min(max(0, x + way), most)
        guard way != 0, abs(next - x) > 0.5 else { return false }
        clip.setBoundsOrigin(NSPoint(x: next, y: 0))
        return true
    }
}

extension CALayer {
    fileprivate func comes(for seconds: Double) {
        let fade = CABasicAnimation(keyPath: "opacity")
        (fade.fromValue, fade.toValue, fade.duration) = (0, 1, seconds)
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        fade.fillMode = .backwards
        add(fade, forKey: "comes")
    }

    fileprivate func goes(for seconds: Double) {
        let fade = CABasicAnimation(keyPath: "opacity")
        (fade.fromValue, fade.toValue, fade.duration) = (presentation()?.opacity ?? 1, 0, seconds)
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        fade.fillMode = .both
        fade.isRemovedOnCompletion = false
        add(fade, forKey: "goes")
    }
}

/// A plain sheet, where a column is in a moment.
private final class PlainSheet: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 20
        layer?.cornerCurve = .continuous
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not from a file") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func wear(_ dress: Dress) { layer?.backgroundColor = NSColor(dress.glass.fill(.sheet)).cgColor }

    func leaves(for seconds: Double) {
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in self?.removeFromSuperview() }
        layer?.goes(for: seconds)
        CATransaction.commit()
    }
}

/// Lies under the column that is carried: nothing of the others that it goes over shows through, and it casts a shadow on them.
private final class RaisedSheet: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        alphaValue = 0
        layer?.cornerRadius = 20
        layer?.cornerCurve = .continuous
        layer?.shadowRadius = 22
        layer?.shadowOffset = CGSize(width: 0, height: 10)
        layer?.shadowOpacity = 1
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not from a file") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func wear(_ dress: Dress) {
        layer?.backgroundColor = NSColor(dress.theme.raised).cgColor
        layer?.shadowColor = NSColor(dress.theme.shadow.opacity(1.9)).cgColor
    }

    func lies(at place: CGRect, isThere: Bool) {
        frame = place
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: 20, cornerHeight: 20, transform: nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = isThere ? 0.15 : 0.3
            animator().alphaValue = isThere ? 1 : 0
        }
    }
}

/// The light at the place that something dragged would get.
private final class SpotLight: NSView {
    private var isThere = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        alphaValue = 0
        layer?.cornerRadius = 20
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 2
        layer?.zPosition = 1
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not from a file") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func wear() {
        layer?.backgroundColor = NSColor(Brand.violet.opacity(0.16)).cgColor
        layer?.borderColor = NSColor(Brand.violet.opacity(0.7)).cgColor
    }

    func go(to place: CGRect?, softly: Bool) {
        if let place, place != frame {
            let was = frame, glides = isThere && softly
            frame = place
            if glides, let layer { Shift.grow(layer, from: was) }
        }
        guard isThere != (place != nil) else { return }
        isThere = place != nil
        NSAnimationContext.runAnimationGroup { context in
            context.duration = softly ? 0.2 : 0
            animator().alphaValue = isThere ? 1 : 0
        }
    }
}

// MARK: From one alone to its column, and back

/// Lies under the pages. When one piece of work alone becomes a column, or the other way round, the sheet that it lies on goes
/// along with it, while the words over it give way to each other.
struct TurnSheet: NSViewRepresentable {
    @Environment(AppModel.self) private var model
    @Environment(\.isPicture) private var isPicture
    @Environment(\.pagePlace) private var around
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> TurnView { TurnView() }

    func updateNSView(_ view: TurnView, context: Context) {
        let turning = model.board.turning
        guard let turning, turning != view.turning else { return }
        view.turning = turning
        guard !isPicture, !reduceMotion, let dress = around.worn else { return }
        view.go(with: turning.work, toColumn: turning.toColumn, among: turning.among, from: model.board.stage, in: dress)
    }
}

final class TurnView: NSView {
    fileprivate var turning: WorkBoard.Turning?
    private let sheet = PlainSheet(frame: .zero)

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        sheet.layer?.opacity = 0
        sheet.layer?.borderWidth = 1.5
        sheet.layer?.borderColor = NSColor(Brand.violet.opacity(0.55)).cgColor
        addSubview(sheet)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not from a file") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    fileprivate func go(with work: String, toColumn: Bool, among columns: WorkColumns, from stage: ColumnsView?, in dress: Dress) {
        let whole = CGRect(origin: .zero, size: bounds.size), page = ColumnsView.room(of: whole)
        let from = stage?.start ?? 0, x = toColumn ? columns.way(to: work, from: from, in: page.width) : from
        guard whole.width > 60, let place = columns.places(in: page.size)[work], let layer = sheet.layer else { return }
        let column = place.offsetBy(dx: page.minX - x, dy: page.minY)
        sheet.wear(dress)
        layer.removeAllAnimations()
        sheet.frame = toColumn ? column : page
        Shift.grow(layer, from: toColumn ? page : column)
        // It is there while neither page is: it goes once the column lies over it, or the words are read without it.
        let light = CAKeyframeAnimation(keyPath: "opacity")
        (light.values, light.keyTimes) = toColumn ? ([0, 0.6, 0.6, 0], [0, 0.42, 0.66, 1]) : ([1, 1, 0], [0, 0.2, 1])
        (light.duration, light.fillMode) = (toColumn ? 0.52 : 0.4, .backwards)
        layer.add(light, forKey: "light")
    }
}

// MARK: All of them, small

/// All columns, small, in the light of how their work is going. A frame lies around those in sight. It is there once there
/// are more of them than fit.
struct ColumnsMap: View {
    /// How wide it may be.
    let room: CGFloat
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    static let ends: CGFloat = 14
    static func cell(for count: Int, in room: CGFloat) -> CGFloat { min(18, max(3, (room - ends) / CGFloat(max(1, count)))) }

    var body: some View {
        let works = model.board.shown.works, cell = Self.cell(for: works.count, in: room), unseen = model.unseen
        let lights = works.map { id in model.world.outline(id).flatMap { $0.state.isWorking ? .green : $0.tint(isUnseen: unseen.contains(id)) } }
        MapStand(works: works, lights: lights, cell: cell)
            .frame(width: cell * CGFloat(works.count) + Self.ends, height: 34)
            .glass(.control, radius: 17, shadow: false)
            .help("All columns. The frame is what you see.")
            .accessibilityLabel("\(works.count) columns")
    }
}

private struct MapStand: NSViewRepresentable {
    let works: [String]
    let lights: [Light?]
    let cell: CGFloat
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @Environment(\.isPicture) private var isPicture

    func makeNSView(context: Context) -> MapView { MapView() }

    func updateNSView(_ view: MapView, context: Context) {
        let board = model.board, works = works
        view.choose = { place in works[safe: place].map(board.reveal) }
        view.show(lights, cell: cell, theme: theme, softly: !isPicture)
        board.map = view
        board.stage?.tellMap()
    }
}

final class MapView: NSView {
    fileprivate var choose: (Int) -> Void = { _ in }
    private var cells: [CALayer] = []
    private let sight = CALayer()
    private var cell: CGFloat = 18

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        (sight.cornerRadius, sight.cornerCurve, sight.borderWidth) = (7, .continuous, 1.5)
        layer?.addSublayer(sight)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not from a file") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) { choose(Int((convert(event.locationInWindow, from: nil).x - ColumnsMap.ends / 2) / cell)) }

    fileprivate func show(_ lights: [Light?], cell: CGFloat, theme: Theme, softly: Bool) {
        self.cell = cell
        CATransaction.begin()
        CATransaction.setAnimationDuration(softly ? 0.3 : 0)
        while cells.count > lights.count { cells.removeLast().removeFromSuperlayer() }
        let air = min(4, cell * 0.38)
        for (place, light) in lights.enumerated() {
            let isNew = cells.count <= place
            if isNew {
                let one = CALayer()
                one.cornerCurve = .continuous
                layer?.insertSublayer(one, below: sight)
                cells.append(one)
                CATransaction.setDisableActions(true)
            }
            let one = cells[place]
            one.frame = CGRect(x: ColumnsMap.ends / 2 + CGFloat(place) * cell + air / 2, y: 8, width: cell - air, height: 18)
            one.cornerRadius = min(3, (cell - air) / 2)
            one.backgroundColor = NSColor(light.map { $0.color.opacity($0 == .green ? 0.62 : 0.95) } ?? theme.ink.opacity(0.22)).cgColor
            if isNew { CATransaction.setDisableActions(false) }
        }
        sight.borderColor = NSColor(theme.text(.violet).opacity(0.78)).cgColor
        CATransaction.commit()
    }

    /// Where the page is right now. It is told that for each picture of a swipe, so nothing here waits or glides by itself.
    func see(from x: CGFloat, in room: CGFloat, of count: Int, step: CGFloat) {
        guard step > 0, count > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let from = min(max(0, x / step), CGFloat(count)), wide = min(CGFloat(count) - from, (room + WorkColumns.gap) / step)
        sight.frame = CGRect(x: ColumnsMap.ends / 2 + from * cell, y: 5, width: max(cell * 0.8, wide * cell), height: 24)
        CATransaction.commit()
    }
}
