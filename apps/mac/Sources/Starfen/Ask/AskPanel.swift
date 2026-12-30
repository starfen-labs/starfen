import AppKit
import Carbon.HIToolbox
import SwiftUI

/// The ask from anywhere: a panel over every app, which takes the keys and goes when it is done.
@MainActor final class AskPanelHost {
    static let shared = AskPanelHost()
    private var panel: NSPanel?

    var isShown: Bool { panel?.isVisible ?? false }

    func toggle(model: AppModel) {
        if isShown {
            close()
        } else {
            show(model: model)
        }
    }

    func show(model: AppModel, target: AskTarget = .personal, files: [URL] = []) {
        // A run that takes steps says what it would ask, and puts no panel over what the user does.
        guard Launch.current.probe == nil else { return print("ask panel: \(target) with \(files.map(\.lastPathComponent))") }
        close()
        model.overlay = nil
        // A third of the way down, where a sentence is read best. Below, there is room for all that it can have on it.
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let top = screen.maxY - screen.height * 0.28, height = min(620, top - screen.minY)
        let panel = KeyPanel(
            contentRect: NSRect(x: screen.midX - 330, y: top - height, width: 660, height: height),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .modalPanel
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        // The system lets it fade in and out. One without a title bar would be there, and gone, at once.
        panel.animationBehavior = .utilityWindow
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.onResign = { [weak self] in self?.close() }
        let view = AskComposer(target: target, files: files) { [weak self] in self?.close() }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .environment(model)
            .wears(model.dress)
            .foregroundStyle(model.theme.text)
            .preferredColorScheme(model.theme.sky.scheme)
        panel.contentView = NSHostingView(rootView: view)
        self.panel = panel
        // Called from Finder or the Dock, the app is not in front: the panel has to come up all the same.
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
    }

    func close() {
        panel?.orderOut(nil)
        panel = nil
    }
}

/// A panel without a title bar that still takes the keys.
final class KeyPanel: NSPanel {
    var onResign: (() -> Void)?

    override var canBecomeKey: Bool { true }

    override func resignKey() {
        super.resignKey()
        onResign?()
    }

    override func cancelOperation(_ sender: Any?) {
        onResign?()
    }
}

/// A key that works in every app: ⌥Space asks, and holding it talks.
@MainActor final class HotKey {
    static let shared = HotKey()
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?

    /// Asks the system for ⌥Space. It says no when another app has it.
    @discardableResult func register() -> Bool {
        guard ref == nil else { return true }
        var types = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            guard let event else { return noErr }
            let kind = GetEventKind(event)
            Task { @MainActor in
                if kind == UInt32(kEventHotKeyPressed) {
                    HotKey.shared.onPress?()
                } else {
                    HotKey.shared.onRelease?()
                }
            }
            return noErr
        }, 2, &types, nil, &handler)
        guard status == noErr else { return false }
        // "SFEN", so that the system can tell this key from another app's.
        let id = EventHotKeyID(signature: 0x5346_454E, id: 1)
        let made = RegisterEventHotKey(UInt32(kVK_Space), UInt32(optionKey), id, GetApplicationEventTarget(), 0, &ref)
        return made == noErr
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
        ref = nil
        handler = nil
    }
}
