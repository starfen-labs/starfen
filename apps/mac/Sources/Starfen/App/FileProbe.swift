#if DEMO
import AppKit
import StarfenKit

extension Probe {
    /// What a hand does on the Files page. A name is a part of what a file is called: `files:click|notes|cmd`,
    /// `files:key|down|shift`, `files:rename|notes|new.md`, `files:drop|/a/file|folder`. Each says how it is after.
    static func useFiles(_ rest: String, model: AppModel) async {
        let desk = model.desk
        let fields = rest.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        let (what, with, more) = (fields.first ?? "", fields.count > 1 ? fields[1] : "", fields.count > 2 ? fields[2] : "")
        let named = { (part: String) in part.isEmpty ? nil : desk.rows.first { $0.name == part } ?? desk.rows.first { $0.name.contains(part) } }
        let entry = named(with)
        let shelf = window?.contentView.flatMap { views(of: ShelfView.self, in: $0).first }
        // Never the Mac's own clipboard.
        model.pasteboard = ownPasteboard
        var flags: NSEvent.ModifierFlags = []
        if more.contains("cmd") { flags.insert(.command) }
        if more.contains("shift") { flags.insert(.shift) }
        switch what {
        case "place": desk.open(place: with)
        case "find": desk.find(with)
        case "up": desk.up()
        case "click", "twice":
            guard let entry, let window, let room = shelf?.place(ofRow: entry.id) else { return print("files \(what): “\(with)” isn’t in sight") }
            // The second click of two would open the file in its app. In a folder it must not do anything.
            if what == "twice", entry.kind != .folder { return print("files twice: only on a folder") }
            await press(at: CGPoint(x: room.minX + min(120, room.width / 2), y: room.midY), in: window, flags, times: what == "twice" ? 2 : 1)
        case "key":
            let codes: [String: (UInt16, String)] = [
                "down": (125, "\u{F701}"), "up": (126, "\u{F700}"), "left": (123, "\u{F702}"), "right": (124, "\u{F703}"), "return": (36, "\r"), "esc": (53, "\u{1B}"),
            ]
            let (code, letters) = codes[with] ?? (0, with)
            // ⌘↓ would open a file in its app, and space the system's own look at it.
            guard with != " ", !(with == "down" && flags.contains(.command) && desk.lead?.kind != .folder) else { return print("files key: not in a test") }
            if let window, let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: letters, charactersIgnoringModifiers: letters, isARepeat: false, keyCode: code
            ) { NSApp.sendEvent(event) }
        case "menu":
            // The menu itself would hold everything up until somebody closes it.
            if let entry, !desk.picks.contains(entry.id) { desk.picks.only(entry.id) }
            let menu = entry == nil ? FileMenu.menu(forFolderOf: desk) : FileMenu.menu(for: desk.picked, on: desk)
            print("files menu: " + menu.items.map { $0.isSeparatorItem ? "—" : $0.title + ($0.submenu.map { " (\($0.items.map(\.title).joined(separator: ", ")))" } ?? "") }.joined(separator: " | "))
        case "rename": entry.map { desk.rename($0, to: more) }
        case "write": desk.renaming = entry?.id
        case "folder": desk.makeFolder(holding: with.isEmpty ? [] : desk.picked.map(\.id))
        case "trash": desk.remove(entry.map { [$0] } ?? desk.picked)
        case "undo": desk.takeBack()
        case "move": if let entry, let folder = named(more) { desk.move([entry.id], to: desk.address(of: folder)) }
        case "drop":
            guard let shelf, let window else { return print("files drop: there is no list") }
            ownPasteboard.clearContents()
            ownPasteboard.writeObjects(with.split(separator: ",").map { URL(fileURLWithPath: String($0)) as NSURL })
            let room = named(more).flatMap { shelf.place(ofRow: $0.id) } ?? shelf.convert(shelf.visibleRect, to: nil)
            let drag = Drag(board: ownPasteboard, window: window)
            drag.draggingLocation = CGPoint(x: room.midX, y: more.isEmpty ? room.minY + 12 : room.midY)
            let wants = shelf.draggingEntered(drag)
            print("files drop: wants \(wants == .copy ? "a copy" : "\(wants.rawValue)") · took \(shelf.prepareForDragOperation(drag) && shelf.performDragOperation(drag))")
        case "sort": if let key = FileOrder.Key(rawValue: with) { desk.order = desk.order.turned(to: key) }
        case "grid": desk.look.isGrid.toggle()
        case "hidden": desk.look.showsHidden.toggle()
        case "share": desk.look.share = Double(with) ?? 0.46
        case "link": entry.map { desk.copyLink(to: desk.piece(of: $0)) }
        case "state": break
        default: return print("files: no such step, \(what)")
        }
        try? await Task.sleep(for: .milliseconds(600))
        print("files \(rest): \(desk.spot.path) · \(desk.rows.count) shown \(desk.rows.prefix(24).map(\.name)) · picked \(desk.picked.map(\.name)) · preview \(desk.beside.map(\.entry.name)) · writing \(desk.renaming ?? "-") · says “\(desk.note?.text ?? "")”\(desk.canTakeBack ? " (undo)" : "") · clipboard \(ownPasteboard.string(forType: .string) == nil ? "empty" : "a text")")
        if !desk.groups.isEmpty { print("  under " + desk.groups.map { "\($0.title) (\($0.range.count))" }.joined(separator: ", ")) }
    }

    /// Presses the button of a mouse in a window, as a hand does it, once or twice.
    static func press(at point: CGPoint, in window: NSWindow, _ flags: NSEvent.ModifierFlags = [], times: Int = 1, held: Int = 50) async {
        for time in 1...times {
            for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(
                    with: kind, location: point, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: time, pressure: kind == .leftMouseDown ? 1 : 0
                )
                // The app takes them out of its line of events, as it does with those of a hand.
                if let event { NSApp.postEvent(event, atStart: false) }
                // A hand takes a moment to let go. What waits for a tap doesn't count one that has none.
                try? await Task.sleep(for: .milliseconds(held))
            }
        }
    }

    /// Brings the pointer to a place of a window: each view that watches it is told, as AppKit does with a real one.
    static func hover(at point: CGPoint, in window: NSWindow) {
        let time = ProcessInfo.processInfo.systemUptime, number = window.windowNumber
        func crossing(_ kind: NSEvent.EventType) -> NSEvent? {
            NSEvent.enterExitEvent(with: kind, location: point, modifierFlags: [], timestamp: time, windowNumber: number, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)
        }
        let moved = NSEvent.mouseEvent(
            with: .mouseMoved, location: point, modifierFlags: [], timestamp: time, windowNumber: number, context: nil, eventNumber: 0, clickCount: 0, pressure: 0
        )
        func tell(_ view: NSView) {
            for area in view.trackingAreas {
                guard let owner = area.owner as? NSResponder else { continue }
                if (area.options.contains(.inVisibleRect) ? view.visibleRect : area.rect).contains(view.convert(point, from: nil)) {
                    crossing(.mouseEntered).map(owner.mouseEntered)
                    moved.map(owner.mouseMoved)
                } else {
                    crossing(.mouseExited).map(owner.mouseExited)
                }
            }
            view.subviews.forEach(tell)
        }
        window.contentView.map(tell)
    }

    /// Where the button is held down by `drag`, until `drop`.
    private static var heldAt: CGPoint?

    /// Goes on to a place with the button down. It goes down at the first place that is told.
    static func drag(over way: [CGPoint], in window: NSWindow, for milliseconds: Double) async {
        guard let first = way.first else { return }
        let start = heldAt ?? first, count = max(4, Int(milliseconds / 8))
        if heldAt == nil { tell(.leftMouseDown, at: start, in: window) }
        for (from, to) in zip([start] + way, way) where from != to {
            for step in 1...count {
                let share = Double(step) / Double(count), eased = share * share * (3 - 2 * share)
                tell(.leftMouseDragged, at: CGPoint(x: from.x + (to.x - from.x) * eased, y: from.y + (to.y - from.y) * eased), in: window)
                try? await Task.sleep(for: .milliseconds(8))
            }
        }
        heldAt = way.last
    }

    static func drop(in window: NSWindow) {
        if let heldAt { tell(.leftMouseUp, at: heldAt, in: window) }
        heldAt = nil
    }

    private static func tell(_ kind: NSEvent.EventType, at point: CGPoint, in window: NSWindow) {
        let event = NSEvent.mouseEvent(
            with: kind, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: kind == .leftMouseUp ? 0 : 1
        )
        if let event { NSApp.postEvent(event, atStart: false) }
    }

    /// Two fingers that go sideways over a place, as the system tells the view there.
    static func swipe(sideways points: Double, times: Int, at place: CGPoint, in window: NSWindow, over stage: ColumnsView?) async {
        guard let content = window.contentView, let under = content.hitTest(content.superview?.convert(place, from: nil) ?? place) else { return }
        for index in 0...times {
            let way = index < times ? points : 0
            guard let made = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: Int32(way), wheel3: 0) else { return }
            made.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            made.setIntegerValueField(.scrollWheelEventScrollPhase, value: index == 0 ? 1 : index < times ? 2 : 4)
            if let event = NSEvent(cgEvent: made), stage?.swipe(event, at: place) != true { under.scrollWheel(with: event) }
            try? await Task.sleep(for: .milliseconds(16))
        }
    }

    /// Presses the button at one place of a window, moves to another, and lets go there.
    static func pull(from start: CGPoint, to end: CGPoint, in window: NSWindow, for milliseconds: Double = 100) async {
        // As often as a mouse tells where it is, or a few times on a short way.
        let steps = max(2, Int(milliseconds / 50)), pause = milliseconds > 200 ? 8 : 50
        let count = milliseconds > 200 ? Int(milliseconds / Double(pause)) : steps
        let between = (1...count).map { step in
            let share = Double(step) / Double(count)
            return (NSEvent.EventType.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * share, y: start.y + (end.y - start.y) * share))
        }
        let way = [(NSEvent.EventType.leftMouseDown, start)] + between + [(.leftMouseUp, end)]
        for (kind, point) in way {
            let event = NSEvent.mouseEvent(
                with: kind, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: kind == .leftMouseUp ? 0 : 1
            )
            if let event { NSApp.postEvent(event, atStart: false) }
            try? await Task.sleep(for: .milliseconds(pause))
        }
    }

    /// Looks at files over the window, as a click on them in a talk does: `gallery:/a/file,/another`, or `gallery:next`.
    static func useGallery(_ rest: String, model: AppModel) async {
        switch rest {
        case "next", "back":
            let index = (model.gallery?.index ?? 0) + (rest == "next" ? 1 : -1)
            if model.gallery?.pieces.indices.contains(index) == true { model.gallery?.index = index }
        case "": model.overlay = nil
        case let link where link.hasPrefix("link "):
            // As a click on a link in a text does it: gallery:link map.html:12
            model.look(linked: String(link.dropFirst(5)), place: nil)
        default:
            let paths = rest.split(separator: ",").map(String.init)
            if let first = paths.first { model.look(atFile: first, among: paths) }
        }
        try? await Task.sleep(for: .milliseconds(900))
        print("gallery: \(model.overlay == .preview ? "shows \(model.gallery?.piece.entry.name ?? "-"), \((model.gallery?.index ?? 0) + 1) of \(model.gallery?.pieces.count ?? 0)" : "closed") · word “\(model.word?.text ?? "")”")
    }
}
#endif
