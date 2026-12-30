import AppKit
import StarfenKit
import SwiftUI

/// The window that the Island lives in: over the menu bar, on every space, and never in the way.
final class IslandPanel: NSPanel {
    /// Only a click into one of its fields takes the keys. A button on it leaves them where the user types.
    private var takesKeys = false
    /// Called before the Island takes the keys.
    var willTakeKeys: (() -> Void)?

    override var canBecomeKey: Bool { takesKeys }
    override var canBecomeMain: Bool { false }

    /// Called when two fingers swipe up on the Island.
    var swipedUp: (() -> Void)?
    /// How far the fingers went up so far. Nothing once that was enough, until they are lifted.
    private var swiped: CGFloat?

    /// The same way of the fingers, whichever way the user lets pages move.
    private func swipe(_ event: NSEvent) {
        if event.phase == .began { swiped = 0 }
        guard event.phase == .began || event.phase == .changed, let before = swiped else { return }
        let up = event.isDirectionInvertedFromDevice ? -event.scrollingDeltaY : event.scrollingDeltaY
        swiped = before + up
        guard before + up > 30 else { return }
        swiped = nil
        swipedUp?()
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .scrollWheel { swipe(event) }
        if event.type == .leftMouseDown, !isKeyWindow {
            takesKeys = isField(at: event.locationInWindow)
            if takesKeys { willTakeKeys?() }
        }
        super.sendEvent(event)
    }

    private func isField(at point: NSPoint) -> Bool {
        let hit = contentView?.hitTest(point)
        return hit is NSTextField || hit is NSText || hit is TakesClicksForField
    }

    /// Gives the keys back. While the Island could still have them as the app comes to the front, the system makes two
    /// windows the one that is typed in: then every letter goes to the Island, and none to the box that the caret is in.
    func letGoOfKeys() {
        takesKeys = false
        if isKeyWindow { resignKey() }
    }
}

/// Keeps the Island at the notch, and lets clicks through wherever the Island isn't.
final class IslandHost {
    private let model: AppModel
    private var panel: IslandPanel?
    private var form = IslandForm(width: 188, height: 33, radius: 13)
    private var notch = Notch.design
    private var watchers: [Any] = []
    private var leave: Task<Void, Never>?
    /// Takes the panel off the screen once the Island has drawn itself back into the notch.
    private var goes: Task<Void, Never>?
    /// The box that the user typed in when the Island took the keys.
    private var typedIn: String?
    /// The user swiped it away, and the pointer is still where it was: that opens nothing until it was elsewhere.
    private var isFolded = false
    /// What the Island tells, and since when.
    private var told: (subject: String, since: Date)?
    /// How big the panel is: enough for the widest and tallest scene, and the light around it.
    private static let size = CGSize(width: 920, height: 460)

    init(model: AppModel) {
        self.model = model
    }

    func show() {
        let panel = IslandPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        // It is over all that stands in the menu bar, as the drop reaches over the icons there, and under a menu that is open.
        // In a run that only takes its own picture, it is under everything like the window, and not over another's Island.
        panel.level = Launch.current.selfie != nil ? Shots.under : NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.ignoresMouseEvents = true
        panel.isMovable = false
        panel.animationBehavior = .none
        panel.willTakeKeys = { [weak self] in self?.typedIn = self?.model.typingIn }
        self.panel = panel
        place()
        watch()

        let center = NotificationCenter.default
        watchers.append(center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.place() }
        })
        watchers += Pointer.watch { [weak self] in self?.pointerMoved() }
        panel.swipedUp = { [weak self] in
            guard let model = self?.model, !model.islandScrolls else { return }
            model.foldIsland()
            self?.isFolded = true
            model.isIslandHovered = false
        }
        if let own = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] event in
            MainActor.assumeIsolated { if event.window !== self?.panel { self?.clickedBeside() } }
            return event
        }) {
            watchers.append(own)
        }
        // A run that takes its own pictures isn't told of what the user does meanwhile.
        if Launch.current.selfie == nil, let others = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.clickedBeside(inAnotherApp: NSEvent.mouseLocation) }
        }) {
            watchers.append(others)
        }
        // ⌘↩ is for the Island as long as the pointer is on it, though the window keeps the keys.
        if let keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.takes(event) ?? false } ? nil : event
        }) {
            watchers.append(keys)
        }
    }

    /// While nothing goes on there is nothing to see but the notch itself, and the panel isn't on the screen. There it would be
    /// put together with every picture of whatever app plays or scrolls beneath, all day long.
    private func watch() {
        let scene = withObservationTracking { model.island } onChange: { [weak self] in
            Task { @MainActor in self?.watch() }
        }
        let rests = scene == .rest
        if told?.subject != scene.subject { told = (scene.subject, .now) }
        if !rests {
            goes?.cancel()
            goes = nil
            if panel?.isVisible == false { panel?.orderFrontRegardless() }
        } else if goes == nil, panel?.isVisible == true {
            goes = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1.2))
                guard !Task.isCancelled else { return }
                self?.panel?.orderOut(nil)
                self?.goes = nil
            }
        }
    }

    /// A click beside the Island folds it away, and does what it does there as well: in another app, only one close to it.
    /// Not a click that was on its way as the Island opened, and not while an answer is half written.
    private func clickedBeside(inAnotherApp point: NSPoint? = nil) {
        guard let panel, let told, Date.now.timeIntervalSince(told.since) > 1 else { return }
        if let point, !IslandScene.isBeside(point, of: bounds) { return }
        if panel.isKeyWindow, let field = panel.firstResponder as? NSTextView, !field.string.isEmpty { return }
        model.foldIsland()
    }

    private func takes(_ event: NSEvent) -> Bool {
        guard let panel, model.isIslandHovered, model.island.isOpen, !panel.isKeyWindow else { return false }
        guard event.keyCode == 36, event.modifierFlags.contains(.command) else { return false }
        return panel.performKeyEquivalent(with: event)
    }

    /// The keys are for the window now.
    func letGoOfKeys() { panel?.letGoOfKeys() }

    /// Something was said on the Island, or its question is gone: the keys go back to where they came from.
    func giveKeysBack() {
        guard let panel, panel.isKeyWindow else { return }
        panel.letGoOfKeys()
        // Another app in front has them again by itself. The window has to be told, and so does the box in it.
        guard NSWorkspace.shared.frontmostApplication == .current else { return }
        AppDelegate.shared?.mainWindow?.makeKey()
        if let typedIn { model.focus = typedIn }
    }

    /// A click on the Island at a place from its lower left, for a run that takes steps.
    func click(at point: CGPoint) async -> String {
        guard let panel else { return "no Island" }
        // A real click would go to whatever is beneath.
        guard bounds.contains(where: { $0.contains(panel.convertPoint(toScreen: point)) }) else { return "goes through: the Island is \(Int(form.width))x\(Int(form.height))" }
        let hit = panel.contentView?.hitTest(point).map { "\(type(of: $0))" } ?? "nothing"
        for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(
                with: kind, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: kind == .leftMouseDown ? 1 : 0
            )
            if let event { NSApp.postEvent(event, atStart: false) }
            try? await Task.sleep(for: .milliseconds(50))
        }
        try? await Task.sleep(for: .milliseconds(300))
        return "on \(hit) · scene \(model.island.name) \(Int(form.width))x\(Int(form.height)) · could take the keys \(panel.canBecomeKey) · has them \(panel.isKeyWindow)"
    }

    /// A click in another app, so far under the Island's lower edge, for a run that takes steps.
    func clickElsewhere(under far: CGFloat) -> String {
        guard let place = bounds.first else { return "no Island" }
        clickedBeside(inAnotherApp: NSPoint(x: place.midX, y: place.minY - far))
        return "scene \(model.island.name)"
    }

    /// Two fingers go up on the Island, for a run that takes steps.
    func swipe() -> String {
        for (phase, far) in [(1, 0), (2, 20), (2, 20), (4, 0)] {
            let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(far), wheel2: 0, wheel3: 0)
            event?.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase))
            if let event = event.flatMap(NSEvent.init(cgEvent:)) { panel?.sendEvent(event) }
        }
        return "scene \(model.island.name)"
    }

    /// Types on the Island, for a run that takes steps. It tells what its field has then.
    func write(_ letters: String) -> String {
        guard let panel, panel.isKeyWindow else { return "the Island doesn't have the keys" }
        for letter in letters {
            let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, characters: String(letter), charactersIgnoringModifiers: String(letter), isARepeat: false, keyCode: 0
            )
            if let event { panel.sendEvent(event) }
        }
        return "“\((panel.firstResponder as? NSTextView)?.string ?? "no field")”"
    }

    /// The screen with a notch if there is one, else the main one.
    private var screen: NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main
    }

    /// Measures the notch, and puts the panel under the top edge, in the middle.
    private func place() {
        guard let panel, let screen else { return }
        let top = screen.safeAreaInsets.top
        if top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            notch = Notch(width: screen.frame.width - left.width - right.width, height: top, isReal: true)
        } else {
            let bar = screen.frame.maxY - screen.visibleFrame.maxY
            notch = Notch(width: 188, height: max(24, bar), isReal: false)
        }
        let frame = NSRect(
            x: screen.frame.midX - Self.size.width / 2, y: screen.frame.maxY - Self.size.height,
            width: Self.size.width, height: Self.size.height
        )
        panel.setFrame(frame, display: true)
        let notch = notch
        let root = IslandView(notch: notch) { [weak self] form in
            guard let self, form != self.form else { return }
            self.form = form
            // This is in the middle of an update of the view, and may change what that shows.
            Task { self.pointerMoved() }
        }
        .environment(model)
        panel.contentView = NSHostingView(rootView: root)
    }

    /// The Island and its drop, on the screen.
    private var bounds: [NSRect] {
        guard let panel else { return [] }
        let top = panel.frame.maxY
        let middle = panel.frame.midX
        var all = [NSRect(x: middle - form.width / 2, y: top - form.height, width: form.width, height: form.height)]
        if form.bud > 0 {
            all.append(NSRect(x: middle + form.width / 2, y: top - notch.bar, width: form.budGap + form.bud, height: notch.bar))
        }
        return all
    }

    /// Clicks go through the panel unless the pointer is on the Island itself.
    private func pointerMoved() {
        guard let panel else { return }
        let pointer = NSEvent.mouseLocation
        let isOn = bounds.contains { $0.insetBy(dx: -4, dy: -4).contains(pointer) }
        panel.ignoresMouseEvents = !isOn
        if isOn {
            leave?.cancel()
            leave = nil
            if !model.isIslandHovered, !isFolded { model.isIslandHovered = true }
            return
        }
        isFolded = false
        if model.isIslandHovered, leave == nil {
            // A moment of grace, so that a pointer that slips off doesn't close what was open.
            leave = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                self?.model.isIslandHovered = false
                self?.leave = nil
            }
        }
    }
}
