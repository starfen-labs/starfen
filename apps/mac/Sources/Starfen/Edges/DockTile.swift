import AppKit
import StarfenKit

/// Starfen in the Dock: a bar for the work that goes on, a number for who waits, and the work in its menu.
@MainActor final class DockTile: NSObject {
    private let model: AppModel
    private var shown: (waiting: Int, progress: Double?) = (0, nil)

    init(model: AppModel) {
        self.model = model
    }

    func update(_ world: World) {
        let waiting = world.waiting.count
        // The bar is the work that says how far it is. Work that can't say shows no bar.
        let parts = world.working.compactMap { work -> Double? in
            if case .working(_, let progress?) = work.state { return progress.fraction }
            return nil
        }
        let progress = parts.isEmpty ? nil : (parts.reduce(0, +) / Double(parts.count) * 50).rounded() / 50
        guard waiting != shown.waiting || progress != shown.progress else { return }
        shown = (waiting, progress)
        let tile = NSApp.dockTile
        tile.badgeLabel = waiting > 0 ? "\(waiting)" : nil
        if let progress {
            let view = (tile.contentView as? DockBar) ?? DockBar(frame: NSRect(origin: .zero, size: tile.size))
            view.fraction = progress
            tile.contentView = view
        } else {
            tile.contentView = nil
        }
        tile.display()
    }

    /// The menu under the Dock icon: the work of now, and the two ways to begin.
    func menu() -> NSMenu {
        let menu = NSMenu()
        let world = model.world
        let live = world.outlines { $0.state.need != nil || $0.state.isWorking }
        for work in live.prefix(8) {
            let item = NSMenuItem(title: work.title, action: #selector(open(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = work.id
            let symbol = work.state.need != nil ? "hand.raised.fill" : "waveform"
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: work.state.need != nil ? "waits for you" : "at work")
            item.toolTip = world.headline(of: work)
            menu.addItem(item)
        }
        if !live.isEmpty { menu.addItem(.separator()) }
        let new = NSMenuItem(title: "New Work…", action: #selector(newWork), keyEquivalent: "")
        new.target = self
        menu.addItem(new)
        let ask = NSMenuItem(title: "Ask \(world.personal.name)…", action: #selector(ask), keyEquivalent: "")
        ask.target = self
        menu.addItem(ask)
        return menu
    }

    @objc private func open(_ item: NSMenuItem) {
        guard let work = item.representedObject as? String else { return }
        model.overlay = nil
        model.open(work)
        AppDelegate.shared?.showMain()
    }

    @objc private func newWork() {
        model.tab = .work
        model.overlay = .newWork
        AppDelegate.shared?.showMain()
    }

    @objc private func ask() {
        AskPanelHost.shared.show(model: model)
    }
}

/// The app's icon with a bar across its foot.
private final class DockBar: NSView {
    var fraction: Double = 0 {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSApp.applicationIconImage.draw(in: bounds)
        let track = NSRect(x: bounds.width * 0.16, y: bounds.height * 0.13, width: bounds.width * 0.68, height: bounds.height * 0.075)
        let radius = track.height / 2
        NSColor.black.withAlphaComponent(0.55).setFill()
        NSBezierPath(roundedRect: track, xRadius: radius, yRadius: radius).fill()
        let inner = track.insetBy(dx: 1.5, dy: 1.5)
        let filled = NSRect(x: inner.minX, y: inner.minY, width: max(inner.height, inner.width * fraction), height: inner.height)
        NSColor(Brand.green).setFill()
        NSBezierPath(roundedRect: filled, xRadius: inner.height / 2, yRadius: inner.height / 2).fill()
    }
}
