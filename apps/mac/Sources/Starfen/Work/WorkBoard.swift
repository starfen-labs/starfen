import AppKit
import StarfenKit
import SwiftUI

/// All work as the user arranged it: under its folders, what they archived, and which pieces stand side by side.
/// Nothing in it moves unless they move it.
@Observable final class WorkBoard {
    @ObservationIgnored private let _$observationRegistrar = Registrar()
    @ObservationIgnored weak var model: AppModel?

    /// Nil until it is known whether the user did anything to the list yet.
    private(set) var folders: WorkFolders?
    private(set) var columns = WorkColumns()
    /// The folders of which only the head shows.
    private(set) var folded: Set<String> = []
    /// Whether the page shows what isn't in the list, instead of work.
    private(set) var showsHistory = false
    /// What the user is asked before it is done.
    private(set) var asks: WorkAsk?
    private(set) var told: Told?
    /// What just came to its place, and lights up there for a moment.
    private(set) var landed: String?
    private(set) var drag: Drag?
    /// The column that is to come into sight, and how many times that was asked for.
    private(set) var goal: Goal?
    /// Whose card is to light up, since the user came to it from the list, and how many times that was asked for.
    private(set) var called: Goal?
    /// The one that the user answered last, as long as they look at it.
    var answered: String?

    /// Leads to the card of one that waits. Only there it is answered, where all of what it asks can be read.
    func call(_ work: String) {
        answered = nil
        model?.open(work)
        called = Goal(work: work, count: (called?.count ?? 0) + 1)
    }

    /// What was archived just now, with what was open and the columns as they stood before and after. For a few seconds, a
    /// button takes it back.
    struct Told: Equatable, Identifiable {
        let id: Int
        let works: [String], title: String, open: String?
        let before: WorkColumns
        var after = WorkColumns()
        var wasBeside = false
        static let lasts: TimeInterval = 7
    }

    struct Goal: Equatable {
        let work: String, count: Int
    }

    struct Drag: Equatable {
        let held: WorkList.Held
        /// The folder that it is in.
        let folder: String
        /// Whether it was taken from the list. A column is carried by its head, and stays among the columns.
        var isFromList = true
        var aim = WorkList.Aim.home
        /// Whether it was let go of, and is on its way to where it stays.
        var isLanding = false

        var isOnPage: Bool { if case .column = aim { true } else { false } }
    }

    // MARK: The list

    /// All work as it stands now, with what is dragged where it would go.
    var sorted: WorkFolders.Sorted {
        guard let model else { return .init() }
        var shown = folders
        if let drag, drag.aim != .home {
            var tried = folders ?? model.world.usualFolders(unseen: model.unseen)
            switch (drag.held, drag.aim) {
            case (.work(let work), .place(let place)): model.world.sort(&tried) { $0.move(work, to: place, among: $1) }
            case (.folder(let folder), .order(let place)): model.world.sort(&tried) { $0.move(folder: folder, to: place, among: $1) }
            default: break
            }
            shown = tried
        }
        return model.world.sorted(by: shown, unseen: model.unseen, leaving: leaving)
    }

    /// The first of them, for when nothing else says what to look at. So it can't go by what was looked at.
    var first: String? {
        model.flatMap { $0.world.sorted(by: folders, unseen: Set($0.finished), leaving: leaving).folders.first?.works.first }
    }

    func list(_ sorted: WorkFolders.Sorted) -> WorkList { WorkList(sorted, folded: folded, held: drag?.held) }

    /// Those that wait for the user. Who began to wait last stands last, so that nothing moves away under the pointer.
    func waiting(_ works: [Work]) -> [String] {
        let ids = works.map(\.id)
        asked = asked.filter(ids.contains) + ids.reversed().filter { !asked.contains($0) }
        return asked
    }
    @ObservationIgnored private var asked: [String] = []

    /// Does something to the list, and has this Mac and the user's other devices keep it.
    private func sort(_ change: (inout WorkFolders, [Work]) -> Void) {
        guard let model else { return }
        var next = folders ?? model.world.usualFolders(unseen: model.unseen)
        model.world.sort(&next, change)
        guard next != folders else { return }
        withAnimation(Motion.fold) { folders = next }
        keep()
        if isKnown { share?(next.json) }
    }

    func toggle(_ folder: String) {
        withAnimation(Motion.fold) { folded.formSymmetricDifference([folder]) }
        keep()
    }

    private func unfold(_ folder: String?) {
        guard let folder, folded.contains(folder) else { return }
        withAnimation(Motion.fold) { _ = folded.remove(folder) }
        keep()
    }

    /// All work was looked at. What came meanwhile has its place in the list from now on, and what goes on again is back in it.
    func look() {
        guard isWhole, isKnown || folders != nil, let model else { return }
        if !leaving.isEmpty { leaving.formIntersection(model.world.runHere.map(\.id) + model.world.waiting.map(\.id)) }
        sort { [leaving] folders, works in
            folders.bringBack(works, leaving: leaving)
            folders.notice(works, isWhole: true)
        }
        // One of another app that stood there can be over since the last time.
        if model.workView == .beside, standing.works.count < 2 { settle() }
    }

    // MARK: Archived, opened again, and deleted

    /// What was archived at work, and is about to stop.
    @ObservationIgnored private var leaving: Set<String> = []

    /// Takes work out of the list. What is at work is stopped first, once the user said so.
    func archive(_ works: [String], isSure: Bool = false) {
        guard let model else { return }
        let known = works.compactMap(model.world.outline), works = known.map(\.id)
        guard !known.isEmpty else { return }
        if !isSure, let ask = WorkAsk(.archive, known) { return confirm(ask) }
        var note = Told(
            id: (told?.id ?? 0) + 1, works: works, title: known.count == 1 ? known[0].title : "\(known.count) pieces of work",
            open: model.currentOutline.flatMap { works.contains($0.id) ? $0.id : nil }, before: columns, wasBeside: model.workView == .beside
        )
        stop(known.filter(\.isBack).map(\.id))
        // Whoever puts it there saw how it ended.
        model.finished.removeAll(where: works.contains)
        leave(works) { sort { $0.archive(works, among: $1) } }
        note.after = columns
        withAnimation(Motion.spring) { told = note }
        Task {
            try? await Task.sleep(for: .seconds(Told.lasts))
            if told?.id == note.id { withAnimation(Motion.fold) { told = nil } }
        }
    }

    private func stop(_ busy: [String]) {
        guard let model, !busy.isEmpty else { return }
        leaving.formUnion(busy)
        busy.forEach { model.perform(.stop(work: $0)) }
        // One that can't be stopped is in the list again, and still at it.
        Task {
            try? await Task.sleep(for: .seconds(20))
            leaving.subtract(busy)
            look()
        }
    }

    /// Has everything where it was before something was archived. What was stopped stays so.
    func takeBack() {
        guard let told, let model else { return }
        withAnimation(Motion.fold) { self.told = nil }
        sort { folders, _ in folders.takeBack(told.works) }
        told.works.first.map(light)
        if columns == told.after {
            columns = told.before
        } else {
            // The user arranged something else meanwhile, and that stays.
            for (place, work) in told.before.works.enumerated() where told.works.contains(work) { columns.put(work, at: place) }
        }
        if let open = told.open { if showsHistory { model.selectedWork = open } else { model.open(open) } }
        if told.wasBeside, columns == told.before, !showsHistory { turn(to: .beside) }
        keep()
    }

    /// Work that goes makes room for what is next to it, side by side or in the list.
    private func leave(_ works: [String], _ goes: () -> Void) {
        guard let model else { return }
        let gone = Set(works), open = model.currentOutline?.id, wasBeside = model.workView == .beside, before = columns.works, next = sorted.next(after: gone)
        let stood = standing
        goes()
        columns.keep { !gone.contains($0) }
        if let open, gone.contains(open) {
            let at = before.firstIndex(of: open) ?? 0, near = before[at...].first { !gone.contains($0) } ?? before[..<at].last { !gone.contains($0) }
            let to = wasBeside ? near ?? next : next
            last = to
            if let to, !showsHistory { model.look(at: to) } else { model.selectedWork = to }
            if !showsHistory { model.focus = to }
        }
        showsLastAlone(after: stood)
        keep()
    }

    func isArchived(_ work: String) -> Bool { sorted.archived.contains(work) }

    /// What the user opens is in the list from then on, wherever they found it.
    private func bringIn(_ work: String) {
        showsHistory = false
        guard isArchived(work) else { return }
        sort { $0.open(work, among: $1) }
        light(up: work)
    }

    /// Asks once more, over the window.
    private func confirm(_ ask: WorkAsk) {
        asks = ask
        model?.overlay = .sure
    }

    func delete(_ works: [String]) {
        guard let model else { return }
        WorkAsk(.delete, works.compactMap(model.world.outline)).map(confirm)
    }

    /// The user pressed the button that says so.
    func isSure() {
        guard let model, let ask = asks else { return }
        model.overlay = nil
        switch ask.act {
        case .archive: archive(ask.works, isSure: true)
        case .delete:
            let works = ask.works.compactMap(model.world.outline)
            if told?.works.contains(where: ask.works.contains) == true { withAnimation(Motion.fold) { told = nil } }
            leave(ask.works) {
                withAnimation(Motion.fold) { model.world.works.removeAll { ask.works.contains($0.id) } }
                model.finished.removeAll(where: ask.works.contains)
                forget(Set(ask.works))
            }
            model.perform(.delete(works))
        }
    }

    func showHistory(_ isShown: Bool = true) {
        guard showsHistory != isShown, let model else { return }
        withAnimation(Motion.quick) { showsHistory = isShown }
        // The box of the page that is in front takes the keys.
        model.focus = isShown ? nil : model.currentOutline?.id
    }

    // MARK: What is new

    /// The folder that new work is to begin in, while it is asked for. Nil for that of the work that is looked at.
    var beginsIn: String?
    /// The agent that it is to begin with. Nil for the one of that work, too.
    var beginsWith: String?

    /// Asks for new work in a folder.
    func begin(in folder: String) {
        model?.overlay = .newWork
        beginsIn = folder
    }

    /// A piece of work was begun here: it stands on top of its folder, and beside the others if there are several in sight.
    func begin(_ work: String) {
        if model?.workView == .beside { columns.add(work) }
        light(up: work)
    }

    /// It is seen where it stands, and lights up there for a moment.
    private func light(up work: String) {
        unfold(sorted.folder(of: work)?.id)
        landed = work
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            if landed == work { withAnimation(.easeOut(duration: 0.9)) { landed = nil } }
        }
    }

    // MARK: One, or side by side

    /// The one among them that was chosen last.
    @ObservationIgnored private(set) var last: String?

    /// Those that stand side by side and are there. One of another app comes and goes.
    var standing: WorkColumns {
        guard let model else { return columns }
        var shown = columns
        shown.keep { model.world.outline($0) != nil }
        return shown
    }

    /// The same with what is dragged where it would go, beside the one that is alone until then.
    var shown: WorkColumns {
        guard case .work(let work) = drag?.held, case .column(let place) = drag?.aim else { return parting ?? standing }
        var shown = alone ?? standing
        shown.put(work, at: place)
        return shown
    }

    /// The one that has the page to itself. Another one that comes beside it makes two, whatever stood there before.
    private var alone: WorkColumns? {
        guard let model, model.workView == .one else { return nil }
        return WorkColumns([model.currentOutline?.id].compactMap(\.self))
    }

    /// Whether the page shows several side by side: they stand there, or would as soon as the hand lets go.
    var isBeside: Bool { model?.workView == .beside || drag?.isOnPage == true }

    /// What the hand holds over the page. Its place there is empty until then.
    var awaited: String? {
        guard let drag, drag.isOnPage, drag.isFromList, !drag.isLanding, case .work(let work) = drag.held else { return nil }
        return work
    }

    /// Whether something of the list is in the hand, so that its place there is empty.
    func isInHand(_ held: WorkList.Held) -> Bool { drag.map { $0.held == held && $0.isFromList && !$0.isOnPage } ?? false }

    /// Shows a piece of work: alone, or in its column. One without a column takes the place of the one that was chosen last.
    func show(_ work: String) {
        guard let model else { return }
        bringIn(work)
        if model.workView == .beside {
            if columns.place(of: work) == nil {
                if let old = last.flatMap({ columns.place(of: $0) == nil ? nil : $0 }) ?? columns.works.first { columns.replace(old, with: work) } else { columns.add(work) }
                keep()
            }
            reveal(work)
        }
        if columns.place(of: work) != nil { last = work }
        model.selectedWork = work
        // Side by side, the keys may still go to another one.
        if model.workView == .beside { model.focus = work }
    }

    /// The user pressed something in a column. Its box takes the keys, unless something else in it has them.
    func choose(_ work: String, takesKeys: Bool) {
        guard let model, model.workView == .beside, columns.place(of: work) != nil else { return }
        last = work
        if model.selectedWork != work { model.look(at: work) }
        if takesKeys { model.focus = work }
    }

    /// Whether there are more columns than fit on the page.
    private(set) var hasMore = false
    @ObservationIgnored weak var map: MapView?
    func note(hasMore: Bool) { if self.hasMore != hasMore { AfterEvent.run { self.hasMore = hasMore } } }

    /// Whether a piece of work is in sight, though it isn't the one that is looked at.
    func isInSight(_ work: String) -> Bool { model?.workView == .beside && !showsHistory && stage?.isInSight(work) == true }

    func reveal(_ work: String) { goal = Goal(work: work, count: (goal?.count ?? 0) + 1) }

    /// Has a piece of work stand at a place among those in sight. Without one it stands beside the one that is looked at
    /// alone, or at the right end of all.
    func stand(_ work: String, at place: Int? = nil) {
        guard let model else { return }
        bringIn(work)
        if let alone {
            // There is nothing beside itself, so others come.
            guard alone.place(of: work) == nil else { return turn(to: .beside) }
            columns = alone
        }
        if let place { put(work, at: place) } else { columns.add(work) }
        (last, model.workTab) = (work, .chat)
        model.look(at: work)
        model.focus = work
        turn(to: .beside)
        reveal(work)
        keep()
    }

    /// Those of other apps that aren't there right now keep their place among the others.
    private func put(_ work: String, at place: Int) {
        let next = standing.works.filter { $0 != work }[safe: place]
        columns.remove(work)
        columns.put(work, at: next.flatMap(columns.place) ?? columns.works.count)
    }

    /// Closes a column. The work stays in the list.
    func close(_ work: String) {
        guard standing.works.count > 1 else { return }
        let stood = standing, place = stood.place(of: work) ?? 0
        columns.remove(work)
        let left = standing.works
        if model?.currentOutline?.id == work, let next = left[safe: place] ?? left.last {
            last = next
            model?.look(at: next)
            model?.focus = next
        }
        showsLastAlone(after: stood)
        keep()
    }

    /// How they stood before the last one took the page. They go out like that, so that nothing moves behind what comes.
    private var parting: WorkColumns? {
        didSet {
            guard let parting else { return }
            Task {
                try? await Task.sleep(for: .milliseconds(400))
                if self.parting == parting { self.parting = nil }
            }
        }
    }

    /// The last one that is left has the page to itself, without a word from the user.
    private func showsLastAlone(after stood: WorkColumns) {
        guard let model, model.workView == .beside, standing.works.count < 2 else { return }
        if let left = standing.works.first, left != model.currentOutline?.id { if showsHistory { model.selectedWork = left } else { model.look(at: left) } }
        if showsHistory { return model.workView = .one }
        parting = stood
        turn(to: .one, from: stood)
    }

    /// Whether the one that is alone was taken out of several for a while.
    private var leadsBack = false
    /// The same of what a piece of work changed, when it was opened from its column.
    @ObservationIgnored private var changesLeadBack = false
    /// How many the page leads back to.
    var behind: Int {
        guard leadsBack, model?.workView == .one else { return 0 }
        let count = standing.works.count
        return count > 1 ? count : 0
    }

    /// What a piece of work changed takes all of the page.
    func makeWay(for part: WorkTab) {
        changesLeadBack = part == .changes && model?.workView == .beside
        guard changesLeadBack, let model else { return }
        (leadsBack, model.workView) = (true, .one)
    }

    /// From what a piece of work changed back to its talk, in its column if it was opened from there.
    func goBackToTalk() {
        if changesLeadBack, behind > 0 { turn(to: .beside) } else { model?.workTab = .chat }
        changesLeadBack = false
    }

    /// A way from one alone to its column, or back.
    struct Turning: Equatable {
        let work: String, toColumn: Bool, count: Int
        /// All columns, on whichever side of the way they are.
        let among: WorkColumns
    }
    private(set) var turning: Turning?

    /// Goes from one alone to several side by side, or back. The arrangement stays as it was.
    func turn(to view: WorkView, from stood: WorkColumns? = nil) {
        guard let model else { return }
        showHistory(false)
        guard model.workView != view else { return }
        let before = model.currentOutline?.id, wasBeside = isBeside
        if view == .beside {
            parting = nil
            if standing.works.count < 2 {
                // Beside the one that is open stands what goes on, or else what is next in the list.
                let open = model.currentOutline?.id
                let shown = Set(sorted.works), going = model.world.outlines { $0.state.isWorking || $0.state.need != nil }.map(\.id).filter { $0 != open && shown.contains($0) }
                let next = going.isEmpty ? Array(sorted.works.lazy.filter { $0 != open }.prefix(1)) : Array(going.prefix(2))
                columns = WorkColumns([open].compactMap(\.self) + next)
            }
            guard standing.works.count > 1 else { return }
            settle()
            model.currentOutline.map { reveal($0.id) }
            (model.workTab, model.showsTerminal) = (.chat, false)
        }
        // What was dragged there made the page turn already.
        if let before, before == model.currentOutline?.id, columns.place(of: before) != nil, wasBeside != (view == .beside) {
            goes(with: before, toColumn: view == .beside, among: stood ?? standing)
        }
        withAnimation(Motion.spring) { (leadsBack, model.workView) = (view == .one && stood == nil, view) }
        // The box on the other page is another one, and it takes the keys.
        model.focus = model.currentOutline?.id
    }

    private func goes(with work: String, toColumn: Bool, among columns: WorkColumns) {
        turning = Turning(work: work, toColumn: toColumn, count: (turning?.count ?? 0) + 1, among: columns)
    }

    /// Side by side, the one that is looked at stands in a column. Where only one is left, that isn't side by side anymore.
    func settle() {
        guard let model, let open = model.currentOutline?.id else { return }
        let shown = standing.works
        // Before all work is known, the others may still come.
        if shown.count < 2, isWhole { return showsLastAlone(after: standing) }
        guard !shown.contains(open) else { return }
        if let next = last.flatMap({ shown.contains($0) ? $0 : nil }) ?? shown.first { return model.look(at: next) }
        columns.add(open)
        keep()
    }

    // MARK: Kept

    /// Keeps all of this on this Mac, and tells the user's other devices how their work stands.
    @ObservationIgnored var keeps: ((WorkDesk) -> Void)?
    @ObservationIgnored var share: ((JSON) -> Void)?
    @ObservationIgnored private var keeping: Task<Void, Never>?
    /// Whether the server said how the work stands. What is done before that isn't told to it: it may know better.
    @ObservationIgnored private var isKnown = false
    /// Whether all work is known here, to its end.
    @ObservationIgnored var isWhole = false

    func wear(_ desk: WorkDesk) {
        (columns, folded, folders) = (desk.columns, desk.folded, desk.folders)
        model?.workView = desk.isBeside ? .beside : .one
    }

    func keep() {
        guard keeps != nil else { return }
        keeping?.cancel()
        keeping = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard let self, !Task.isCancelled else { return }
            keeps?(WorkDesk(isBeside: model?.workView == .beside, columns: columns, folded: folded, folders: folders))
        }
    }

    /// What another device of the user did.
    func take(_ kept: JSON) {
        isKnown = true
        let next = WorkFolders(kept)
        // What was archived elsewhere while it is open here gives its place to the next one.
        leave(next.archived.filter { !(folders?.archived.contains($0) ?? false) }) { withAnimation(Motion.fold) { folders = next } }
    }

    /// What the server gets that knows nothing of this yet. The first time, that is how the list was all along.
    func begins() -> JSON? {
        guard isWhole, let model else { return nil }
        isKnown = true
        if folders == nil {
            folders = model.world.usualFolders(unseen: model.unseen)
            keep()
        }
        return folders?.json
    }

    /// Work that is gone from the server is gone here.
    func forget(_ gone: Set<String>) {
        columns.keep { !gone.contains($0) || WorkFolders.isPassing($0) }
        if folders != nil { sort { folders, _ in folders.forget(gone) } } else { keep() }
    }

    // MARK: Dragging

    /// The places in the window that something can be dropped on.
    enum Zone: Hashable {
        case list, page
    }

    private struct Press {
        let held: WorkList.Held, isFromList: Bool, at: NSPoint
    }

    private struct There { weak var view: NSView? }

    @ObservationIgnored private var zones: [Zone: There] = [:]
    @ObservationIgnored weak var hand: HandView? {
        didSet {
            guard hand !== oldValue else { return }
            if let follows { NSEvent.removeMonitor(follows) }
            follows = hand == nil ? nil : NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .keyDown]) { [weak self] event in
                self?.follow(event) == true ? nil : event
            }
        }
    }
    /// Where the button went down in the window, until it is let go of.
    @ObservationIgnored private var down: NSPoint?
    @ObservationIgnored weak var stage: ColumnsView?
    @ObservationIgnored private var pressed: Press?
    @ObservationIgnored private var follows: Any?
    @ObservationIgnored private var scrolls: Timer?
    @ObservationIgnored private var point = NSPoint.zero
    /// Whether what was pressed was dragged, so that letting go of it isn't a click.
    @ObservationIgnored private(set) var wasDragged = false
    /// The list as it was drawn last.
    @ObservationIgnored var drawn: WorkList?
    /// How far the list stands from its top while a folder is dragged, so that its head stays under the pointer.
    private(set) var shift: (top: CGFloat, height: CGFloat)?

    func know(_ zone: Zone, _ view: NSView) { zones[zone] = There(view: view) }

    private func view(_ zone: Zone) -> NSView? { zones[zone]?.view.flatMap { $0.window == nil || $0.isHiddenOrHasHiddenAncestor ? nil : $0 } }

    private func isOver(_ zone: Zone, _ point: NSPoint) -> Bool {
        view(zone).map { $0.bounds.contains($0.convert(point, from: nil)) } ?? false
    }

    /// Something is pressed that can be dragged. It is, once the pointer goes a little further with it.
    func press(_ held: WorkList.Held, inList isFromList: Bool = true) {
        guard drag == nil, let down else { return }
        pressed = Press(held: held, isFromList: isFromList, at: down)
    }

    /// Whether an event is only for what is dragged.
    private func follow(_ event: NSEvent) -> Bool {
        switch event.type {
        case .leftMouseDown:
            // The view that is pressed tells of it a little later (`press`).
            (down, pressed) = (event.window === hand?.window ? event.locationInWindow : nil, nil)
            if drag == nil { wasDragged = false }
        case .leftMouseDragged:
            guard let pressed, event.window === hand?.window else { return false }
            if drag == nil {
                guard hypot(event.locationInWindow.x - pressed.at.x, event.locationInWindow.y - pressed.at.y) >= 5 else { return false }
                if pressed.isFromList { lift(pressed) } else { carry(pressed) }
            }
            go(to: event.locationInWindow)
        case .leftMouseUp: letGo()
        case .keyDown where event.keyCode == 53 && drag != nil:
            aims(at: .home)
            letGo()
            return true
        default: break
        }
        return false
    }

    private func lift(_ press: Press) {
        wasDragged = true
        let home = switch press.held {
        case .work(let work): sorted.folder(of: work)?.id ?? ""
        case .folder(let folder): folder
        }
        if case .folder(let folder) = press.held, let list = view(.list), let scroll = list.enclosingScrollView {
            // The others fold, and the one that is held stays where it is.
            let folded = WorkList(sorted, held: press.held), seen = list.convert(scroll.contentView.bounds, from: scroll.contentView)
            let head = folded.place(of: "folder.\(folder)").map { $0.top + $0.height / 2 } ?? 0
            let top = min(max(list.convert(press.at, from: nil).y - head, seen.minY), max(seen.minY, seen.maxY - folded.length))
            shift = (max(0, top), seen.maxY)
        }
        let place = place(of: press.held)
        withAnimation(Motion.fold) { drag = Drag(held: press.held, folder: home) }
        hand?.take(press.held, from: place ?? NSRect(x: press.at.x - 40, y: press.at.y - 23, width: Sidebar.width - 16, height: 46), at: press.at)
        looksAhead()
    }

    /// A column goes along with the hand that has its head, and the others make way for it. There is nothing to do with one alone.
    private func carry(_ press: Press) {
        guard case .work(let work) = press.held, standing.works.count > 1, let place = standing.place(of: work) else { return }
        wasDragged = true
        drag = Drag(held: press.held, folder: "", isFromList: false, aim: .column(place))
        stage?.lift(work, at: press.at)
        looksAhead()
    }

    /// What is near an edge comes into sight for as long as something is held there.
    private func looksAhead() {
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.scroll() } }
        RunLoop.main.add(timer, forMode: .common)
        scrolls = timer
    }

    /// Where something of the list is in the window.
    private func place(of held: WorkList.Held) -> NSRect? {
        let id = switch held {
        case .work(let work): work
        case .folder(let folder): "folder.\(folder)"
        }
        guard let list = view(.list), let at = drawn?.place(of: id) else { return nil }
        return list.convert(NSRect(x: 0, y: at.top, width: list.bounds.width, height: at.height), to: nil)
    }

    private func go(to point: NSPoint) {
        guard let drag else { return }
        self.point = point
        if drag.isFromList { hand?.go(to: point) } else { stage?.carry(to: point) }
        if hand?.window?.isKeyWindow == true { NSCursor.closedHand.set() }
        aims(at: aim(at: point))
    }

    /// One that is looked at alone makes room as soon as another one is held over it, and has the page again once that is gone.
    private func aims(at next: WorkList.Aim) {
        guard let drag, drag.aim != next else { return }
        let before = (isBeside: isBeside, columns: shown)
        withAnimation(Motion.fold) { self.drag?.aim = next }
        guard isBeside != before.isBeside, let open = model?.currentOutline?.id else { return }
        goes(with: open, toColumn: isBeside, among: isBeside ? shown : before.columns)
        if isBeside { reveal(open) }
    }

    private func aim(at point: NSPoint) -> WorkList.Aim {
        guard let drag, let model else { return .home }
        guard case .work(let work) = drag.held else {
            guard case .folder(let folder) = drag.held, let list = view(.list), let lines = drawn else { return .home }
            return .order(lines.order(at: list.convert(point, from: nil).y, holding: folder))
        }
        // A column stays among the others, wherever the hand goes with it.
        if !drag.isFromList { return stage?.place(of: work).map(WorkList.Aim.column) ?? drag.aim }
        if isOver(.page, point), let page = view(.page) {
            guard !showsHistory else { return .home }
            if isBeside, let stage, !stage.isHiddenOrHasHiddenAncestor { return .column(stage.spot(at: point, holding: work, among: shown)) }
            // Over one alone it is the side where the hand is.
            guard let open = model.currentOutline?.id, open != work else { return .home }
            return .column(page.convert(point, from: nil).x > page.bounds.midX ? 1 : 0)
        }
        guard let list = view(.list), let lines = drawn, list.enclosingScrollView.map({ $0.bounds.contains($0.convert(point, from: nil)) }) ?? true else { return .home }
        return lines.aim(at: list.convert(point, from: nil).y, holding: work, in: drag.folder)
    }

    private func scroll() {
        guard let drag, !drag.isLanding else { return }
        var isMoved = false
        if drag.isFromList, let list = view(.list), let scroll = list.enclosingScrollView {
            let clip = scroll.contentView, at = clip.convert(point, from: nil), seen = clip.bounds, near: CGFloat = 30
            if at.x >= seen.minX, at.x <= seen.maxX {
                let way = at.y < seen.minY + near ? -1.0 : at.y > seen.maxY - near ? 1 : 0
                let far = max(0, (scroll.documentView?.frame.height ?? 0) - seen.height), y = min(max(0, seen.minY + way * 6), far)
                // Only as long as it is held at the list, and not over what is above it or below.
                if way != 0, y != seen.minY, at.y > seen.minY - 16, at.y < seen.maxY + 16 {
                    clip.scroll(to: NSPoint(x: seen.minX, y: y))
                    scroll.reflectScrolledClipView(clip)
                    isMoved = true
                }
            }
        }
        if case .work = drag.held, isBeside, isOver(.page, point) || !drag.isFromList, stage?.scrolls(at: point) == true { isMoved = true }
        if isMoved { go(to: point) }
    }

    private func letGo() {
        scrolls?.invalidate()
        (scrolls, pressed, down) = (nil, nil, nil)
        guard let drag, !drag.isLanding else { return }
        if hand?.window?.isKeyWindow == true { NSCursor.arrow.set() }
        // The click that ends with this comes to the views after it.
        AfterEvent.run { self.wasDragged = false }
        guard drag.isFromList else { return putDown(drag) }
        drop(drag)
        // What stands on the page now is no line of the list that moved.
        withAnimation(Motion.fold) { self.drag = Drag(held: drag.held, folder: drag.folder, aim: drag.isOnPage ? drag.aim : .home, isLanding: true) }
        drawn = list(sorted)
        let place = if drag.isOnPage, case .work(let work) = drag.held { stage?.head(of: work) } else { place(of: drag.held) ?? place(of: .folder(drag.folder)) }
        hand?.land(at: place) { [weak self] in
            guard let self else { return }
            withAnimation(Motion.fold) { (self.drag, self.shift) = (nil, nil) }
        }
    }

    /// Does what the place says that it was dropped on.
    private func drop(_ drag: Drag) {
        switch (drag.held, drag.aim) {
        case (.folder(let folder), .order(let place)): sort { $0.move(folder: folder, to: place, among: $1) }
        case (.work(let work), .place(let place)): sort { $0.move(work, to: place, among: $1) }
        case (.work(let work), .column(let place)): stand(work, at: place)
        default: break
        }
    }

    /// The hand let go of a column: it glides to the place that the others made for it.
    private func putDown(_ drag: Drag) {
        if case .work(let work) = drag.held, case .column(let place) = drag.aim {
            put(work, at: place)
            keep()
        }
        self.drag = nil
        stage?.putDown()
    }
}

/// Tells the board where in the window a place is that something can be dropped on.
struct DropZone: NSViewRepresentable {
    let zone: WorkBoard.Zone
    @Environment(AppModel.self) private var model

    final class Ground: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Ground { Ground() }
    func updateNSView(_ view: Ground, context: Context) { model.board.know(zone, view) }
}

/// Over all of the window: a copy of what the user drags, under the pointer.
struct HandStage: NSViewRepresentable {
    @Environment(AppModel.self) private var model
    @Environment(\.chrome) private var chrome

    func makeNSView(context: Context) -> HandView { HandView() }

    func updateNSView(_ view: HandView, context: Context) {
        let (model, chrome) = (model, chrome)
        view.make = { held in
            AnyView(Surrounded(place: model.place, model: model, chrome: chrome, isPicture: false, content: AnyView(HeldCopy(held: held))))
        }
        model.board.hand = view
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: HandView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 1010, height: 700))
    }
}

final class HandView: NSView {
    /// The room around the copy, for its shadow and for the words under it.
    static let air: CGFloat = 48
    fileprivate var make: (WorkList.Held) -> AnyView = { _ in AnyView(EmptyView()) }
    private var copy: OwnHost?
    /// From the pointer to the corner of the copy.
    private var grip = CGSize.zero

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func take(_ held: WorkList.Held, from place: NSRect, at point: NSPoint) {
        copy?.removeFromSuperview()
        let host = OwnHost(rootView: make(held)), room = convert(place, from: nil).insetBy(dx: -Self.air, dy: -Self.air), at = convert(point, from: nil)
        host.frame = room
        grip = CGSize(width: room.minX - at.x, height: room.minY - at.y)
        addSubview(host)
        copy = host
    }

    func go(to point: NSPoint) {
        let at = convert(point, from: nil)
        copy?.setFrameOrigin(NSPoint(x: at.x + grip.width, y: at.y + grip.height))
    }

    /// The copy glides to where the thing itself is from now on, or goes out where it is, if that is no line of the list.
    func land(at place: NSRect?, then done: @escaping () -> Void) {
        guard let copy, let layer = copy.layer else { return done() }
        self.copy = nil
        if let place {
            let was = layer.frame
            copy.setFrameOrigin(convert(place, from: nil).insetBy(dx: -Self.air, dy: -Self.air).origin)
            layer.glide(from: was.minX - layer.frame.minX, "position.x", lasting: 0.26, bounce: 0)
            layer.glide(from: was.minY - layer.frame.minY, "position.y", lasting: 0.26, bounce: 0)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (place == nil ? 0 : 0.26)) {
            done()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.14
                copy.animator().alphaValue = 0
            } completionHandler: { MainActor.assumeIsolated { copy.removeFromSuperview() } }
        }
    }
}
