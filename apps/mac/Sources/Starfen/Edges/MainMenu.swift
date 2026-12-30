import AppKit
import StarfenKit
import SwiftUI

/// The menu bar's menus: everything the window can do has a place here, and a key.
@MainActor final class MainMenu: NSObject, NSMenuItemValidation {
    static let shared = MainMenu()

    private var model: AppModel? { AppDelegate.shared?.model }

    func install() {
        let main = NSMenu()
        main.addItem(submenu("Starfen", [
            item("About Starfen", #selector(about)),
            .separator(),
            item("Settings…", #selector(machine), ","),
            item("Where Starfen Runs…", #selector(changeHome)),
            .separator(),
            item("Hide Starfen", #selector(NSApplication.hide(_:)), "h", by: .app),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option], by: .app),
            item("Show All", #selector(NSApplication.unhideAllApplications(_:)), by: .app),
            .separator(),
            item("Quit Starfen", #selector(NSApplication.terminate(_:)), "q", by: .app),
        ]))
        main.addItem(submenu("File", [
            item("New Work…", #selector(newWork), "n"),
            item("Ask the Personal Agent…", #selector(ask), " ", [.option]),
            item("Ask on the Side", #selector(askAside), "b"),
            .separator(),
            item("Put Files in Shared…", #selector(share), "o"),
            item("New Folder", #selector(newFolder), "n", [.command, .shift]),
            .separator(),
            item("Close", #selector(NSWindow.performClose(_:)), "w", by: .keys),
        ]))
        main.addItem(submenu("Edit", [
            item("Undo", Selector(("undo:")), "z", by: .keys),
            item("Redo", Selector(("redo:")), "z", [.command, .shift], by: .keys),
            .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x", by: .keys),
            item("Copy", #selector(NSText.copy(_:)), "c", by: .keys),
            item("Paste", #selector(NSText.paste(_:)), "v", by: .keys),
            item("Paste and Match Style", #selector(NSTextView.pasteAsPlainText(_:)), "v", [.command, .option, .shift], by: .keys),
            item("Delete", #selector(NSText.delete(_:)), by: .keys),
            item("Select All", #selector(NSText.selectAll(_:)), "a", by: .keys),
            .separator(),
            item("Find…", #selector(search), "k"),
            alsoKey("f", #selector(search)),
        ]))
        main.addItem(submenu("View", [
            item("Fen", #selector(showFen), "1"),
            item("Work", #selector(showWork), "2"),
            item("Files", #selector(showFiles), "3"),
            .separator(),
            item("Next", #selector(next), "]", [.command, .shift]),
            item("Previous", #selector(previous), "[", [.command, .shift]),
            item("Next Column", #selector(nextColumn), Self.right, [.command, .option]),
            item("Previous Column", #selector(previousColumn), Self.left, [.command, .option]),
            item("Next That Needs You", #selector(nextWaiting), "g"),
            item("Previous That Needs You", #selector(previousWaiting), "g", [.command, .shift]),
            item("Write Here", #selector(writeHere), "l"),
            .separator(),
            item("Sky", #selector(sky), "0"),
            item("One at a Time", #selector(one), "1", [.command, .option]),
            item("Side by Side", #selector(beside), "2", [.command, .option]),
            item("History", #selector(history), "y"),
            .separator(),
            item("Show Sidebar", #selector(sidebar), "s", [.command, .control]),
            .separator(),
            item("Night", #selector(night)),
            item("Day", #selector(day)),
            item("Like the Mac", #selector(asSystem)),
            .separator(),
            item("Show the Personal Agent by Its Emoji", #selector(plainLook)),
            .separator(),
            item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control], by: .keys),
        ]))
        main.addItem(submenu("Work", [
            item("Allow", #selector(allow), "\r"),
            item("Deny", #selector(deny), "d", [.command, .shift]),
            item("Stop", #selector(stop), "."),
            .separator(),
            item("How It Goes On…", #selector(session), "i"),
            item("Rename…", #selector(rename)),
            item("What It Changed", #selector(changes), "d"),
            item("Show What Runs", #selector(terminal), "j"),
            .separator(),
            item("Archive", #selector(archive), "\u{8}"),
            item("Delete…", #selector(deleteWork)),
            .separator(),
            item("Take Over Its Computer", #selector(turn), "t"),
        ]))
        let window = submenu("Window", [
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m", by: .keys),
            item("Zoom", #selector(NSWindow.performZoom(_:)), by: .keys),
            .separator(),
            item("Starfen", #selector(showMain), "0", [.command, .shift]),
            .separator(),
            item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:)), by: .app),
        ])
        main.addItem(window)
        NSApp.windowsMenu = window.submenu
        NSApp.mainMenu = main
    }

    private func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: title)
        items.forEach(menu.addItem)
        holder.submenu = menu
        return holder
    }

    /// Who does what an item says: this menu, the whole app, or whoever has the keys, such as the box that is typed in.
    private enum Doer { case menu, app, keys }

    private func item(_ title: String, _ action: Selector, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = [.command], by doer: Doer = .menu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        switch doer {
        case .menu: item.target = self
        case .app: item.target = NSApp
        case .keys: item.target = nil
        }
        return item
    }

    /// The arrow keys, as a menu takes them.
    private static let left = String(UnicodeScalar(NSLeftArrowFunctionKey).map(Character.init) ?? " ")
    private static let right = String(UnicodeScalar(NSRightArrowFunctionKey).map(Character.init) ?? " ")

    /// A key that does the same as an item with another one, without a line of its own.
    private func alsoKey(_ key: String, _ action: Selector) -> NSMenuItem {
        let also = item("", action, key)
        also.isHidden = true
        also.allowsKeyEquivalentWhenHidden = true
        return also
    }

    /// What there is to do while the first pages lie over the window: everything else is on the pages under them.
    private static let beforeAll = [#selector(about), #selector(changeHome), #selector(showMain), #selector(night), #selector(day), #selector(asSystem)]

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let model else { return false }
        if model.arrival != nil, !Self.beforeAll.contains(where: { $0 == item.action }) { return false }
        let personal = model.world.personal.name
        switch item.action {
        case #selector(ask):
            item.title = "Ask \(personal)…"
        case #selector(askAside):
            return model.boxInSight != nil
        case #selector(showFen):
            item.title = personal
            item.state = model.tab == .fen ? .on : .off
        case #selector(showWork):
            item.state = model.tab == .work ? .on : .off
        case #selector(showFiles):
            item.state = model.tab == .files ? .on : .off
        case #selector(newFolder):
            return model.tab == .files && model.overlay == nil && model.desk.rights.contains(.change)
        case #selector(next), #selector(previous):
            // What a place has in a row: the Personal Agent's pages, the pieces of work, the places of Files, the pages of Settings.
            let isBack = item.action == #selector(previous), isSettings = model.overlay == .machine
            let what = isSettings ? "Page" : [.fen: "Page", .work: "Work", .files: "Place"][model.tab] ?? "Page"
            item.title = "\(isBack ? "Previous" : "Next") \(what)"
            guard model.overlay == nil else { return isSettings }
            switch model.tab {
            case .fen: return true
            case .work: return model.board.list(model.board.sorted).works.count > 1
            case .files: return model.world.files.places.count > 1
            }
        case #selector(nextColumn), #selector(previousColumn):
            return isOnPage(nil, alone: false) && model.workView == .beside && model.board.standing.works.count > 1
        case #selector(nextWaiting), #selector(previousWaiting):
            return !model.world.waiting.isEmpty
        case #selector(writeHere):
            return model.overlay == nil && model.boxInSight != nil
        case #selector(one):
            item.state = model.workView == .one && !model.board.showsHistory ? .on : .off
        case #selector(beside):
            item.state = model.workView == .beside && !model.board.showsHistory ? .on : .off
            return model.world.hasSeveral
        case #selector(history):
            item.state = model.tab == .work && model.board.showsHistory ? .on : .off
        case #selector(sidebar):
            item.title = model.isSidebarHidden ? "Show Sidebar" : "Hide Sidebar"
        case #selector(night):
            item.state = model.appearance.mode == .night ? .on : .off
        case #selector(day):
            item.state = model.appearance.mode == .day ? .on : .off
        case #selector(asSystem):
            item.state = model.appearance.mode == .system ? .on : .off
        case #selector(plainLook):
            // The look is the agent's own to draw. All the user does here is take it off again.
            item.title = "Show \(personal) by Its Emoji"
            return model.looks.look != nil
        case #selector(allow), #selector(deny):
            return model.waitingApproval != nil
        case #selector(stop):
            return isInWork && model.currentWork?.state.isWorking ?? false
        case #selector(session), #selector(rename):
            return isInWork && model.currentWork != nil
        case #selector(changes):
            item.state = isOnPage(.changes) ? .on : .off
            return isInWork && (model.currentWork.map { !$0.changes.isEmpty } ?? false || isOnPage(.changes))
        case #selector(terminal):
            // With the Personal Agent, what runs behind the talk is its computer.
            if showsItsScreen {
                item.title = model.overlay == .screen ? "Hide \(personal)’s Computer" : "Show \(personal)’s Computer"
                return true
            }
            item.title = isOnPage(nil, alone: false) && model.showsTerminal ? "Hide What Runs" : "Show What Runs"
            return isInWork && model.currentWork != nil
        case #selector(archive):
            // In a box, the same keys take the words of a line away, also while they are held.
            return isOnPage(nil, alone: false) && !AppDelegate.hasWords && NSApp.currentEvent.map { $0.type != .keyDown || !$0.isARepeat } ?? true
        case #selector(deleteWork):
            return isOnPage(nil, alone: false) && model.currentOutline?.elsewhere == nil
        case #selector(turn):
            guard let computer = model.world.computer, computer.isOn else { return false }
            item.title = computer.turn == .agent ? "Take Over \(personal)’s Computer" : "Give \(personal) Its Computer Back"
        default:
            break
        }
        return true
    }

    /// Whether the key for what runs is about the Personal Agent's computer: over its pages, but for the one with the screen itself.
    private var showsItsScreen: Bool {
        guard let model, model.world.computer != nil else { return false }
        return model.overlay == .screen || (model.overlay == nil && model.tab == .fen && model.fenView != .computer)
    }

    /// Whether the window shows the place of the work. What is about one piece of work does nothing from another place:
    /// nobody stops or opens what they don't see.
    private var isInWork: Bool { model.map { $0.tab == .work && ($0.overlay == nil || $0.overlay == .session) } ?? false }

    /// Whether a piece of work is what the window shows, and this side of it.
    private func isOnPage(_ part: WorkTab?, alone: Bool = true) -> Bool {
        guard let model, model.tab == .work, !model.board.showsHistory, model.overlay == nil, model.currentOutline != nil else { return false }
        return !alone || model.workView == .one && part.map { $0 == model.workTab } ?? true
    }

    @objc private func about() {
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "Starfen",
            .credits: NSAttributedString(string: "An Open Agent Environment: the place your agents run in, on your own computer."),
        ])
    }

    @objc private func showMain() { AppDelegate.shared?.showMain() }
    @objc private func changeHome() { AppDelegate.shared?.changeHome() }

    private func front(_ change: (AppModel) -> Void) {
        guard let model else { return }
        AppDelegate.shared?.showMain()
        change(model)
    }

    @objc private func machine() { front { $0.overlay = $0.overlay == .machine ? nil : .machine } }
    @objc private func newWork() { front { $0.overlay = .newWork } }
    @objc private func search() { front { $0.overlay = $0.overlay == .search ? nil : .search } }
    @objc private func sky() { front { $0.overlay = $0.overlay == .sky ? nil : .sky } }
    @objc private func session() { front { $0.tab = .work; $0.board.showHistory(false); $0.overlay = .session } }
    @objc private func showFen() { go(to: .fen) }
    @objc private func showWork() { go(to: .work) }
    @objc private func showFiles() { front { $0.overlay = nil; $0.tab = .files } }
    @objc private func one() { front { $0.overlay = nil; $0.tab = .work; $0.board.turn(to: .one) } }
    @objc private func beside() { front { $0.overlay = nil; $0.tab = .work; $0.board.turn(to: .beside) } }

    /// Goes to a place with a talk, and has its box take the keys. Whoever is there already comes to where it begins:
    /// the talk itself, whatever page of the place they had left open.
    private func go(to tab: Tab) {
        front { model in
            let isThere = model.tab == tab && model.overlay == nil
            model.overlay = nil
            model.tab = tab
            if tab == .fen {
                if isThere, model.fenView != .today { withAnimation(Motion.quick) { model.fenView = .today } }
                if model.fenView == .today { model.focus = AppModel.fenBox }
            } else {
                if isThere {
                    model.board.showHistory(false)
                    model.workTab = .chat
                }
                if !model.board.showsHistory, model.workTab == .chat { self.giveKeys(to: model.currentOutline) }
            }
        }
    }

    /// The box of a piece of work takes the keys. One that runs outside of Starfen has none.
    private func giveKeys(to work: Work?) {
        guard let work, work.elsewhere == nil else { return }
        model?.focus = work.id
    }

    @objc private func next() { step(back: false) }
    @objc private func previous() { step(back: true) }

    /// To the next of what the place in front has in a row, and around the ends: a page of Settings or of the Personal
    /// Agent's place, a piece of work in the list, a place of Files.
    private func step(back: Bool) {
        front { model in
            if model.overlay == .machine {
                let pages = SettingsTab.allCases.map(\.rawValue)
                guard let page = WorkList.next(after: model.settingsTab.rawValue, in: pages, back: back).flatMap(SettingsTab.init) else { return }
                withAnimation(Motion.quick) { model.settingsTab = page }
                return
            }
            guard model.overlay == nil else { return }
            if model.tab == .files {
                let files = model.world.files
                guard let place = WorkList.next(after: files.place, in: files.places.map(\.id), back: back), place != files.place else { return }
                model.desk.open(place: place)
            } else if model.tab == .fen {
                let pages = FenView.allCases, place = pages.firstIndex(of: model.fenView) ?? 0
                let page = pages[(place + (back ? pages.count - 1 : 1)) % pages.count]
                withAnimation(Motion.quick) { model.fenView = page }
                if page == .today { model.focus = AppModel.fenBox }
            } else if model.tab == .work {
                let current = model.board.showsHistory ? nil : model.currentOutline?.id
                guard let work = model.board.list(model.board.sorted).work(after: current, back: back) else { return }
                model.open(work)
                self.giveKeys(to: model.world.outline(work))
            }
        }
    }

    @objc private func nextColumn() { column(back: false) }
    @objc private func previousColumn() { column(back: true) }

    /// To the column beside the one that is looked at. At an end it stays there.
    private func column(back: Bool) {
        guard let model, let current = model.currentOutline?.id else { return }
        let columns = model.board.standing.works
        guard let place = columns.firstIndex(of: current), columns.indices.contains(place + (back ? -1 : 1)) else { return }
        let work = columns[place + (back ? -1 : 1)]
        model.board.choose(work, takesKeys: true)
        model.board.reveal(work)
    }

    @objc private func nextWaiting() { waiting(back: false) }
    @objc private func previousWaiting() { waiting(back: true) }

    /// To the card of the next piece of work that needs the user, in the order of the list.
    private func waiting(back: Bool) {
        front { model in
            let all = model.board.waiting(model.world.waiting)
            let current = model.tab == .work && !model.board.showsHistory ? model.currentOutline?.id : nil
            guard let work = WorkList.next(after: current, in: all, back: back) else { return }
            model.overlay = nil
            model.board.call(work)
            self.giveKeys(to: model.world.outline(work))
        }
    }

    @objc private func writeHere() {
        guard let model, model.overlay == nil, let box = model.boxInSight else { return }
        model.focus = box
    }
    @objc private func history() { front { $0.overlay = nil; $0.board.showHistory($0.tab != .work || !$0.board.showsHistory); $0.tab = .work } }
    @objc private func sidebar() { model?.toggleSidebar() }

    @objc private func ask() {
        guard let model else { return }
        AskPanelHost.shared.toggle(model: model)
    }

    @objc private func askAside() {
        guard let model, let box = model.boxInSight else { return }
        model.openAside(in: box)
    }

    @objc private func share() {
        guard model != nil else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Share"
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        front { $0.desk.share(panel.urls) }
    }

    @objc private func newFolder() { front { $0.desk.makeFolder() } }

    @objc private func night() { set(.night) }
    @objc private func day() { set(.day) }

    private func set(_ sky: Sky) {
        model?.choose(sky == .night ? .night : .day)
    }

    @objc private func plainLook() { model?.looks.takeOff() }

    @objc private func asSystem() { model?.choose(.system) }

    @objc private func allow() {
        guard let model, let (work, approval) = model.waitingApproval else { return }
        // Nobody says yes to what they don't see: the first press leads to the card.
        guard model.isLookingAt(work.id) else { return model.board.call(work.id) }
        model.perform(.allow(work: work.id, need: approval.id, always: false))
    }

    @objc private func deny() {
        guard let model, let (work, approval) = model.waitingApproval else { return }
        guard model.isLookingAt(work.id) else { return model.board.call(work.id) }
        model.perform(.deny(work: work.id, need: approval.id))
    }

    @objc private func stop() {
        guard let model, let work = model.currentWork else { return }
        model.perform(.stop(work: work.id))
    }

    @objc private func rename() {
        guard let work = model?.currentWork?.id else { return }
        front { $0.startRenaming(work) }
    }

    // Both of these go back to what was there when they are asked for again.
    @objc private func changes() {
        guard let work = model?.currentWork?.id else { return }
        let isShown = isOnPage(.changes)
        front {
            $0.overlay = nil
            $0.open(work, showing: isShown ? .chat : .changes)
        }
    }

    @objc private func terminal() {
        if showsItsScreen {
            return front { model in
                if model.overlay == .screen { model.overlay = nil } else { model.showScreen() }
            }
        }
        guard let work = model?.currentWork?.id else { return }
        let isShown = isOnPage(nil, alone: false) && model?.workTab == .chat && model?.showsTerminal == true
        front { model in
            model.overlay = nil
            if !model.isLookingAt(work) { model.open(work) }
            model.workTab = .chat
            model.showsTerminal = !isShown
        }
    }

    @objc private func archive() {
        guard let model, let work = model.currentOutline?.id else { return }
        model.board.archive([work])
    }

    @objc private func deleteWork() {
        guard let model, let work = model.currentOutline?.id else { return }
        model.board.delete([work])
    }

    @objc private func turn() {
        model?.pressTurn()
    }
}

extension AppModel {
    /// The yes that is waited for: of the open work if it waits, else of the one that waits longest.
    var waitingApproval: (Work, Approval)? {
        if let work = currentWork, case .needsYou(.approval(let approval)) = work.state { return (work, approval) }
        let waiting = world.works.compactMap { work -> (Work, Approval)? in
            if case .needsYou(.approval(let approval)) = work.state { return (work, approval) }
            return nil
        }
        return waiting.min { $0.1.since < $1.1.since }
    }
}
