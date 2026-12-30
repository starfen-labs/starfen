import AppKit
import StarfenKit
import SwiftUI

/// The room that a window's three lights take, or the lights where the app draws them. A window that fills the screen has
/// them on a row of their own, so what stands after them stands at the very left.
struct LightsRoom: View {
    @Environment(AppModel.self) private var model
    @Environment(\.chrome) private var chrome

    var body: some View {
        if model.isFullScreen {
            EmptyView()
        } else if chrome == .drawn {
            TrafficLights().padding(.trailing, 6)
        } else {
            Color.clear.frame(width: 58, height: 1)
        }
    }
}

/// The row over the page of a window that fills the screen: its three lights, and its name. It comes down with the menu bar
/// when the pointer is at the top, and the page makes room for it.
struct LightsRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        if model.isFullScreen {
            ZStack {
                Text("Starfen").font(.ui(12.5, .semibold)).foregroundStyle(theme.text2).accessibilityHidden(true)
                FullLights().padding(.leading, 19).frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: TopEdge.row)
            .offset(y: model.lightsAreOut ? model.menuBarOver : -TopEdge.row)
            .allowsHitTesting(model.lightsAreOut)
            .accessibilityHidden(!model.lightsAreOut)
        }
    }
}

/// What a part of the window does when the row with the lights comes over it, and the menu bar on a screen that has no strip
/// for that. Nothing in a talk is measured again: that would take longer than the row needs to come.
struct UnderLights: ViewModifier {
    enum Way {
        /// It moves down as it is, and its lower end is out of sight for as long.
        case moves
        /// It gets lower from the top.
        case shrinks
        /// It is at the lower end of what moves, and stays where it was.
        case stays
    }

    let way: Way
    /// A page that is not in front needs no room yet.
    @Held({ $0.lightsAreOut ? $0.menuBarOver + TopEdge.row : 0 }) private var room: CGFloat

    func body(content: Content) -> some View {
        content.padding(.top, way == .shrinks ? room : 0).offset(y: way == .moves ? room : way == .stays ? -room : 0)
    }
}

extension View {
    func underLights(_ way: UnderLights.Way) -> some View { modifier(UnderLights(way: way)) }
}

/// The three lights of a window, for pictures. A real window has the system's own.
struct TrafficLights: View {
    var body: some View {
        HStack(spacing: 8) {
            ForEach([0xFF5F57, 0xFEBC2E, 0x28C840], id: \.self) { hex in
                Circle()
                    .fill(Color(hex: UInt32(hex)))
                    .frame(width: 12, height: 12)
                    .overlay(Circle().strokeBorder(.black.opacity(0.25), lineWidth: 0.5))
            }
        }
    }
}

/// The three lights on that row: as large as the system's, and as far from the edge.
private struct FullLights: View {
    @Environment(\.theme) private var theme
    @State private var isOver = false

    var body: some View {
        HStack(spacing: 9) {
            light(Color(hex: 0xFF5F57), "Close") { AppDelegate.shared?.mainWindow?.close() } sign: {
                Image(systemName: "xmark").font(.system(size: 7.5, weight: .black))
            }
            // A window can't go into the Dock from here, and the system grays this one too.
            Circle().fill(theme.ink.opacity(0.16)).frame(width: 14, height: 14).accessibilityHidden(true)
            light(Color(hex: 0x28C840), "Leave full screen") { AppDelegate.shared?.mainWindow?.toggleFullScreen(nil) } sign: {
                Inward().frame(width: 8, height: 8)
            }
        }
        .contentShape(Rectangle())
        .onHover { isOver = $0 }
    }

    private func light(_ color: Color, _ name: String, action: @escaping () -> Void, @ViewBuilder sign: () -> some View) -> some View {
        Button(action: action) {
            Circle().fill(color)
                .overlay(Circle().strokeBorder(.black.opacity(0.12), lineWidth: 0.5))
                .overlay(sign().foregroundStyle(.black.opacity(0.55)).opacity(isOver ? 1 : 0))
                .frame(width: 14, height: 14)
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle(scale: 0.94))
        .help(name)
        .accessibilityLabel(name)
    }
}

/// Two corners that point at each other: the sign for leaving full screen.
private struct Inward: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for side in [-1.0, 1.0] {
            let corner = CGPoint(x: rect.midX + side * 0.6, y: rect.midY + side * 0.6)
            path.move(to: corner)
            path.addLine(to: CGPoint(x: corner.x + side * rect.width * 0.42, y: corner.y))
            path.addLine(to: CGPoint(x: corner.x, y: corner.y + side * rect.height * 0.42))
            path.closeSubpath()
        }
        return path
    }
}

extension AppModel {
    /// Brings the row with the lights down over the page, or takes it away.
    func showLights(_ areOut: Bool) {
        if lightsAreOut != areOut { withAnimation(Motion.quick) { lightsAreOut = areOut } }
    }
}

/// Shows the row with the lights while the window fills the screen. The system has a strip of its own for them, which paints
/// a ground over the whole width and can stay when the pointer is gone, so that one is kept out of sight.
final class LightsKeeper {
    private let model: AppModel
    private weak var window: NSWindow?
    private var watchers: [Any] = []
    private var menuWatch: [NSObjectProtocol] = []
    private var timer: Timer?
    /// Where the pointer is, and since when.
    private var place = NSPoint.zero
    private var since: TimeInterval = 0
    /// Nothing moves while a menu of the menu bar is open.
    private var hasMenu = false

    init(model: AppModel) { self.model = model }

    /// Takes the lights over from the system, or gives them back to it. Doing so again changes nothing.
    func keep(_ window: NSWindow, fills: Bool) {
        hide(fills, of: window)
        guard fills != (self.window != nil) else { return }
        self.window = fills ? window : nil
        watchers.forEach(NSEvent.removeMonitor)
        watchers = fills ? Pointer.watch { [weak self] in self?.look() } : []
        watchMenus(fills)
        if !fills { show(false) }
    }

    /// The window that holds the system's lights in full screen, over this one.
    private func hide(_ isHidden: Bool, of window: NSWindow) {
        guard let strip = window.standardWindowButton(.closeButton)?.window, strip !== window else { return }
        if let all = strip.contentView?.superview, all.isHidden != isHidden { all.isHidden = isHidden }
        // What can't be seen takes no clicks from what is under it.
        strip.ignoresMouseEvents = isHidden
    }

    private func watchMenus(_ watches: Bool) {
        let center = NotificationCenter.default
        menuWatch.forEach(center.removeObserver)
        hasMenu = false
        guard watches else { return menuWatch = [] }
        menuWatch = [(NSMenu.didBeginTrackingNotification, true), (NSMenu.didEndTrackingNotification, false)].map { name, begins in
            center.addObserver(forName: name, object: NSApp.mainMenu, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.hasMenu = begins
                    self?.look()
                }
            }
        }
    }

    /// Looks where the pointer is. A pointer that only brushes the top brings nothing: it has to be there a moment later too.
    private func look(later: Bool = false) {
        guard let window, let screen = window.screen, !hasMenu else { return }
        let pointer = NSEvent.mouseLocation, now = ProcessInfo.processInfo.systemUptime
        if pointer != place { (place, since) = (pointer, now) }
        let menuBar = NSApp.mainMenu?.menuBarHeight ?? 24, isOut = model.lightsAreOut
        let isWanted = window.isOnActiveSpace && !model.isIslandHovered
            && TopEdge.showsRow(isOut, pointer: pointer, rested: now - since, menuBar: menuBar, window: window.frame, screen: screen.frame)
        guard isWanted else { return show(false) }
        hide(true, of: window)
        if isOut { return }
        if later {
            model.menuBarOver = TopEdge.covered(by: menuBar, window: window.frame, screen: screen.frame)
            show(true)
        } else if timer == nil {
            watchOn()
        }
    }

    private func show(_ isOut: Bool) {
        if !isOut {
            timer?.invalidate()
            timer = nil
        }
        model.showLights(isOut)
    }

    /// The pointer can go away without a word to this app, as onto something that takes its moves for itself.
    private func watchOn() {
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.look(later: true) } }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}
