import AppKit
import StarfenKit
import SwiftUI
import UniformTypeIdentifiers

/// What can be done with files, as the Mac's own menu: under a right click, under the dots of a line, and in the preview.
enum FileMenu {
    /// What a line of a menu does. The line keeps it, since it only names its target.
    private final class Act: NSObject {
        private let act: () -> Void
        init(_ act: @escaping () -> Void) { self.act = act }
        @objc func run() { act() }
    }

    private static func line(_ title: String, _ symbol: String? = nil, _ key: String = "", _ flags: NSEvent.ModifierFlags = [], isOn: Bool = false, act: @escaping () -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(Act.run), keyEquivalent: key)
        let act = Act(act)
        (item.target, item.representedObject) = (act, act)
        item.keyEquivalentModifierMask = flags
        item.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        item.state = isOn ? .on : .off
        return item
    }

    /// For files of the list. The keys that are told beside each are those of the list itself.
    static func menu(for entries: [FileEntry], on desk: FileDesk) -> NSMenu {
        let pieces = entries.map(desk.piece(of:))
        let menu = NSMenu()
        menu.autoenablesItems = false
        guard let first = pieces.first else { return menu }
        let isFolder = pieces.count == 1 && first.entry.kind == .folder
        if isFolder {
            menu.addItem(line("Open", "folder", String(UnicodeScalar(NSDownArrowFunctionKey)!), .command) { desk.open(folder: first.entry.name) })
        }
        add(use: pieces, to: menu, on: desk)
        if desk.rights.contains(.change) {
            menu.addItem(.separator())
            if entries.count == 1 {
                menu.addItem(line("Rename", "pencil", "\r") { desk.renaming = entries[0].id })
            }
            menu.addItem(line(entries.count == 1 ? "New folder with it" : "New folder with \(entries.count) items", "folder.badge.plus") { desk.makeFolder(holding: entries.map(\.id)) })
        }
        if desk.rights.contains(.remove) {
            menu.addItem(.separator())
            menu.addItem(line(desk.removes(pieces), "trash", String(UnicodeScalar(NSBackspaceCharacter)!), .command) { desk.remove(entries) })
        }
        return menu
    }

    /// For the file that shows itself, in the list's preview or over a talk.
    static func menu(for piece: Showpiece, on desk: FileDesk, isInList: Bool) -> NSMenu {
        if isInList { return menu(for: [piece.entry], on: desk) }
        let menu = NSMenu()
        menu.autoenablesItems = false
        add(use: [piece], to: menu, on: desk)
        if !piece.address.isEmpty, let model = desk.model {
            menu.addItem(line("Show in Files", "folder") {
                (model.overlay, model.tab) = (nil, .files)
                desk.find(piece.address)
            })
        }
        return menu
    }

    /// What can be done with any file, wherever it is looked at.
    private static func add(use pieces: [Showpiece], to menu: NSMenu, on desk: FileDesk) {
        guard let model = desk.model else { return }
        let files = pieces.filter { $0.entry.kind != .folder }
        if files.count == pieces.count {
            menu.addItem(line(files.count == 1 ? opens(files[0].entry) : "Open", "arrow.up.forward.app", String(UnicodeScalar(NSDownArrowFunctionKey)!), .command) { desk.openInApp(files) })
        }
        if pieces.allSatisfy(desk.isHere) {
            menu.addItem(line("Show in Finder", "macwindow") { desk.showInFinder(pieces) })
        }
        if files.count == pieces.count {
            let give = NSMenuItem(title: "Give to", action: nil, keyEquivalent: "")
            give.image = NSImage(systemSymbolName: "arrowshape.turn.up.right", accessibilityDescription: nil)
            give.submenu = agents(model) { desk.give(files, to: $0) }
            menu.addItem(give)
        }
        if pieces.count == 1, !pieces[0].address.isEmpty {
            menu.addItem(line("Copy link", "link") { desk.copyLink(to: pieces[0]) })
        }
    }

    /// Who can be given a file: the Personal Agent, what is worked on, and new work for each agent that is on.
    static func agents(_ model: AppModel, _ give: @escaping (DropPlace) -> Void) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(line(model.world.personal.name) { give(.personal) })
        let works = model.world.works.filter { $0.elsewhere == nil }.prefix(5)
        if !works.isEmpty {
            menu.addItem(.separator())
            for work in works { menu.addItem(line(work.title.clipped(40)) { give(.work(work.id)) }) }
        }
        let agents = model.world.agents.filter(\.isOn)
        if !agents.isEmpty {
            menu.addItem(.separator())
            for agent in agents { menu.addItem(line("New work for \(agent.name)") { give(.agent(agent.id)) }) }
        }
        return menu
    }

    /// For the open folder itself.
    static func menu(forFolderOf desk: FileDesk) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        if desk.rights.contains(.change) {
            menu.addItem(line("New folder", "folder.badge.plus", "n", [.command, .shift]) { desk.makeFolder() })
        }
        if desk.rights.contains(.add) {
            menu.addItem(line("Add files…", "plus") { desk.choose() })
            menu.addItem(.separator())
        }
        addLooks(to: menu, on: desk)
        return menu
    }

    /// How the list is ordered, and what it shows.
    static func looks(_ desk: FileDesk) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        addLooks(to: menu, on: desk)
        return menu
    }

    private static func addLooks(to menu: NSMenu, on desk: FileDesk) {
        menu.addItem(.sectionHeader(title: "Sort by"))
        for key in FileOrder.Key.allCases {
            menu.addItem(line(key.title, isOn: desk.order.key == key) { desk.order = desk.order.turned(to: key) })
        }
        menu.addItem(.separator())
        menu.addItem(line("Upside down", isOn: desk.order.isReversed) { desk.order = desk.order.turned(to: desk.order.key) })
        menu.addItem(line("Hidden files", nil, ".", [.command, .shift], isOn: desk.look.showsHidden) { desk.look.showsHidden.toggle() })
    }

    /// The button that opens a file, with the name of the app that will.
    static func opens(_ entry: FileEntry) -> String { app(for: entry).map { "Open in \($0)" } ?? "Open" }

    private static var apps: [String: String?] = [:]

    /// The app that this Mac opens a kind of file with.
    static func app(for entry: FileEntry) -> String? {
        if let known = apps[entry.ending] { return known }
        let name = UTType(filenameExtension: entry.ending)
            .flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) }
            .map { FileManager.default.displayName(atPath: $0.path).replacing(/\.app$/, with: "") }
        apps[entry.ending] = .some(name)
        return name
    }
}

/// A button that opens a menu of the Mac's own under itself.
struct MenuButton<Label: View>: View {
    let help: String
    let menu: () -> NSMenu
    @ViewBuilder var label: Label
    @State private var spot = WindowSpot()

    var body: some View {
        Button {
            guard let view = spot.view else { return }
            menu().popUp(positioning: nil, at: NSPoint(x: 0, y: view.bounds.height + 6), in: view)
        } label: {
            label
        }
        .located(by: spot)
        .help(help)
        .accessibilityLabel(help)
    }
}
