import AppKit
import Observation
import StarfenKit

/// Starfen outside its window: the menu bar, the Dock, notifications, and the welcome back.
@MainActor final class Edges: NSObject {
    private let model: AppModel
    private let menuBar: MenuBarItem
    private let notices: Notices
    let dock: DockTile
    let presence: Presence
    let habits = Habits()
    private var last: World
    /// Pictures of the app are taken without asking the system for anything.
    private let tells: Bool

    init(model: AppModel, tells: Bool) {
        self.model = model
        self.tells = tells
        menuBar = MenuBarItem(model: model)
        notices = Notices(model: model)
        dock = DockTile(model: model)
        presence = Presence(model: model)
        last = model.world
    }

    func start() {
        // A run that only takes its own picture puts nothing in the menu bar of whoever is at the Mac.
        if tells { menuBar.show() }
        dock.update(model.world)
        if tells {
            notices.start()
            presence.start()
        }
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()
        watch()
    }

    /// Looks again every time the world changes, and tells what is new in it.
    private func watch() {
        withObservationTracking {
            model.world.lookAtAll()
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.changed()
                self?.watch()
            }
        }
    }

    private func changed() {
        let world = model.world
        let news = world.news(since: last)
        last = world
        menuBar.update(world)
        dock.update(world)
        // Only a Mac that runs Starfen has agents to stay awake for.
        habits.keepAwake(tells && model.isHere && !model.isMadeUp && world.machine.staysAwake && !world.working.isEmpty)
        guard tells else { return }
        for notice in news { notices.tell(notice) }
        notices.settle(world)
    }

    // MARK: Services, which is how Starfen is in Finder's menu without an extension.

    /// "Give to an agent": the files go along with a sentence that the user writes next.
    @objc func giveToAgent(_ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        let files = Self.files(on: pasteboard)
        guard !files.isEmpty else {
            error.pointee = "Starfen got no files."
            return
        }
        AskPanelHost.shared.show(model: model, files: files)
    }

    /// "Put in Shared": the files go to the folder that every device can reach.
    @objc func putInShared(_ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        let files = Self.files(on: pasteboard)
        guard !files.isEmpty else {
            error.pointee = "Starfen got no files."
            return
        }
        model.desk.share(files)
        AppDelegate.shared?.showMain()
    }

    static func files(on pasteboard: NSPasteboard) -> [URL] {
        let found = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        return found ?? []
    }
}
