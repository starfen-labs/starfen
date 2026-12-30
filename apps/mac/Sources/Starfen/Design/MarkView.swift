import AppKit
import StarfenKit

/// A part of a text that is set, as a view: words, code, a table, or a rule.
private protocol MarkPiece: NSView {
    /// Shows what is given in this look, if it is of the kind that this view is for.
    func take(_ kind: MarkPart.Kind, _ look: MarkLook) -> Bool
    /// How large it is with so much room for it.
    func size(in width: CGFloat) -> CGSize
    /// Whether it goes on to the edge, however little is in it.
    var fills: Bool { get }
}

/// A text of an agent, set by the system's own text engine. One view has all of an answer: its words can be
/// selected across paragraphs, and while more of it is written only what is new is set.
final class MarkView: NSView, LaysItselfOut {
    private(set) var look = MarkLook()
    private var parts: [MarkPart] = []
    private var pieces: [any MarkPiece] = []
    private var bars: [NSView] = []
    /// How large it is with some room, as it was worked out already.
    private var known: [CGFloat: CGSize] = [:]
    /// The room that its parts were set for last. Nil if they have to be set again.
    private var setFor: CGSize?
    /// Sets what it shows, while more is added to that.
    private var writer: MarkWriter?
    /// Whoever sees to what is in sight, if it moves in something.
    private weak var sight: InSight?

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = false
        postsFrameChangedNotifications = false
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not from a file") }

    /// What is under it gets the clicks beside its words.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        sight?.leave(self)
        sight = window == nil ? nil : outerScrollView.map(InSight.of)
        sight?.add(self)
    }

    /// Shows a text that more is being added to.
    func write(_ text: String, look: MarkLook) {
        let writer = writer?.look == look ? writer! : MarkWriter(look)
        self.writer = writer
        guard let (parts, same) = writer.take(text) else { return }
        put(parts, look: look, same: same)
    }

    func show(_ new: [MarkPart], look: MarkLook) {
        writer = nil
        guard new != parts || look != self.look else { return }
        put(new, look: look, same: MarkReach())
    }

    /// Shows these parts. As far as `same` goes, they are here already.
    private func put(_ new: [MarkPart], look: MarkLook, same: MarkReach) {
        let isOther = look != self.look
        self.look = look
        for (index, part) in new.enumerated().dropFirst(same.parts) {
            if pieces.indices.contains(index) {
                if index == same.parts, same.letters > 0, let view = pieces[index] as? WordsView, case .words(let text) = part.kind {
                    view.show(text, from: same.letters)
                    continue
                }
                if !isOther, parts[index].kind == part.kind { continue }
                if pieces[index].take(part.kind, look) { continue }
                pieces[index].removeFromSuperview()
                pieces[index] = piece(for: part.kind)
            } else {
                pieces.append(piece(for: part.kind))
            }
        }
        while pieces.count > new.count { pieces.removeLast().removeFromSuperview() }
        parts = new
        known = [:]
        setFor = nil
        needsLayout = true
        invalidateIntrinsicContentSize()
    }

    private func piece(for kind: MarkPart.Kind) -> any MarkPiece {
        let piece: any MarkPiece = switch kind {
        case .words: WordsView.make()
        case .code: CodeBox()
        case .table: GridBox()
        case .rule: RuleLine()
        }
        _ = piece.take(kind, look)
        return piece
    }

    /// Whether there's nothing to set to tell how large it is with so much room.
    func isKnown(in width: CGFloat) -> Bool { width <= 30 || known[width] != nil }

    /// How large it is with so much room. It is no wider than what is in it.
    func size(in width: CGFloat) -> CGSize {
        // A stack asks for the least it can do with. Nobody shows it like that.
        guard width > 30 else { return CGSize(width: 30, height: look.size * 1.5) }
        if let size = known[width] { return size }
        var size = CGSize.zero
        for (index, part) in parts.enumerated() {
            let piece = pieces[index].size(in: width - part.inset)
            size.width = max(size.width, min(width, piece.width + part.inset))
            size.height += piece.height + (index > 0 ? part.above : 0)
        }
        size = CGSize(width: size.width.rounded(.up), height: size.height.rounded(.up))
        known[width] = size
        // Its parts are set for that room now. If it was only asked for, they are set for their own again before they are seen.
        if width != bounds.width {
            setFor = nil
            needsLayout = true
        }
        return size
    }

    override func layout() {
        super.layout()
        if setFor != bounds.size { set() }
        bring()
    }

    /// Puts in what is near. Of a long talk only that is among the views: the system walks through each of them whenever
    /// something is laid out, or the keys move, or the page changes.
    fileprivate func bring() {
        guard setFor != nil else { return }
        let near = sight?.near(self)
        for piece in pieces where piece.superview == nil && near?.intersects(piece.frame) != false { addSubview(piece) }
    }

    /// How many of its parts are in sight without being there, or reach below it. There should never be one.
    fileprivate func missing(in room: NSRect) -> Int {
        pieces.count { $0.superview == nil && $0.frame.intersection(room).height > 1 } + pieces.count { setFor != nil && $0.frame.maxY > bounds.height + 1 }
    }

    /// Takes out what is far away, and returns how much that was. What has the keys stays: something in it may be selected.
    fileprivate func letGo(atMost most: Int) -> Int {
        guard setFor != nil, let far = sight?.far(self) else { return 0 }
        let typed = window?.firstResponder as? NSView
        let gone = pieces.lazy.filter { $0.superview != nil && !far.intersects($0.frame) && typed?.isDescendant(of: $0) != true }.prefix(most)
        return Array(gone).map { $0.removeFromSuperview() }.count
    }

    /// Puts each part in its place, one under the other.
    private func set() {
        setFor = bounds.size
        var top: CGFloat = 0
        // Where each quote began that goes on: one bar stands beside all of it.
        var lines: [(level: Int, from: CGFloat, to: CGFloat)] = []
        // It is set for the room that it was measured with, which made it this large. It takes a little less than that,
        // and for that little less the columns of a table would give way once more, and a cell break into one more line.
        let asked = known.first { $0.value == bounds.size }?.key ?? bounds.width
        for (index, part) in parts.enumerated() {
            if index > 0 { top += part.above }
            let room = bounds.width - part.inset
            let size = pieces[index].size(in: asked - part.inset)
            let place = NSRect(x: part.inset, y: top, width: pieces[index].fills ? room : min(room, size.width), height: size.height)
            if let words = pieces[index] as? WordsView { words.place(place) } else { pieces[index].frame = place }
            for level in 0..<part.quotes {
                let goesOn = index > 0 && parts[index - 1].quotes > level
                if goesOn, let line = lines.lastIndex(where: { $0.level == level }) { lines[line].to = top + size.height } else { lines.append((level, top, top + size.height)) }
            }
            top += size.height
        }
        while bars.count > lines.count { bars.removeLast().removeFromSuperview() }
        for (index, line) in lines.enumerated() {
            if index == bars.count {
                let bar = NSView()
                bar.wantsLayer = true
                bar.layer?.cornerRadius = 1.5
                addSubview(bar)
                bars.append(bar)
            }
            bars[index].layer?.backgroundColor = MarkInk.of(look).bar.cgColor
            bars[index].frame = NSRect(x: look.room(1) * CGFloat(line.level), y: line.from + 1, width: 3, height: line.to - line.from - 2)
        }
    }
}

// MARK: Words

/// Puts the letters in the middle of their lines, wide ones and narrow ones on the same height.
private nonisolated final class WordsLines: NSObject, NSLayoutManagerDelegate, Sendable {
    static let shared = WordsLines()

    func layoutManager(
        _ manager: NSLayoutManager, shouldSetLineFragmentRect rect: UnsafeMutablePointer<NSRect>, lineFragmentUsedRect: UnsafeMutablePointer<NSRect>,
        baselineOffset: UnsafeMutablePointer<CGFloat>, in container: NSTextContainer, forGlyphRange glyphs: NSRange
    ) -> Bool {
        let first = manager.characterIndexForGlyph(at: glyphs.location)
        guard let below = manager.textStorage?.attribute(.markBelow, at: first, effectiveRange: nil) as? CGFloat else { return false }
        baselineOffset.pointee = rect.pointee.height - below
        return true
    }
}

/// Draws what stands behind words: a round ground for a piece of code, and a colored line of a change.
private nonisolated final class WordsLayout: NSLayoutManager {
    /// How far the colored lines reach.
    var wide: CGFloat = 0

    override func drawBackground(forGlyphRange glyphs: NSRange, at origin: NSPoint) {
        if let storage = textStorage, let container = textContainers.first {
            let shown = characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            storage.enumerateAttribute(.markLine, in: shown) { value, range, _ in
                guard let color = value as? NSColor else { return }
                color.setFill()
                enumerateLineFragments(forGlyphRange: glyphRange(forCharacterRange: range, actualCharacterRange: nil)) { rect, _, _, _, _ in
                    NSRect(x: 0, y: rect.minY + origin.y, width: self.wide, height: rect.height).fill()
                }
            }
            storage.enumerateAttribute(.markPill, in: shown, options: .longestEffectiveRangeNotRequired) { value, part, _ in
                guard let color = value as? NSColor, let font = storage.attribute(.font, at: part.location, effectiveRange: nil) as? NSFont else { return }
                var whole = NSRange()
                _ = storage.attribute(.markPill, at: part.location, longestEffectiveRange: &whole, in: NSRange(location: 0, length: storage.length))
                let inside = glyphRange(forCharacterRange: whole, actualCharacterRange: nil)
                color.setFill()
                enumerateEnclosingRects(forGlyphRange: inside, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container) { rect, _ in
                    // The room after its last letter belongs to what comes next.
                    let first = self.glyphIndex(for: NSPoint(x: rect.minX + 1, y: rect.midY), in: container)
                    let line = self.lineFragmentRect(forGlyphAt: first, effectiveRange: nil)
                    let baseline = line.minY + self.location(forGlyphAt: first).y
                    let isLast = NSMaxRange(inside) <= NSMaxRange(self.glyphRange(forBoundingRect: rect, in: container)) && rect.maxX > rect.minX + 4
                    let pill = NSRect(x: rect.minX - 3, y: baseline - font.ascender - 0.5, width: rect.width + (isLast ? 2 : 3), height: font.ascender - font.descender + 2)
                    NSBezierPath(roundedRect: pill.offsetBy(dx: origin.x, dy: origin.y), xRadius: 4.5, yRadius: 4.5).fill()
                }
            }
        }
        super.drawBackground(forGlyphRange: glyphs, at: origin)
    }
}

extension NSView {
    /// The scroll view that all of this goes up and down in. A wide table goes only sideways, and so do the columns that
    /// talks stand in: whoever listened to those would hear nothing when a talk is scrolled.
    fileprivate var outerScrollView: NSScrollView? {
        var (found, next): (NSScrollView?, NSView?) = (nil, superview)
        while let view = next {
            if let scroll = view as? NSScrollView, scroll.verticalScrollElasticity != .none { found = scroll }
            next = view.superview
        }
        return found
    }
}

/// Sees to the texts that move in a scroll view: as it goes, what comes near is put in and drawn.
final class InSight: NSObject {
    private static var key: UInt8 = 0
    private static let all = NSHashTable<InSight>.weakObjects()
    private let texts = NSHashTable<WordsView>.weakObjects()
    private let marks = NSHashTable<MarkView>.weakObjects()
    fileprivate private(set) weak var clip: NSClipView?
    /// Where it was at the last look: what of it is in sight, and how high all of it is.
    private var seen: (place: NSRect, high: CGFloat)?
    private var tidying: Timer?

    fileprivate static func of(_ scroll: NSScrollView) -> InSight {
        if let one = objc_getAssociatedObject(scroll, &key) as? InSight { return one }
        let one = InSight()
        one.clip = scroll.contentView
        all.add(one)
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(one, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        objc_setAssociatedObject(scroll, &key, one, .OBJC_ASSOCIATION_RETAIN)
        return one
    }

    fileprivate func add(_ text: WordsView) { texts.add(text) }
    fileprivate func add(_ mark: MarkView) { marks.add(mark) }
    fileprivate func leave(_ mark: MarkView) { marks.remove(mark) }
    fileprivate func leave(_ text: WordsView) { texts.remove(text) }

    /// What is near, as a text sees it: so far around what is in sight, its parts are among the views.
    fileprivate func near(_ mark: MarkView) -> NSRect? { around(mark, 900) }
    /// Beyond this a part of a text may go. That is further than where it came, so none comes and goes in one place.
    fileprivate func far(_ mark: MarkView) -> NSRect? { around(mark, 2000) }

    private func around(_ mark: MarkView, _ far: CGFloat) -> NSRect? {
        clip.map { mark.convert($0.bounds.insetBy(dx: 0, dy: -far), from: $0) }.map { NSRect(x: -10_000, y: $0.minY, width: 30_000, height: $0.height) }
    }

    /// The views of a page were laid out, so its texts may stand elsewhere now. They don't if all is as high as before.
    static func look(in page: NSView) {
        for one in all.allObjects where one.clip?.isDescendant(of: page) == true && one.hasChanged { one.look() }
    }

    private var hasChanged: Bool { seen.map { $0.place != clip?.bounds || $0.high != clip?.documentView?.frame.height } ?? true }

    /// How many parts of texts are in sight in a window and can't be seen there.
    static func blanks(in window: NSWindow) -> Int {
        all.allObjects.filter { $0.clip?.window === window && $0.clip?.isHiddenOrHasHiddenAncestor == false }.reduce(0) { sum, one in
            guard let clip = one.clip else { return sum }
            return one.marks.allObjects.reduce(sum + one.texts.allObjects.count(where: \.isBlank)) { $0 + $1.missing(in: $1.convert(clip.bounds, from: clip)) }
        }
    }

    /// Far more is drawn than what is in sight, so not every step has to be followed.
    @objc private func moved() {
        guard let clip, abs(clip.bounds.minY - (seen?.place.minY ?? .infinity)) > 100 else { return }
        look()
    }

    private func look() {
        guard let clip else { return }
        seen = (clip.bounds, clip.documentView?.frame.height ?? 0)
        for mark in marks.allObjects { mark.bring() }
        for text in texts.allObjects { text.drawWhatIsNear() }
        if tidying == nil { tidy(after: 1.5) }
    }

    /// What is far away goes once nobody does anything, some at a time: what glides away may still be seen.
    private func tidy(after seconds: Double) {
        let timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.tidy() } }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .default)
        tidying = timer
    }

    private func tidy() {
        tidying = nil
        // Whoever has the screen read to them is told of all there is.
        guard clip?.window != nil, !NSWorkspace.shared.isVoiceOverEnabled else { return }
        guard Quiet.isNow else { return tidy(after: 1) }
        for mark in marks.allObjects { mark.bring() }
        var some = 30
        for mark in marks.allObjects where some > 0 { some -= mark.letGo(atMost: some) }
        if some == 0 { tidy(after: 0.05) }
    }
}

/// Words that can be selected and not changed.
final class WordsView: NSTextView, MarkPiece {
    /// Room around the words for what a letter or its ground has outside of its place.
    static let air = NSSize(width: 4, height: 1)

    // In TextKit 1 the storage owns the rest, and nobody else owns the storage.
    private var words = NSTextStorage()
    /// With how much room it was set last, and how large that made it.
    private var set: (room: CGFloat, size: CGSize)?
    /// The part of it that was drawn last.
    private var drawn = NSRect.zero
    private weak var sight: InSight?
    /// What it goes sideways in, if it is wider than its place.
    private weak var side: SideScroll?

    static func make() -> WordsView {
        let storage = NSTextStorage()
        let manager = WordsLayout()
        manager.delegate = WordsLines.shared
        manager.usesFontLeading = false
        manager.allowsNonContiguousLayout = false
        storage.addLayoutManager(manager)
        let container = NSTextContainer(size: NSSize(width: 100, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        container.heightTracksTextView = false
        manager.addTextContainer(container)
        let view = WordsView(frame: .zero, textContainer: container)
        view.words = storage
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.textContainerInset = air
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.autoresizingMask = []
        view.writingToolsBehavior = .none
        view.linkTextAttributes = [.cursor: NSCursor.pointingHand]
        view.clipsToBounds = true
        view.postsFrameChangedNotifications = false
        return view
    }

    var fills: Bool { false }

    /// A click takes the keys to it, for what is selected to be copied. By itself no window gives them to a line of a talk.
    override var canBecomeKeyView: Bool { false }

    /// More of it is drawn than what is in sight. A talk glides: what leaves by that is seen until it is gone, and what
    /// comes near is there before it is needed.
    override var visibleRect: NSRect { near(480) ?? super.visibleRect }

    /// What of it is in sight, or no further away than this. Nil if it moves in nothing.
    private func near(_ far: CGFloat) -> NSRect? {
        guard let list = sight?.clip else { return nil }
        let high = convert(list.bounds.insetBy(dx: 0, dy: -far), from: list)
        let wide = side.map { convert($0.contentView.bounds.insetBy(dx: -far, dy: 0), from: $0.contentView) } ?? bounds
        let near = bounds.intersection(NSRect(x: wide.minX, y: high.minY, width: wide.width, height: high.height))
        return near.isNull ? .zero : near
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Every text of the system's follows the moves of every view there is. With many of them, that is all that is done.
        NotificationCenter.default.removeObserver(self, name: NSView.frameDidChangeNotification, object: nil)
        sight?.leave(self)
        sight = window == nil ? nil : outerScrollView.map(InSight.of)
        sight?.add(self)
        side = enclosingScrollView as? SideScroll
    }

    override func viewWillDraw() {
        super.viewWillDraw()
        drawn = visibleRect
    }

    /// Whether something of it is in sight and isn't drawn.
    fileprivate var isBlank: Bool {
        guard !isHiddenOrHasHiddenAncestor, let seen = near(0)?.intersection(bounds.insetBy(dx: Self.air.width, dy: Self.air.height)), seen.height > 1, seen.width > 1 else { return false }
        return !drawn.insetBy(dx: -2, dy: -2).contains(seen)
    }

    /// The system draws what is in sight, once. What comes into sight later of a text that is higher than the window, or
    /// wider than its place, has to be asked for.
    fileprivate func drawWhatIsNear() {
        if let near = near(200), !near.isEmpty, !drawn.contains(near) { needsDisplay = true }
    }

    fileprivate func take(_ kind: MarkPart.Kind, _ look: MarkLook) -> Bool {
        guard case .words(let text) = kind else { return false }
        show(text)
        return true
    }

    /// Shows this. What is the same as before, paragraph by paragraph from the start, isn't set again. So many of its
    /// letters are `known` to be the same.
    func show(_ text: NSAttributedString, from known: Int = 0) {
        let (old, new): (NSString, NSString) = (words.mutableString, (text as? NSMutableAttributedString)?.mutableString ?? text.string as NSString)
        var same = known > 0 && known <= min(old.length, new.length) ? old.paragraphRange(for: NSRange(location: known - 1, length: 0)).location : 0
        while same < min(old.length, new.length) {
            let (before, after) = (old.paragraphRange(for: NSRange(location: same, length: 0)), new.paragraphRange(for: NSRange(location: same, length: 0)))
            guard before == after, words.attributedSubstring(from: before).isEqual(to: text.attributedSubstring(from: after)) else { break }
            same = NSMaxRange(before)
        }
        guard same < old.length || same < new.length else { return }
        words.replaceCharacters(in: NSRange(location: same, length: old.length - same), with: text.attributedSubstring(from: NSRange(location: same, length: new.length - same)))
        set = nil
    }

    func size(in width: CGFloat) -> CGSize {
        // Where each line ends stays the same down to the width of the longest one.
        if let set, width >= set.size.width, width <= set.room { return set.size }
        guard let container = textContainer, let manager = layoutManager else { return .zero }
        // For the same room, only what is new in it is set.
        let room = NSSize(width: min(width, 100_000), height: CGFloat.greatestFiniteMagnitude)
        if container.size != room { container.size = room }
        manager.ensureLayout(for: container)
        // What the manager says of all of it can be as wide as the room. What each line used is right.
        var wide: CGFloat = 0
        manager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: manager.numberOfGlyphs)) { _, used, _, _, _ in wide = max(wide, used.maxX) }
        let size = CGSize(width: min(width, wide.rounded(.up)), height: manager.usedRect(for: container).maxY.rounded(.up))
        set = (width, size)
        return size
    }

    /// Puts the words themselves here. The air around them is outside of that.
    func place(_ rect: NSRect) {
        (layoutManager as? WordsLayout)?.wide = rect.width + Self.air.width
        let place = rect.insetBy(dx: -Self.air.width, dy: -Self.air.height)
        if frame != place { frame = place }
    }

    // MARK: What a hand does with it

    override func clicked(onLink link: Any, at index: Int) {
        guard let text = link as? String ?? (link as? URL)?.absoluteString else { return }
        let pointer = window?.mouseLocationOutsideOfEventStream ?? .zero
        MarkLink.open(text, at: CGRect(x: pointer.x - 20, y: pointer.y - 9, width: 40, height: 18))
    }

    /// It takes no files: those are for the talk that it stands in.
    override func updateDragTypeRegistration() { unregisterDraggedTypes() }

    // Under a panel its words can't be taken, so the pointer doesn't turn into the one for text there.
    override func resetCursorRects() { if !PanelStageView.covers(self) { super.resetCursorRects() } }
    override func cursorUpdate(with event: NSEvent) { if !PanelStageView.covers(self) { super.cursorUpdate(with: event) } }
    override func mouseMoved(with event: NSEvent) { if !PanelStageView.covers(self) { super.mouseMoved(with: event) } }

    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    override func writeSelection(to board: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard type == .string else { return super.writeSelection(to: board, type: type) }
        let picked = selectedRanges.map(\.rangeValue).filter { $0.length > 0 }.map(plain)
        guard !picked.isEmpty else { return false }
        return board.setString(picked.joined(separator: "\n"), forType: .string)
    }

    /// The words as they are written plainly: with a dash for a point, and a break where a line ends.
    private func plain(_ range: NSRange) -> String {
        var text = ""
        words.enumerateAttribute(.markPlain, in: range) { value, part, _ in
            text += value as? String ?? (words.string as NSString).substring(with: part)
        }
        return text.replacingOccurrences(of: "\u{2028}", with: "\n")
    }
}

/// Where a link in a text leads: to a page in the browser, or to a file of the computer that runs Starfen.
enum MarkLink {
    /// Shows a file by what a text calls it, out of a place in the window.
    static var look: (String, CGRect) -> Void = { _, _ in }

    static func open(_ link: String, at place: CGRect) {
        guard let url = URL(string: link), let scheme = url.scheme?.lowercased() else { return look(link, place) }
        if ["http", "https", "mailto"].contains(scheme) { NSWorkspace.shared.open(url) }
        if scheme == "file" { look(url.path, place) }
    }
}

// MARK: Code

/// Code, on a ground of its own: as it is, with its name, and a button that takes it along.
private final class CodeBox: NSView, MarkPiece {
    private var look = MarkLook()
    private let words = WordsView.make()
    private let title = WordsView.make()
    private let copy = CopyButton()
    private var side: SideScroll?
    private var code = CodeText(text: NSAttributedString())
    private var isOver = false

    private static let edge: CGFloat = 14
    private var top: CGFloat { code.title.isEmpty ? 11 : 32 }

    var fills: Bool { true }
    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        title.isSelectable = false
        copy.takes = { [weak self] in self?.code.text.string ?? "" }
        [words, title, copy].forEach(addSubview)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not from a file") }

    fileprivate func take(_ kind: MarkPart.Kind, _ look: MarkLook) -> Bool {
        guard case .code(let code) = kind else { return false }
        (self.code, self.look) = (code, look)
        layer?.backgroundColor = MarkInk.of(look).box.cgColor
        copy.contentTintColor = MarkInk.of(look).faint
        words.show(code.text)
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingMiddle
        title.show(NSAttributedString(string: code.title, attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: MarkInk.of(look).faint, .paragraphStyle: style,
        ]))
        setAccessibilityLabel(code.title.isEmpty ? "Code" : "Code, \(code.title)")
        needsLayout = true
        return true
    }

    func size(in width: CGFloat) -> CGSize {
        let size = words.size(in: 100_000)
        let head = code.title.isEmpty ? 0 : title.size(in: 100_000).width + 60
        return CGSize(width: min(width, max(size.width + Self.edge * 2 + (code.title.isEmpty ? 26 : 0), head)), height: size.height + top + 12)
    }

    override func layout() {
        super.layout()
        let size = words.size(in: 100_000)
        // Without a name over it, the button stands in the first line.
        let end = code.title.isEmpty ? Self.edge + 24 : Self.edge
        let room = bounds.width - Self.edge - end
        let name = max(30, bounds.width - 60)
        title.place(NSRect(x: Self.edge, y: 10, width: name, height: title.size(in: name).height))
        copy.frame = NSRect(x: bounds.width - 32, y: code.title.isEmpty ? min(6, (bounds.height - 26) / 2) : 5, width: 26, height: 26)
        if size.width <= room + 0.5 {
            if side != nil {
                side?.removeFromSuperview()
                side = nil
                addSubview(words, positioned: .below, relativeTo: copy)
            }
            words.place(NSRect(x: Self.edge, y: top, width: room, height: size.height))
        } else {
            let side = side ?? SideScroll()
            if self.side == nil {
                self.side = side
                side.hold(words)
                addSubview(side, positioned: .below, relativeTo: copy)
            }
            side.frame = NSRect(x: 0, y: top - 1, width: bounds.width - end + Self.edge, height: size.height + 2)
            side.show(size, before: Self.edge, after: Self.edge)
        }
    }

    override func mouseEntered(with event: NSEvent) { copy.contentTintColor = MarkInk.of(look).words }
    override func mouseExited(with event: NSEvent) { copy.contentTintColor = MarkInk.of(look).faint }
}

/// Takes something along, and says for a moment that it did.
private final class CopyButton: NSButton {
    var takes: () -> String = { "" }
    private var isBack: Task<Void, Never>?

    init() {
        super.init(frame: .zero)
        isBordered = false
        bezelStyle = .inline
        imagePosition = .imageOnly
        toolTip = "Copy the code"
        target = self
        action = #selector(press)
        show("doc.on.doc")
        setAccessibilityLabel("Copy the code")
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not from a file") }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    private func show(_ symbol: String) {
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 11.5, weight: .medium))
    }

    @objc private func press() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(takes(), forType: .string)
        show("checkmark")
        isBack?.cancel()
        isBack = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.4))
            if !Task.isCancelled { self?.show("doc.on.doc") }
        }
    }
}

/// Holds what is wider than its place. It goes sideways under a hand, fades at the edge where there is more,
/// and leaves a turn of the wheel up or down to the talk around it.
final class SideScroll: NSScrollView {
    private let inside = Inside()
    private let fade = CAGradientLayer()
    private var isSideways: Bool?

    private final class Inside: NSView { override var isFlipped: Bool { true } }

    init() {
        super.init(frame: .zero)
        drawsBackground = false
        hasHorizontalScroller = false
        hasVerticalScroller = false
        verticalScrollElasticity = .none
        horizontalScrollElasticity = .allowed
        automaticallyAdjustsContentInsets = false
        documentView = inside
        wantsLayer = true
        fade.startPoint = CGPoint(x: 0, y: 0.5)
        fade.endPoint = CGPoint(x: 1, y: 0.5)
        layer?.mask = fade
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: contentView)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not from a file") }

    func hold(_ view: WordsView) { inside.addSubview(view) }

    func show(_ size: CGSize, before: CGFloat, after: CGFloat) {
        inside.frame = NSRect(x: 0, y: 0, width: size.width + before + after, height: bounds.height)
        (inside.subviews.first as? WordsView)?.place(NSRect(x: before, y: 1, width: size.width, height: size.height))
        moved()
    }

    @objc private func moved() {
        let (at, wide) = (contentView.bounds.minX, bounds.width)
        guard wide > 60 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = bounds
        fade.locations = [0, 30 / wide as NSNumber, 1 - 30 / wide as NSNumber, 1]
        let (full, gone) = (NSColor.black.cgColor, NSColor.clear.cgColor)
        fade.colors = [at > 1 ? gone : full, full, full, at + wide < inside.frame.width - 1 ? gone : full]
        CATransaction.commit()
        (inside.subviews.first as? WordsView)?.drawWhatIsNear()
    }

    override func scrollWheel(with event: NSEvent) {
        // The first move of the fingers says where the whole of it goes.
        if event.phase == .began || event.phase == .mayBegin || (event.phase.isEmpty && event.momentumPhase.isEmpty) { isSideways = nil }
        if isSideways == nil, event.scrollingDeltaX != 0 || event.scrollingDeltaY != 0 {
            isSideways = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) || event.modifierFlags.contains(.shift)
        }
        if isSideways == true { super.scrollWheel(with: event) } else { nextResponder?.scrollWheel(with: event) }
    }
}

// MARK: Tables

/// The cells of a table, each with its words set, and how much room its columns would like.
struct MarkGrid: Equatable {
    /// The first of them is the head.
    let rows: [[NSAttributedString]]
    let sides: [Markdown.Side]
    let look: MarkLook
    private let liked: [CGFloat]
    private let least: [CGFloat]

    /// The room between two columns, and over and under the words of a row.
    private static let gap: CGFloat = 22
    private static let above: CGFloat = 7

    init(_ table: Markdown.Table, look: MarkLook, set: ([Markdown.Span], CGFloat, NSFont.Weight, NSColor?) -> NSMutableAttributedString) {
        let ink = MarkInk.of(look)
        rows = [table.head.map { set($0, look.size - 1.5, .semibold, ink.quiet) }] + table.rows.map { $0.map { set($0, look.size - 0.5, .regular, nil) } }
        sides = table.sides
        self.look = look
        let columns = table.head.indices
        let cells = rows
        liked = columns.map { column in cells.map { ($0[column].size().width + 1).rounded(.up) }.max() ?? 0 }
        // A column gets no narrower than its longest word, or a few wide letters.
        least = columns.map { column in
            cells.map { row in
                let cell = row[column]
                let words = cell.string.split(whereSeparator: { $0.isWhitespace || $0.unicodeScalars.first?.isWide == true })
                let longest = words.max { $0.count < $1.count }.map { ($0 as Substring).count } ?? 0
                return min(cell.size().width + 1, max(look.size * 5.5, min(CGFloat(longest) * look.size * 0.62, 220))).rounded(.up)
            }.max() ?? 0
        }
    }

    static func == (one: MarkGrid, other: MarkGrid) -> Bool { one.look == other.look && one.sides == other.sides && one.rows == other.rows }

    /// The widths of the columns with so much room: as they would like it, or each a little less.
    func widths(in room: CGFloat) -> [CGFloat] {
        let room = room - Self.gap * CGFloat(max(0, liked.count - 1))
        let (all, few) = (liked.reduce(0, +), least.reduce(0, +))
        guard all > room, all > few else { return liked }
        // Where it goes sideways anyway, a column only has to be short enough to read.
        guard few <= room else { return zip(liked, least).map { min($0, max($1, look.size * 17)) } }
        let share = (room - few) / (all - few)
        return zip(liked, least).map { ($1 + ($0 - $1) * share).rounded(.down) }
    }

    func width(of columns: [CGFloat]) -> CGFloat { columns.reduce(0, +) + Self.gap * CGFloat(max(0, columns.count - 1)) }

    /// All of it as one text, so that it can be selected and copied as one.
    func text(_ widths: [CGFloat]) -> NSAttributedString {
        let ink = MarkInk.of(look)
        let table = NSTextTable()
        table.numberOfColumns = widths.count
        table.layoutAlgorithm = .fixedLayoutAlgorithm
        table.collapsesBorders = true
        table.hidesEmptyCells = false
        let text = NSMutableAttributedString()
        for (index, row) in rows.enumerated() {
            for (column, cell) in row.enumerated() {
                let block = NSTextTableBlock(table: table, startingRow: index, rowSpan: 1, startingColumn: column, columnSpan: 1)
                block.setContentWidth(widths[column], type: .absoluteValueType)
                block.verticalAlignment = .topAlignment
                block.setWidth(index == 0 ? 2 : Self.above, type: .absoluteValueType, for: .padding, edge: .minY)
                block.setWidth(index == rows.count - 1 ? 0 : Self.above, type: .absoluteValueType, for: .padding, edge: .maxY)
                block.setWidth(column == 0 ? 0 : Self.gap / 2, type: .absoluteValueType, for: .padding, edge: .minX)
                block.setWidth(column == widths.count - 1 ? 0 : Self.gap / 2, type: .absoluteValueType, for: .padding, edge: .maxX)
                if index < rows.count - 1 {
                    block.setWidth(1, type: .absoluteValueType, for: .border, edge: .maxY)
                    block.setBorderColor(index == 0 ? ink.line.withAlphaComponent(ink.line.alphaComponent * 1.7) : ink.line.withAlphaComponent(ink.line.alphaComponent * 0.7), for: .maxY)
                }
                let style = NSMutableParagraphStyle()
                style.textBlocks = [block]
                style.minimumLineHeight = (look.size * 1.42).rounded()
                style.maximumLineHeight = style.minimumLineHeight
                style.alignment = switch sides.indices.contains(column) ? sides[column] : .leading {
                case .leading: .left
                case .center: .center
                case .trailing: .right
                }
                let words = NSMutableAttributedString(attributedString: cell)
                let isLast = index == rows.count - 1 && column == row.count - 1
                if !isLast || cell.length == 0 {
                    // Taken along, the cells of a row stay beside each other, as a sheet reads them.
                    var end: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: look.size - 0.5)]
                    if column < row.count - 1 { end[.markPlain] = "\t" }
                    words.append(NSAttributedString(string: "\n", attributes: end))
                }
                words.addAttributes([.paragraphStyle: style, .markBelow: below(style.minimumLineHeight, look.size)], range: NSRange(location: 0, length: words.length))
                text.append(words)
            }
        }
        return text
    }
}

/// A table on the ground of what it stands in: lines between its rows, and none around it.
private final class GridBox: NSView, MarkPiece {
    private let words = WordsView.make()
    private var side: SideScroll?
    private var grid: MarkGrid?
    /// The widths of the columns as they are set, and how high that made it.
    private var columns: [CGFloat] = []
    private var high: CGFloat = 0

    var fills: Bool { false }
    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = false
        addSubview(words)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not from a file") }

    fileprivate func take(_ kind: MarkPart.Kind, _ look: MarkLook) -> Bool {
        guard case .table(let grid) = kind else { return false }
        self.grid = grid
        columns = []
        needsLayout = true
        return true
    }

    func size(in width: CGFloat) -> CGSize {
        guard let grid else { return .zero }
        let columns = grid.widths(in: width)
        let wide = grid.width(of: columns)
        if columns != self.columns {
            self.columns = columns
            words.show(grid.text(columns))
            high = words.size(in: wide).height
        }
        return CGSize(width: min(width, wide), height: high)
    }

    override func layout() {
        super.layout()
        guard let grid else { return }
        let wide = grid.width(of: columns)
        if wide <= bounds.width + 0.5 {
            if side != nil {
                side?.removeFromSuperview()
                side = nil
                addSubview(words)
            }
            words.place(NSRect(x: 0, y: 0, width: wide, height: high))
        } else {
            let side = side ?? SideScroll()
            if self.side == nil {
                self.side = side
                side.hold(words)
                addSubview(side)
            }
            side.frame = NSRect(x: 0, y: -1, width: bounds.width, height: high + 2)
            side.show(CGSize(width: wide, height: high), before: 0, after: 0)
        }
    }
}

// MARK: Rules

/// A line between two parts of a text.
private final class RuleLine: NSView, MarkPiece {
    var fills: Bool { true }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not from a file") }

    fileprivate func take(_ kind: MarkPart.Kind, _ look: MarkLook) -> Bool {
        layer?.backgroundColor = MarkInk.of(look).line.cgColor
        return kind == .rule
    }

    func size(in width: CGFloat) -> CGSize { CGSize(width: 0, height: 1) }
}
