import AppKit
import QuartzCore
import StarfenKit
import SwiftUI
import UniformTypeIdentifiers

/// The files of a folder, as lines or as tiles. AppKit's own view, with layers that are used again: a folder can hold
/// thousands, and a hand that scrolls, picks or drags is followed at once.
struct Shelf: NSViewRepresentable {
    /// What is on it. Whoever shows it reads this off the desk, so that it is told when any of it changes.
    struct Shown: Equatable {
        var rows: [FileEntry] = []
        var groups: [FileGroup] = []
        var isGrid = false
        /// Counts the folders that were opened.
        var turn = 0
        var picks = FilePicks()
        var renaming: String?
    }

    let desk: FileDesk
    let shown: Shown
    @Environment(\.theme) private var theme
    @Environment(\.isPicture) private var isPicture
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> ShelfScroll { ShelfScroll(desk: desk) }

    func updateNSView(_ view: ShelfScroll, context: Context) {
        view.shelf.isStill = isPicture || reduceMotion
        view.shelf.skin = ShelfSkin(theme)
        view.shelf.show(shown, desk.way)
    }
}

/// The colors that the lines are drawn in.
struct ShelfSkin: Equatable {
    let theme: Theme
    let name: NSColor
    let faint: NSColor
    let chosen: CGColor
    let hovered: CGColor
    let target: CGColor
    /// Around the small picture of a page: white paper isn't seen on a white ground.
    let edge: CGColor

    init(_ theme: Theme) {
        self.theme = theme
        (name, faint) = (NSColor(theme.text), NSColor(theme.text3))
        let isNight = theme.sky == .night
        chosen = NSColor(Brand.violet.opacity(isNight ? 0.3 : 0.17)).cgColor
        hovered = NSColor(theme.ink.opacity(isNight ? 0.08 : 0.055)).cgColor
        target = NSColor(Brand.glacier.opacity(isNight ? 0.3 : 0.4)).cgColor
        edge = NSColor.black.withAlphaComponent(isNight ? 0 : 0.16).cgColor
    }
}

/// What the shelf moves in.
final class ShelfScroll: NSScrollView, LaysItselfOut {
    let shelf: ShelfView

    init(desk: FileDesk) {
        shelf = ShelfView(desk: desk)
        super.init(frame: .zero)
        drawsBackground = false
        automaticallyAdjustsContentInsets = false
        hasVerticalScroller = true
        autohidesScrollers = true
        scrollerStyle = .overlay
        documentView = shelf
        contentView.postsBoundsChangedNotifications = true
        contentView.wantsLayer = true
        NotificationCenter.default.addObserver(self, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: contentView)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not from a file") }

    override func layout() {
        super.layout()
        shelf.fit(contentView.bounds.size)
    }

    @objc private func moved() { shelf.tile() }
}

final class ShelfView: NSView {
    /// What goes along with files that are dragged within the app: only here a drag moves them.
    static let own = NSPasteboard.PasteboardType("ai.starfen.files")

    let desk: FileDesk
    var isStill = false
    var skin = ShelfSkin(Theme(sky: .night)) {
        didSet { if skin != oldValue { cells.values.forEach { $0.skin = skin }; heads.values.forEach { $0.ink = skin.faint } } }
    }

    private var shown = Shelf.Shown()
    private var plan = ShelfPlan(count: 0, width: 0)
    private var room = CGSize.zero
    /// What the lines of the open folder stand on. With another folder comes another one, and this one goes.
    private var stage = Stage()
    /// The lines in sight, by the file that each shows, and those that wait to be used again.
    private var cells: [String: ShelfCell] = [:]
    private var spare: [ShelfCell] = []
    private var heads: [String: ShelfHead] = [:]
    /// How far each folder was scrolled, for the way back up.
    private var offsets: [String: CGFloat] = [:]
    private var folder = ""

    /// The one that the pointer is over, and the one that a hand is on.
    private var over: String? { didSet { if over != oldValue { light(oldValue); light(over) } } }
    /// The folder that was pressed and isn't open yet. It alone is lit then.
    private var opening: String? { didSet { if opening != oldValue { cells.keys.forEach(light) } } }
    private var pressed: (id: String, at: CGPoint, event: NSEvent)?
    /// Whether the last click opened a folder: the second one of a double click is not meant for what is there now.
    private var openedAt: TimeInterval = 0
    /// The folder that something is held over. An empty one is the open folder itself.
    private var target: String? { didSet { if target != oldValue { light(oldValue); light(target); aim() } } }
    private let ring = CALayer()
    private var typed = (letters: "", at: TimeInterval(0))
    private var field: ShelfField?
    var peek: ShelfPeek?

    init(desk: FileDesk) {
        self.desk = desk
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        addSubview(stage)
        ring.zPosition = 10
        ring.cornerRadius = 14
        ring.cornerCurve = .continuous
        ring.borderWidth = 2
        ring.opacity = 0
        layer?.addSublayer(ring)
        registerForDraggedTypes([.fileURL, Self.own])
        setAccessibilityRole(.list)
        setAccessibilityLabel("Files")
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not from a file") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var focusRingType: NSFocusRingType { get { .none } set {} }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: What is on it

    func show(_ new: Shelf.Shown, _ way: FileDesk.Way) {
        guard new != shown else { return }
        let old = shown
        shown = new
        if new.turn != old.turn { return turn(way) }
        let isSame = new.rows == old.rows && new.groups == old.groups && new.isGrid == old.isGrid
        if !isSame { change(from: old) } else { place() }
        if new.picks != old.picks { followPick(old.picks) }
        write()
    }

    /// Another folder: what is in it comes from where it lies, over what goes.
    private func turn(_ way: FileDesk.Way) {
        endField()
        let was = superview?.bounds.minY ?? 0
        (offsets[folder], folder) = (was, desk.spot.path)
        let old = leave()
        replan()
        if let clip = superview as? NSClipView {
            // Whoever goes back up finds the folder as it was left. Any other one begins at its top.
            clip.scroll(to: CGPoint(x: 0, y: way == .up ? min(offsets[folder] ?? 0, max(0, frame.height - clip.bounds.height)) : 0))
            enclosingScrollView?.reflectScrolledClipView(clip)
        }
        place()
        if !isStill {
            // The old lines go from where they are in sight, before the new ones are there.
            old.setFrameOrigin(CGPoint(x: 0, y: (superview?.bounds.minY ?? 0) - was))
            old.goes(to: way == .deeper ? -16 : way == .up ? 16 : 0)
            stage.comes(from: way == .deeper ? 26 : way == .up ? -26 : 0)
        }
        followPick(FilePicks())
        write()
    }

    /// Something came, went, or stands elsewhere now: what was in sight goes to its new place.
    private func change(from old: Shelf.Shown) {
        let isOther = old.isGrid != shown.isGrid
        if let name = newName(since: old) {
            cells[name.now] = cells.removeValue(forKey: name.was)
            if over == name.was { over = name.now }
        }
        let was = cells.mapValues { $0.frame }, heading = heads.mapValues { $0.frame }
        if isOther, !isStill {
            let fade = CATransition()
            (fade.type, fade.duration, fade.fillMode) = (.fade, 0.2, .backwards)
            superview?.layer?.add(fade, forKey: "turns")
        }
        replan()
        if isOther { clear() }
        place(isGentle: !isStill && !isOther)
        guard !isStill, !isOther else { return }
        for (id, cell) in cells { settle(cell, from: was[id]) }
        for (title, head) in heads { settle(head, from: heading[title]) }
    }

    /// What was there goes to its new place. What is new comes once there is room for it.
    private func settle(_ view: NSView, from before: CGRect?) {
        guard let before else { return view.layer?.comes(after: 0.1) ?? () }
        view.layer?.glide(from: before.minY - view.frame.minY)
        view.layer?.glide(from: before.minX - view.frame.minX, "position.x")
    }

    /// Whether all that changed is what one file is called: its line stays the same one then.
    private func newName(since old: Shelf.Shown) -> (was: String, now: String)? {
        guard old.rows.count == shown.rows.count else { return nil }
        let new = shown.rows.filter { places[$0.id] == nil }
        guard new.count == 1, let now = new.first else { return nil }
        let ids = Set(shown.rows.map(\.id))
        guard let was = old.rows.first(where: { !ids.contains($0.id) }), was.isSameFile(as: now) else { return nil }
        return (was.id, now.id)
    }

    func fit(_ size: CGSize) {
        guard size != room else { return }
        let isWider = size.width != room.width
        // What the eye is on stays where it is when the tiles go into other rows.
        let top = isWider && shown.isGrid ? desk.picks.lead.flatMap { cells[$0] } : nil
        let was = top.map { $0.frame.minY - (superview?.bounds.minY ?? 0) }
        room = size
        if isWider {
            let before = cells.mapValues { $0.frame }
            replan()
            if let was, let id = desk.picks.lead, let index = index(of: id), let clip = superview as? NSClipView {
                let y = max(0, min(plan.frame(of: index).minY - was, max(0, plan.height - size.height)))
                clip.scroll(to: CGPoint(x: 0, y: y))
            }
            place()
            if shown.isGrid, !isStill, window?.inLiveResize != true {
                for (id, cell) in cells { if let old = before[id], old.minY != cell.frame.minY || abs(old.minX - cell.frame.minX) > 40 { cell.layer?.comes() } }
            }
        } else {
            frame.size = CGSize(width: size.width, height: max(plan.height, size.height))
            stage.setFrameSize(frame.size)
            tile()
        }
    }

    private func replan() {
        plan = ShelfPlan(count: shown.rows.count, groups: shown.groups.map(\.range), isGrid: shown.isGrid, width: room.width)
        places = Dictionary(shown.rows.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        frame.size = CGSize(width: room.width, height: max(plan.height, room.height))
        stage.setFrameSize(frame.size)
    }

    private var places: [String: Int] = [:]
    private func index(of id: String) -> Int? { places[id] }
    private func entry(_ id: String?) -> FileEntry? { id.flatMap(index(of:)).map { shown.rows[$0] } }

    /// Takes the lines of the folder that was open away, all at once. They are used again once nobody sees them.
    private func leave() -> Stage {
        let old = stage
        stage = Stage()
        stage.frame = bounds
        addSubview(stage, positioned: .above, relativeTo: old)
        let gone = Array(cells.values)
        (cells, heads, over) = ([:], [:], nil)
        let done = { [weak self, weak old] in
            old?.removeFromSuperview()
            gone.forEach { $0.removeFromSuperview() }
            for cell in gone { self?.rest(cell) }
        }
        if isStill { done() } else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: done) }
        return old
    }

    private func clear() {
        for cell in cells.values { rest(cell) }
        cells = [:]
        heads.values.forEach { $0.removeFromSuperview() }
        heads = [:]
        over = nil
    }

    /// Whoever looks sees it go, where it was.
    private func leaves(_ view: NSView, _ isGentle: Bool, then done: @escaping () -> Void) {
        guard isGentle, let layer = view.layer else { return done() }
        layer.goes(then: done)
    }

    private func rest(_ cell: ShelfCell) {
        cell.rest()
        cell.isHidden = true
        spare.append(cell)
    }

    /// Makes the lines that came into sight out of those that left it.
    func tile() {
        place()
        if let window, over != nil || window.isKeyWindow { point(at: window.mouseLocationOutsideOfEventStream) }
    }

    private func place(isGentle: Bool = false) {
        guard room.width > 0, let clip = superview else { return }
        let near = clip.bounds.insetBy(dx: 0, dy: -240)
        let range = plan.within(near)
        let wanted = Set(range.map { shown.rows[$0].id })
        for (id, cell) in cells where !wanted.contains(id) {
            cells[id] = nil
            leaves(cell, isGentle) { [weak self] in self?.rest(cell) }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for index in range {
            let entry = shown.rows[index]
            let cell = cells[entry.id] ?? spare.popLast() ?? ShelfCell()
            if cells[entry.id] == nil {
                cells[entry.id] = cell
                cell.isHidden = false
                if cell.superview !== stage { stage.addSubview(cell) }
                cell.layer?.removeAllAnimations()
            }
            cell.frame = plan.frame(of: index)
            cell.skin = skin
            cell.show(desk.piece(of: entry), isGrid: shown.isGrid, desk)
            cell.light = lit(entry.id)
        }
        placeHeads(near, isGentle)
        ring.frame = clip.bounds.insetBy(dx: 3, dy: 3)
        CATransaction.commit()
    }

    private func placeHeads(_ near: CGRect, _ isGentle: Bool) {
        let wanted = shown.groups.indices.map { (title: shown.groups[$0].title, place: plan.head(of: $0)) }.filter { !$0.place.isEmpty && $0.place.intersects(near) }
        let titles = Set(wanted.map(\.title))
        for (title, head) in heads where !titles.contains(title) {
            heads[title] = nil
            leaves(head, isGentle) { head.removeFromSuperview() }
        }
        for (title, place) in wanted {
            let head = heads[title] ?? ShelfHead()
            if heads[title] == nil {
                heads[title] = head
                stage.addSubview(head)
            }
            head.frame = place
            (head.title, head.ink) = (title, skin.faint)
        }
    }

    // MARK: What is lit

    private func lit(_ id: String) -> ShelfCell.Light {
        ShelfCell.Light(isPicked: opening.map { $0 == id } ?? shown.picks.contains(id), isOver: over == id, isTarget: target == id)
    }

    private func light(_ id: String?) {
        guard let id, let cell = cells[id] else { return }
        cell.light = lit(id)
    }

    /// Shows the one that was picked last, if it is out of sight.
    private func followPick(_ before: FilePicks) {
        guard let lead = shown.picks.lead, lead != before.lead, let index = index(of: lead) else { return }
        scrollToVisible(plan.frame(of: index).insetBy(dx: 0, dy: -8))
    }

    // MARK: The pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) { point(at: event.locationInWindow) }
    override func mouseEntered(with event: NSEvent) { point(at: event.locationInWindow) }
    override func mouseExited(with event: NSEvent) { over = nil }

    private func point(at place: CGPoint) {
        let point = convert(place, from: nil)
        over = visibleRect.contains(point) ? plan.index(at: point).map { shown.rows[$0].id } : nil
    }

    override func mouseDown(with event: NSEvent) {
        endField()
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        // A folder that a double click opened: its second click is over.
        if event.clickCount > 1, event.timestamp - openedAt < NSEvent.doubleClickInterval { return }
        guard let index = plan.index(at: point) else {
            pressed = nil
            guard event.modifierFlags.intersection([.command, .shift]).isEmpty else { return }
            desk.picks = FilePicks()
            desk.closePane()
            return
        }
        let entry = shown.rows[index]
        // The tiles may have gone into other rows since the first click, which meant the one that is picked.
        if event.clickCount == 2, let lead = desk.lead, lead.kind != .folder {
            pressed = nil
            return desk.openInApp([desk.piece(of: lead)])
        }
        if cells[entry.id]?.isOnDots(point) == true {
            pressed = nil
            pick(for: entry)
            menu(for: entry).popUp(positioning: nil, at: CGPoint(x: point.x - 6, y: point.y + 14), in: self)
            return
        }
        pressed = (entry.id, point, event)
        cells[entry.id]?.isPressed = true
        // A folder is lit as it is pressed, and opens as soon as it is let go of. Meanwhile it is read.
        if entry.kind == .folder, event.modifierFlags.intersection([.command, .shift]).isEmpty {
            opening = entry.id
            return desk.readAhead(folder: entry.name)
        }
        let ids = shown.rows.map(\.id)
        if event.modifierFlags.contains(.command) {
            desk.picks.turn(entry.id, in: ids)
            pressed = nil
        } else if event.modifierFlags.contains(.shift) {
            desk.picks.through(entry.id, in: ids)
            pressed = nil
        } else if !desk.picks.contains(entry.id) {
            // It is picked while it is pressed already. Beside an open preview it shows itself at once.
            desk.picks.only(entry.id)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let pressed else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard hypot(point.x - pressed.at.x, point.y - pressed.at.y) > 4 else { return }
        letGo()
        opening = nil
        if !desk.picks.contains(pressed.id) { desk.picks.only(pressed.id) }
        drag(from: pressed.event, at: pressed.at)
    }

    override func mouseUp(with event: NSEvent) {
        guard let pressed, let entry = entry(pressed.id) else {
            opening = nil
            return letGo()
        }
        letGo()
        if entry.kind == .folder {
            openedAt = event.timestamp
            let opens = desk.open(folder: entry.name)
            Task {
                await opens?.value
                if opening == entry.id { opening = nil }
            }
        } else {
            desk.show(entry.id)
        }
    }

    private func letGo() {
        if let id = pressed?.id { cells[id]?.isPressed = false }
        cells.values.forEach { $0.isPressed = false }
        pressed = nil
    }

    // MARK: The menu

    private func pick(for entry: FileEntry) {
        if !desk.picks.contains(entry.id) { desk.picks.only(entry.id) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        endField()
        window?.makeFirstResponder(self)
        guard let index = plan.index(at: convert(event.locationInWindow, from: nil)) else {
            desk.picks = FilePicks()
            return FileMenu.menu(forFolderOf: desk)
        }
        pick(for: shown.rows[index])
        return menu(for: shown.rows[index])
    }

    private func menu(for entry: FileEntry) -> NSMenu {
        let picked = desk.picked
        return FileMenu.menu(for: picked.isEmpty ? [entry] : picked, on: desk)
    }

    // MARK: The keys

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        switch event.keyCode {
        case 125 where flags == .command: openPicked()
        case 126 where flags == .command: desk.up()
        case 125: step(.down, flags.contains(.shift))
        case 126: step(.up, flags.contains(.shift))
        case 124: if shown.isGrid { step(.right, flags.contains(.shift)) } else { openPicked(orShow: true) }
        case 123: if shown.isGrid { step(.left, flags.contains(.shift)) } else if desk.isPaneOpen { desk.closePane() } else { desk.up() }
        case 36, 76: if desk.rights.contains(.change), desk.picks.count == 1 { desk.renaming = desk.picks.lead } else { openPicked() }
        case 49: look()
        case 51 where flags == .command: desk.remove(desk.picked)
        case 53: cancelOperation(nil)
        default:
            guard flags.subtracting(.shift).isEmpty, let letters = event.characters, letters.first?.isLetter == true || letters.first?.isNumber == true else { return super.keyDown(with: event) }
            jump(to: letters, at: event.timestamp)
        }
    }

    override func cancelOperation(_ sender: Any?) {
        if desk.isPaneOpen { desk.closePane() } else { desk.picks = FilePicks() }
    }

    private func step(_ way: ShelfPlan.Way, _ isMore: Bool) {
        guard !shown.rows.isEmpty else { return }
        let next: Int
        if let at = desk.picks.lead.flatMap(index(of:)) {
            guard let there = plan.next(from: at, way) else { return }
            next = there
        } else {
            next = way == .up ? shown.rows.count - 1 : 0
        }
        if isMore { desk.picks.through(shown.rows[next].id, in: shown.rows.map(\.id)) } else { desk.picks.only(shown.rows[next].id) }
    }

    private func openPicked(orShow: Bool = false) {
        guard let lead = desk.lead else { return }
        if lead.kind == .folder {
            desk.open(folder: lead.name)
            return
        }
        if orShow { desk.isPaneOpen = true } else { desk.openInApp(desk.picked.map(desk.piece(of:))) }
    }

    /// Letters that are typed one after the other lead to the first name that begins so.
    private func jump(to letters: String, at time: TimeInterval) {
        typed = (time - typed.at < 0.9 ? typed.letters + letters.lowercased() : letters.lowercased(), time)
        guard let entry = shown.rows.first(where: { $0.name.lowercased().hasPrefix(typed.letters) }) else { return }
        desk.picks.only(entry.id)
    }

    @objc func undo(_ sender: Any?) { desk.takeBack() }
    override func selectAll(_ sender: Any?) { desk.picks.everything(in: shown.rows.map(\.id)) }

    @objc func copy(_ sender: Any?) {
        guard let board = desk.model?.pasteboard else { return }
        desk.with(desk.picked.filter { $0.kind != .folder || desk.isHere(desk.piece(of: $0)) }.map(desk.piece(of:))) { files in
            board.clearContents()
            board.writeObjects(files as [NSURL])
        }
    }

    @objc func paste(_ sender: Any?) {
        let files = desk.model?.pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        if let files { desk.add(files) }
    }

    // MARK: A name that is written

    /// Puts a field over the name that is to be written, or takes it away again.
    private func write() {
        guard let id = shown.renaming, let index = index(of: id) else { return endField() }
        guard field?.id != id else { return }
        endField()
        scrollToVisible(plan.frame(of: index).insetBy(dx: 0, dy: -8))
        place()
        guard let cell = cells[id] else { return }
        let entry = shown.rows[index]
        let field = ShelfField(id: id, name: entry.name, isFolder: entry.kind == .folder, skin: skin, isGrid: shown.isGrid)
        field.frame = convert(cell.nameRoom, from: cell).insetBy(dx: -6, dy: -4)
        field.done = { [weak self] name in
            guard let self, self.field?.id == id else { return }
            self.endField()
            if let name { self.desk.rename(entry, to: name) } else { self.desk.renaming = nil }
        }
        addSubview(field)
        self.field = field
        cell.hidesName = true
        field.begin(isStill: isStill, comes: cell.layer?.animation(forKey: "comes") != nil)
    }

    private func endField() {
        guard let field else { return }
        self.field = nil
        cells[field.id]?.hidesName = false
        let hadKeys = field.currentEditor() != nil
        if !isStill, let ground = field.ground() {
            layer?.addSublayer(ground)
            ground.goes { ground.removeFromSuperlayer() }
        }
        field.removeFromSuperview()
        if desk.renaming == field.id { desk.renaming = nil }
        if hadKeys { window?.makeFirstResponder(self) }
    }

    // MARK: Looking at it as the Finder does

    private func look() {
        let pieces = shown.rows.filter { $0.kind != .folder }.map(desk.piece(of:))
        guard let lead = desk.lead, lead.kind != .folder else { return }
        desk.with([desk.piece(of: lead)]) { [weak self] _ in
            guard let self else { return }
            self.peek = self.peek ?? ShelfPeek(self)
            self.peek?.toggle(pieces, at: self.desk.piece(of: lead).id)
        }
    }

    /// Where a file's small picture is on the screen, for a look that grows out of it.
    func place(of id: String) -> (NSRect, NSImage?)? {
        guard let entry = shown.rows.first(where: { desk.piece(of: $0).id == id }), let cell = cells[entry.id], let window else { return nil }
        return (window.convertToScreen(cell.convert(cell.pictureRoom, to: nil)), cell.picture)
    }

    /// Where the line of a file is in the window, if it is in sight.
    func place(ofRow id: String) -> CGRect? { cells[id].map { convert($0.frame, to: nil) } }

    func pick(piece id: String) {
        guard let entry = shown.rows.first(where: { desk.piece(of: $0).id == id }) else { return }
        desk.picks.only(entry.id)
    }
}

extension ShelfView: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(undo): desk.canTakeBack
        case #selector(copy(_:)): !desk.picks.isEmpty
        case #selector(paste): desk.rights.contains(.add) && desk.model?.pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) == true
        case #selector(selectAll(_:)): !shown.rows.isEmpty
        default: true
        }
    }
}

// MARK: Files that are dragged

extension ShelfView: NSDraggingSource, NSFilePromiseProviderDelegate {
    private func drag(from event: NSEvent, at point: CGPoint) {
        let picked = desk.picked
        guard !picked.isEmpty else { return }
        desk.dragged = picked.map(\.id)
        let items = picked.enumerated().map { index, entry in
            let piece = desk.piece(of: entry)
            let writer: NSPasteboardWriting
            if desk.isHere(piece), let url = desk.url(of: piece) {
                let item = NSPasteboardItem()
                item.setString(url.absoluteString, forType: .fileURL)
                item.setString(entry.id, forType: Self.own)
                writer = item
            } else {
                // A file of another computer is brought once it is let go of somewhere.
                let promise = NSFilePromiseProvider(fileType: (UTType(filenameExtension: entry.ending) ?? .data).identifier, delegate: self)
                promise.userInfo = piece
                writer = promise
            }
            let item = NSDraggingItem(pasteboardWriter: writer)
            let place = cells[entry.id].map { convert($0.pictureRoom, from: $0) } ?? CGRect(x: point.x - 18, y: point.y - 18, width: 36, height: 36)
            item.setDraggingFrame(place.offsetBy(dx: 0, dy: cells[entry.id] == nil ? CGFloat(min(index, 4)) * 3 : 0), contents: cells[entry.id]?.picture ?? Thumbs.sign(of: entry))
            return item
        }
        beginDraggingSession(with: items, event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        // Out of the app a copy goes: what is shared stays shared.
        context == .withinApplication ? [.move, .copy, .generic] : .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        desk.dragged = []
        target = nil
    }

    nonisolated func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        nonisolated(unsafe) let provider = provider
        return MainActor.assumeIsolated { (provider.userInfo as? Showpiece)?.entry.name ?? "File" }
    }

    nonisolated func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping ((any Error)?) -> Void) {
        nonisolated(unsafe) let (provider, done) = (provider, completionHandler)
        Task { @MainActor in
            do {
                guard let piece = provider.userInfo as? Showpiece else { throw CocoaError(.fileReadUnknown) }
                let file = try await desk.bring(piece)
                try FileManager.default.copyItem(at: file, to: url)
                done(nil)
            } catch {
                done(error)
            }
        }
    }

    // What is let go of here.

    /// The folder under the pointer, or the open one. Nil where nothing can be put.
    private func goal(_ info: NSDraggingInfo) -> (id: String, folder: String)? {
        let isOwn = !desk.dragged.isEmpty
        let point = convert(info.draggingLocation, from: nil)
        if let index = plan.index(at: point), shown.rows[index].kind == .folder, desk.rights.contains(isOwn ? .change : .add), !desk.dragged.contains(shown.rows[index].id) {
            return (shown.rows[index].id, desk.address(of: shown.rows[index]))
        }
        guard !isOwn, desk.rights.contains(.add) else { return nil }
        return ("", desk.spot.path)
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let goal = goal(sender)
        target = goal?.id
        guard goal != nil else { return [] }
        return desk.dragged.isEmpty ? .copy : .move
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) { target = nil }
    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool { goal(sender) != nil }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        defer { target = nil }
        guard let goal = goal(sender) else { return false }
        if !desk.dragged.isEmpty {
            desk.move(desk.dragged, to: goal.folder)
            return true
        }
        let files = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        guard let files, !files.isEmpty else { return false }
        desk.add(files, to: goal.id.isEmpty ? nil : goal.folder)
        return true
    }

    /// A rim around the whole list while something is held over it that would land in the open folder.
    private func aim() {
        ring.borderColor = Light.glacier.layerColor(0.9)
        ring.backgroundColor = Light.glacier.layerColor(0.08)
        ring.opacity = target == "" ? 1 : 0
    }
}

// MARK: One file

/// One file on the shelf: its small picture, its name, and what there is to say.
final class ShelfCell: NSView {
    struct Light: Equatable { var isPicked = false, isOver = false, isTarget = false }

    private let ground = CALayer()
    private let look = CALayer()
    private let play = CALayer()
    private let words = Words()
    private var piece: Showpiece?
    private var isGrid = false
    private var wish: Thumbs.Wish?
    private var isSign = true

    var skin = ShelfSkin(Theme(sky: .night)) {
        didSet {
            guard skin != oldValue else { return }
            words.skin = skin
            look.borderColor = skin.edge
            lights()
        }
    }
    var light = Light() { didSet { if light != oldValue { lights() } } }
    var isPressed = false { didSet { if isPressed != oldValue { press() } } }
    var hidesName: Bool { get { words.hidesName } set { words.hidesName = newValue } }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        ground.cornerRadius = 12
        ground.cornerCurve = .continuous
        ground.opacity = 0
        ground.zPosition = -2
        look.zPosition = -1
        look.contentsGravity = .resizeAspect
        look.cornerCurve = .continuous
        look.minificationFilter = .trilinear
        play.zPosition = 1
        play.isHidden = true
        [ground, look, play].forEach { layer?.addSublayer($0) }
        addSubview(words)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not from a file") }

    override var isFlipped: Bool { true }
    /// The shelf itself hears of every click.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func accessibilityPerformPress() -> Bool {
        guard let shelf = superview?.superview as? ShelfView, let piece else { return false }
        if piece.entry.kind == .folder { shelf.desk.open(folder: piece.entry.name) } else { shelf.desk.show(piece.entry.id) }
        return true
    }

    /// Where its picture may be, and where its name stands.
    var pictureRoom: CGRect {
        isGrid ? CGRect(x: (bounds.width - 104) / 2, y: 10, width: 104, height: 82) : CGRect(x: 11, y: (bounds.height - 38) / 2, width: 38, height: 38)
    }
    var nameRoom: CGRect {
        isGrid ? CGRect(x: 6, y: 99, width: bounds.width - 12, height: 17) : CGRect(x: 62, y: 9, width: max(20, bounds.width - 62 - 40), height: 18)
    }
    private var dotsRoom: CGRect {
        isGrid ? CGRect(x: bounds.width - 32, y: 6, width: 26, height: 26) : CGRect(x: bounds.width - 38, y: (bounds.height - 30) / 2, width: 30, height: 30)
    }

    func isOnDots(_ point: CGPoint) -> Bool { light.isOver && dotsRoom.contains(convert(point, from: superview)) }

    var picture: NSImage? {
        guard let contents = look.contents else { return nil }
        return NSImage(cgImage: contents as! CGImage, size: pictureRoom.size)
    }

    func show(_ piece: Showpiece, isGrid: Bool, _ desk: FileDesk) {
        let isOther = piece.mark != self.piece?.mark || isGrid != self.isGrid
        if piece == self.piece, isGrid == self.isGrid { return }
        // Of a file that changed, or has another name, the picture stays until the new one is there.
        let stays = isGrid == self.isGrid && self.piece?.entry.ending == piece.entry.ending
        (self.piece, self.isGrid) = (piece, isGrid)
        let entry = piece.entry
        words.show(entry, isGrid: isGrid)
        setAccessibilityLabel("\(entry.name), \(entry.kindTitle), \(entry.note)")
        needsLayout = true
        guard isOther else { return }
        wish?.end()
        wish = nil
        let size = isGrid ? Thumbs.Size.tile : .line
        if let ready = Thumbs.shared.picture(of: piece, size) { return put(ready, isSign: false) }
        let sign = Thumbs.shared.sign(of: entry, size)
        if !stays { put(sign, isSign: true) }
        wish = Thumbs.shared.ask(for: piece, size, on: desk) { [weak self] image in
            guard let self, self.piece?.mark == piece.mark, self.isGrid == isGrid, image != nil || !self.isSign else { return }
            let fade = CATransition()
            (fade.type, fade.duration, fade.fillMode) = (.fade, 0.18, .backwards)
            self.look.add(fade, forKey: "comes")
            self.put(image ?? sign, isSign: image == nil)
        }
        if wish == nil, stays { put(sign, isSign: true) }
    }

    /// It is out of sight. Nothing is made for it anymore.
    func rest() {
        wish?.end()
        wish = nil
        piece = nil
        (light, isPressed, hidesName) = (Light(), false, false)
        ground.removeAllAnimations()
    }

    private func put(_ image: CGImage?, isSign: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        look.contents = image
        self.isSign = isSign
        place()
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        place()
        CATransaction.commit()
    }

    private func place() {
        ground.frame = bounds.insetBy(dx: isGrid ? 3 : 0, dy: isGrid ? 3 : 1)
        let room = pictureRoom
        // A picture has round corners, so it takes no more than its own shape. A sign is a shape already.
        if let contents = look.contents, !isSign {
            let image = contents as! CGImage
            let share = min(room.width / CGFloat(max(1, image.width)), room.height / CGFloat(max(1, image.height)))
            let size = CGSize(width: max(4, CGFloat(image.width) * share), height: max(4, CGFloat(image.height) * share))
            look.frame = CGRect(x: room.midX - size.width / 2, y: room.midY - size.height / 2, width: size.width, height: size.height)
            let isPhoto = [.image, .video].contains(piece?.entry.kind)
            (look.cornerRadius, look.masksToBounds) = (min(isPhoto ? (isGrid ? 7 : 5) : 3, min(size.width, size.height) / 4), true)
            (look.borderWidth, look.borderColor) = (isPhoto ? 0 : 0.5, skin.edge)
        } else {
            look.frame = room.insetBy(dx: isGrid ? 8 : 1, dy: isGrid ? 0 : 1)
            (look.cornerRadius, look.masksToBounds, look.borderWidth) = (0, false, 0)
        }
        // What plays says so.
        let plays = !isSign && piece?.entry.kind == .video
        play.isHidden = !plays
        if plays {
            let side: CGFloat = isGrid ? 26 : 16
            play.contents = Self.sign("play.circle.fill", side * 2, .white)
            play.frame = CGRect(x: look.frame.midX - side / 2, y: look.frame.midY - side / 2, width: side, height: side)
            (play.shadowOpacity, play.shadowRadius, play.shadowOffset) = (0.45, 3, .zero)
        }
        words.frame = bounds
        words.dots = dotsRoom
    }

    private static var drawn: [String: CGImage] = [:]
    private static func sign(_ name: String, _ side: CGFloat, _ color: NSColor) -> CGImage? {
        let key = "\(name)\(side)"
        if let sign = drawn[key] { return sign }
        let set = NSImage.SymbolConfiguration(pointSize: side * 0.8, weight: .medium).applying(.init(paletteColors: [.black.withAlphaComponent(0.55), color]))
        var room = CGRect(x: 0, y: 0, width: side, height: side)
        let sign = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(set)?.cgImage(forProposedRect: &room, context: nil, hints: nil)
        drawn[key] = sign
        return sign
    }

    private func lights() {
        CATransaction.begin()
        CATransaction.setDisableActions(false)
        // It is lit at once, and goes out slowly.
        CATransaction.setAnimationDuration(light.isPicked || light.isTarget || light.isOver ? 0.06 : 0.16)
        ground.backgroundColor = light.isTarget ? skin.target : light.isPicked ? skin.chosen : skin.hovered
        ground.opacity = light == Light() ? 0 : 1
        CATransaction.commit()
        words.showsDots = light.isOver
        setAccessibilitySelected(light.isPicked)
    }

    private func press() {
        CATransaction.begin()
        CATransaction.setAnimationDuration(isPressed ? 0.08 : 0.22)
        let shape = isPressed ? CATransform3DMakeScale(0.92, 0.92, 1) : CATransform3DIdentity
        look.transform = shape
        CATransaction.commit()
    }

    /// The name and what there is to say.
    private final class Words: PaintedOnce {
        var skin = ShelfSkin(Theme(sky: .night)) { didSet { needsDisplay = true } }
        var dots = CGRect.zero { didSet { if dots != oldValue { needsDisplay = true } } }
        var showsDots = false { didSet { if showsDots != oldValue { needsDisplay = true } } }
        var hidesName = false { didSet { if hidesName != oldValue { needsDisplay = true } } }
        private var entry: FileEntry?
        private var isGrid = false

        func show(_ entry: FileEntry, isGrid: Bool) {
            (self.entry, self.isGrid) = (entry, isGrid)
            needsDisplay = true
        }

        private static let nameFont = NSFont.systemFont(ofSize: 13.5, weight: .medium)
        private static let tileFont = NSFont.systemFont(ofSize: 12, weight: .medium)
        private static let factFont = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)

        override func paint() {
            guard let entry, let cell = superview as? ShelfCell else { return }
            let middle = NSMutableParagraphStyle()
            middle.lineBreakMode = .byTruncatingMiddle
            middle.alignment = isGrid ? .center : .natural
            let color = entry.isHidden ? skin.name.withAlphaComponent(0.6) : skin.name
            let room = cell.nameRoom
            if !hidesName {
                (entry.name as NSString).draw(with: room, options: [.usesLineFragmentOrigin], attributes: [.font: isGrid ? Self.tileFont : Self.nameFont, .foregroundColor: color, .paragraphStyle: middle])
            }
            let facts = CGRect(x: room.minX, y: isGrid ? 118 : 29, width: room.width, height: 15)
            (entry.note as NSString).draw(with: facts, options: [.usesLineFragmentOrigin], attributes: [.font: Self.factFont, .foregroundColor: skin.faint, .paragraphStyle: middle])
            if showsDots { draw("ellipsis", 13, in: dots) } else if entry.kind == .folder, !isGrid { draw("chevron.right", 10, in: dots) }
        }

        private func draw(_ sign: String, _ size: CGFloat, in room: CGRect) {
            let set = NSImage.SymbolConfiguration(pointSize: size, weight: .semibold).applying(.init(paletteColors: [skin.faint]))
            guard let image = NSImage(systemSymbolName: sign, accessibilityDescription: nil)?.withSymbolConfiguration(set) else { return }
            image.draw(in: CGRect(x: room.midX - image.size.width / 2, y: room.midY - image.size.height / 2, width: image.size.width, height: image.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }
}

/// What is painted once, as a whole, and then only moved. AppKit itself paints a view only as far as it is in sight, so that
/// the name of a line that comes from below would be cut off on its way.
private class PaintedOnce: NSView {
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        layerContentsPlacement = .topLeft
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not from a file") }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Paints it, from its upper left corner.
    func paint() {}

    override func setFrameSize(_ size: NSSize) {
        if size != frame.size { needsDisplay = true }
        super.setFrameSize(size)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsDisplay = true
    }

    override func updateLayer() {
        let scale = window?.backingScaleFactor ?? 2, space = window?.colorSpace?.cgColorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)
        let (width, height) = (Int((bounds.width * scale).rounded(.up)), Int((bounds.height * scale).rounded(.up)))
        let kind = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard width > 0, height > 0, let space, let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: kind
        ) else { return }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        paint()
        NSGraphicsContext.restoreGraphicsState()
        layer?.contents = context.makeImage()
        layer?.contentsScale = scale
    }
}

/// The name of a day, or of a month, over the files of it.
private final class ShelfHead: PaintedOnce {
    var title = "" { didSet { if title != oldValue { needsDisplay = true } } }
    var ink = NSColor.labelColor { didSet { if ink != oldValue { needsDisplay = true } } }

    override func paint() {
        (title as NSString).draw(at: CGPoint(x: 11, y: 12), withAttributes: [.font: NSFont.systemFont(ofSize: 11.5, weight: .semibold), .foregroundColor: ink])
    }
}

/// The field that a name is written in, over the name itself.
private final class ShelfField: NSTextField, NSTextFieldDelegate {
    let id: String
    private let isFolder: Bool
    var done: ((String?) -> Void)?

    init(id: String, name: String, isFolder: Bool, skin: ShelfSkin, isGrid: Bool) {
        (self.id, self.isFolder) = (id, isFolder)
        super.init(frame: .zero)
        stringValue = name
        font = .systemFont(ofSize: isGrid ? 12 : 13.5, weight: .medium)
        alignment = isGrid ? .center : .natural
        (isBordered, isBezeled, drawsBackground) = (false, false, false)
        focusRingType = .none
        textColor = skin.name
        lineBreakMode = .byTruncatingTail
        cell?.isScrollable = true
        cell?.usesSingleLineMode = true
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.cornerCurve = .continuous
        layer?.backgroundColor = NSColor(skin.theme.windowBackground).cgColor
        layer?.borderWidth = 1.5
        layer?.borderColor = Light.violet.layerColor(0.9)
        delegate = self
        setAccessibilityLabel("Name")
    }

    override class var cellClass: AnyClass? { get { Cell.self } set {} }

    /// Its words stand in the middle of its height, and a little in from its edge.
    private final class Cell: NSTextFieldCell {
        private func inner(_ room: NSRect) -> NSRect {
            let high = ceil(font.map { $0.ascender - $0.descender + $0.leading } ?? 16)
            return NSRect(x: room.minX + 4, y: room.midY - high / 2, width: room.width - 8, height: high)
        }

        override func drawingRect(forBounds rect: NSRect) -> NSRect { super.drawingRect(forBounds: inner(rect)) }
        override func edit(withFrame rect: NSRect, in view: NSView, editor: NSText, delegate: Any?, event: NSEvent?) {
            super.edit(withFrame: inner(rect), in: view, editor: editor, delegate: delegate, event: event)
        }
        override func select(withFrame rect: NSRect, in view: NSView, editor: NSText, delegate: Any?, start: Int, length: Int) {
            super.select(withFrame: inner(rect), in: view, editor: editor, delegate: delegate, start: start, length: length)
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not from a file") }

    /// Takes the keys, with the name picked and its ending left as it is. On a line that only comes, it comes along with that.
    func begin(isStill: Bool, comes: Bool) {
        window?.makeFirstResponder(self)
        if comes { layer?.comes(after: 0.1) }
        for (key, color) in isStill || comes ? [] : [("backgroundColor", layer?.backgroundColor), ("borderColor", layer?.borderColor)] {
            let comes = CABasicAnimation(keyPath: key)
            (comes.fromValue, comes.toValue, comes.duration) = (color?.copy(alpha: 0), color, 0.14)
            comes.fillMode = .backwards
            layer?.add(comes, forKey: key)
        }
        let stem = FileNames.parts(of: stringValue, isFolder: isFolder).stem
        currentEditor()?.selectedRange = NSRange(location: 0, length: (stem as NSString).length)
    }

    /// What it stands on, for a layer that goes out over the name.
    func ground() -> CALayer? {
        guard let layer else { return nil }
        let ground = CALayer()
        (ground.frame, ground.zPosition) = (frame, 5)
        (ground.cornerRadius, ground.cornerCurve) = (layer.cornerRadius, layer.cornerCurve)
        (ground.backgroundColor, ground.borderWidth, ground.borderColor) = (layer.backgroundColor, layer.borderWidth, layer.borderColor)
        return ground
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(cancelOperation(_:)): finish(nil)
        case #selector(insertNewline(_:)), #selector(insertTab(_:)): finish(stringValue)
        default: return false
        }
        return true
    }

    /// Whoever clicks elsewhere is done with it.
    func controlTextDidEndEditing(_ notification: Notification) { finish(stringValue) }

    private func finish(_ name: String?) {
        let done = done
        self.done = nil
        done?(name)
    }
}

/// The ground that the lines of one folder stand on: it comes and goes as a whole.
private final class Stage: NSView {
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        layer?.masksToBounds = false
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not from a file") }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func comes(from way: CGFloat) {
        guard let layer else { return }
        layer.moves("opacity", from: 0, to: 1, for: 0.17, after: 0.04)
        if way != 0 { layer.glide(from: way, "position.x", bounce: 0) }
    }

    func goes(to way: CGFloat) {
        guard let layer else { return }
        layer.moves("opacity", from: 1, to: 0, for: 0.09)
        if way != 0 { layer.moves("transform.translation.x", from: 0, to: way, for: 0.12) }
    }
}

extension CALayer {
    /// Goes from one value to another, and stays there for as long as somebody could see it.
    fileprivate func moves(_ what: String, from: CGFloat, to: CGFloat, for seconds: Double, after: Double = 0) {
        let move = CABasicAnimation(keyPath: what)
        (move.fromValue, move.toValue, move.duration) = (from, to, seconds)
        move.beginTime = after == 0 ? 0 : convertTime(CACurrentMediaTime(), from: nil) + after
        move.timingFunction = CAMediaTimingFunction(name: .easeOut)
        // One that comes is as it is from then on. One that goes is taken away.
        (move.fillMode, move.isRemovedOnCompletion) = (.both, to != 0 && what == "opacity")
        add(move, forKey: what)
    }

    /// Goes out of sight where it is.
    fileprivate func goes(then done: @escaping () -> Void) {
        CATransaction.begin()
        CATransaction.setCompletionBlock(done)
        let light = CABasicAnimation(keyPath: "opacity")
        (light.toValue, light.duration, light.fillMode, light.isRemovedOnCompletion) = (0, 0.12, .both, false)
        light.timingFunction = CAMediaTimingFunction(name: .easeOut)
        add(light, forKey: "goes")
        CATransaction.commit()
    }

    /// Comes into sight where it is.
    fileprivate func comes(after: Double = 0) {
        let light = CABasicAnimation(keyPath: "opacity")
        (light.fromValue, light.toValue, light.duration) = (0, 1, 0.22)
        light.beginTime = after == 0 ? 0 : convertTime(CACurrentMediaTime(), from: nil) + after
        light.timingFunction = CAMediaTimingFunction(name: .easeOut)
        light.fillMode = .backwards
        add(light, forKey: "comes")
    }
}
