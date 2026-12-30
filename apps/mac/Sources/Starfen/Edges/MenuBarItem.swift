import AppKit
import StarfenKit
import SwiftUI

/// Starfen in the menu bar: the mark, a dot when someone works or waits, and the day's work under it.
@MainActor final class MenuBarItem: NSObject {
    enum Standing: Equatable {
        case quiet, working, waiting
    }

    private let model: AppModel
    private var item: NSStatusItem?
    private let popover = NSPopover()
    private var shown: Standing?

    init(model: AppModel) {
        self.model = model
    }

    func show() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.setAccessibilityLabel("Starfen")
        self.item = item
        popover.behavior = .transient
        update(model.world)
    }

    func update(_ world: World) {
        let standing: Standing = !world.waiting.isEmpty ? .waiting : !world.working.isEmpty ? .working : .quiet
        guard standing != shown else { return }
        shown = standing
        item?.button?.image = Self.image(standing)
        item?.button?.toolTip = switch standing {
        case .waiting: "Starfen: \(world.waiting.count) wait\(world.waiting.count == 1 ? "s" : "") for you"
        case .working: "Starfen: \(world.working.count) at work"
        case .quiet: "Starfen"
        }
    }

    /// The official mark, white on a dark bar and black on a light one, with the dot beside it.
    static func image(_ standing: Standing) -> NSImage {
        let image = NSImage(size: NSSize(width: 22, height: 18), flipped: false) { _ in
            let isDark = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            BrandMark.image(isDark ? .white : .black)?.draw(in: NSRect(x: 3, y: 1.5, width: 15, height: 15))
            if standing != .quiet {
                let dot = NSRect(x: 15.5, y: 11.5, width: 6, height: 6)
                // A ring of nothing around the dot keeps it apart from the mark.
                NSGraphicsContext.current?.cgContext.setBlendMode(.clear)
                NSBezierPath(ovalIn: dot.insetBy(dx: -1.2, dy: -1.2)).fill()
                NSGraphicsContext.current?.cgContext.setBlendMode(.normal)
                NSColor(standing == .waiting ? Brand.ember : Brand.green).setFill()
                NSBezierPath(ovalIn: dot).fill()
            }
            return true
        }
        image.isTemplate = false
        return image
    }

    @objc private func toggle() {
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        guard let button = item?.button else { return }
        let panel = MenuBarPanel { [weak self] in self?.popover.performClose(nil) }
            .environment(model)
            .wears(model.dress)
            .preferredColorScheme(model.sky == .night ? .dark : .light)
        popover.contentViewController = NSHostingController(rootView: panel)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }
}

/// What drops from the menu bar: the Personal Agent, the work of the day, and the two ways to begin.
struct MenuBarPanel: View {
    let close: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    /// Who waits and who works first, then what was done today.
    private var works: [Work] {
        let live = model.world.outlines { $0.state.need != nil || $0.state.isWorking }
        let done = model.world.outlines { work in
            guard work.state.isDone, let changed = work.changedAt else { return false }
            return model.clock.isToday(changed)
        }
        return Array((live + done).prefix(7))
    }

    var body: some View {
        let personal = model.world.personal
        VStack(alignment: .leading, spacing: 2) {
            MenuRow {
                show { $0.openTalk() }
            } label: {
                Orb(emoji: personal.emoji, size: 22)
                Text(personal.name).font(.ui(13, .semibold))
                Text(model.fenLine).font(.ui(11.5)).foregroundStyle(theme.text3).lineLimit(1)
                Spacer(minLength: 0)
            }
            line
            if works.isEmpty {
                Text("Nothing is at work.").font(.ui(12)).foregroundStyle(theme.text3)
                    .padding(.horizontal, 8).padding(.vertical, 7)
                    .transition(.swaps)
            }
            ForEach(works) { work in
                MenuRow(isHot: work.state.need != nil) {
                    show { $0.open(work.id) }
                } label: {
                    AgentIcon(agent: work.agent, name: model.agentName(for: work), size: 22)
                    Text(work.title).font(.ui(13, .medium)).lineLimit(1)
                    Spacer(minLength: 6)
                    mark(of: work).transition(.opacity)
                }
                .transition(.swaps)
            }
            line
            MenuRow {
                show { $0.tab = .work; $0.overlay = .newWork }
            } label: {
                Image(systemName: "plus").font(.system(size: 12, weight: .semibold)).frame(width: 22)
                Text("New work…").font(.ui(13))
                Spacer(minLength: 0)
                Kbd("⌘N")
            }
            MenuRow {
                close()
                AskPanelHost.shared.show(model: model)
            } label: {
                Image(systemName: "bubble.left").font(.system(size: 12, weight: .medium)).frame(width: 22)
                Text("Ask \(personal.name)…").font(.ui(13))
                Spacer(minLength: 0)
                Kbd("⌥Space")
            }
        }
        .animation(Motion.fold, value: works.map(\.id))
        .animation(Motion.quick, value: works.map(\.state.need?.id))
        .padding(6)
        .frame(width: 286)
        .foregroundStyle(theme.text)
    }

    private var line: some View {
        theme.edge.frame(height: 1).padding(.horizontal, 8).padding(.vertical, 4)
    }

    /// What a piece of work shows at its right: a yes to give, an answer to give, or how it stands.
    @ViewBuilder private func mark(of work: Work) -> some View {
        switch work.state {
        case .needsYou(.approval(let approval)):
            Button("Allow") { model.perform(.allow(work: work.id, need: approval.id, always: false)) }
                .buttonStyle(.star(.ask, size: .small))
                .help(approval.wish)
        case .needsYou(.question):
            Button("Answer") { show { $0.open(work.id) } }
                .buttonStyle(.star(.ask, size: .small))
        case .needsYou(.there(let place, _)):
            Text(place).font(.ui(11.5)).foregroundStyle(theme.text3).lineLimit(1)
            WorkMark(work: work)
        default:
            WorkMark(work: work)
        }
    }

    /// Brings the window forward on something, and takes the panel away.
    private func show(_ change: (AppModel) -> Void) {
        close()
        model.overlay = nil
        change(model)
        AppDelegate.shared?.showMain()
    }
}

/// One line of the panel: lit under the pointer, amber when it waits for the user.
private struct MenuRow<Label: View>: View {
    var isHot = false
    let action: () -> Void
    @ViewBuilder let label: Label
    @Environment(\.theme) private var theme
    @State private var isOver = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Button(action: action) {
            HStack(spacing: 9) { label }
                .padding(.horizontal, 8)
                .frame(minHeight: 34)
                .background(shape.fill(isHot ? Brand.ember.opacity(0.13) : isOver ? theme.ink.opacity(0.09) : .clear))
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .hovers($isOver)
    }
}

extension AppModel {
    /// The Personal Agent in a few words: whether it is up, and when it wakes next.
    var fenLine: String {
        let state = world.personal.isAwake ? "awake" : "asleep"
        return world.personal.next.map { "\(state) · next up \(clock.then($0))" } ?? state
    }
}
