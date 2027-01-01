#if DEMO
import AppKit
import ObjectiveC

/// The keys of the Edit menu, tried in a window that nobody sees and that never has the Mac's keys.
extension Probe {
    /// How often something asked for the clipboard, and got the one of this run.
    static var clipboardAsked = 0

    /// From here on, whatever asks for the Mac's clipboard gets one that only this run has: the user's is never read or written.
    static func keepOffTheClipboard(_ model: AppModel) {
        let own = ownPasteboard
        guard let method = class_getClassMethod(NSPasteboard.self, #selector(getter: NSPasteboard.general)) else { fatalError("the user's clipboard could be reached") }
        let gives: @convention(block) (AnyObject) -> NSPasteboard = { _ in
            clipboardAsked += 1
            return own
        }
        method_setImplementation(method, imp_implementationWithBlock(gives))
        precondition(NSPasteboard.general === own && clipboardAsked > 0, "the user's clipboard could be reached")
        model.pasteboard = own
    }

    /// Presses ⌘ with each of these, on the way that a real key takes through the app, and tells what became of the words:
    /// `edit:a,c,v,z`. A capital goes with ⇧.
    static func useEditKeys(_ letters: [String], in window: NSWindow?) async {
        let codes: [String: UInt16] = ["a": 0, "z": 6, "x": 7, "c": 8, "v": 9, "f": 3]
        guard let window, let real = play(window) else { return }
        defer { real() }
        for letter in letters {
            guard let code = codes[letter.lowercased()], let made = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true) else { continue }
            made.flags = letter == letter.lowercased() ? .maskCommand : [.maskCommand, .maskShift]
            guard let event = NSEvent(cgEvent: made) else { continue }
            NSApp.postEvent(event, atStart: false)
            try? await Task.sleep(for: .milliseconds(200))
            let editor = window.firstResponder as? NSTextView
            let has = NSPasteboard.general.string(forType: .string) ?? ""
            print("⌘\(letter): “\(editor?.string ?? "no text")” · selected \(editor?.selectedRange().length ?? 0) · clipboard of this run, asked for \(clipboardAsked) times: “\(has)” · overlay \(AppDelegate.shared?.model?.overlay.map { "\($0)" } ?? "none")")
        }
    }

    /// How often the system had to wait for an input method, in a run that makes one up.
    static var waited = 0

    /// From here on, an input method takes this long to answer. It's asked when the keys went to another field, or to the same one anew.
    /// The system lets the app go on with all else meanwhile, in the middle of whatever it was at: a field has to stand that.
    static func waitForInputMethod(_ milliseconds: Double) {
        typealias Gives = @convention(c) (AnyObject, Selector, AnyObject?) -> Bool
        typealias Asks = @convention(c) (AnyObject, Selector) -> Void
        var knows = true
        let gives = #selector(NSWindow.makeFirstResponder(_:)), asks = #selector(NSTextInputContext.invalidateCharacterCoordinates)
        FieldDrops.wrap(NSWindow.self, gives) { before in
            let block: @convention(block) (AnyObject, AnyObject?) -> Bool = { window, taker in
                if taker is NSTextInputClient { knows = false }
                return unsafeBitCast(before, to: Gives.self)(window, gives, taker)
            }
            return block
        }
        FieldDrops.wrap(NSTextInputContext.self, asks) { before in
            let block: @convention(block) (AnyObject) -> Void = { context in
                if !knows {
                    knows = true
                    waited += 1
                    CFRunLoopRunInMode(.defaultMode, milliseconds / 1000, false)
                }
                unsafeBitCast(before, to: Asks.self)(context, asks)
            }
            return block
        }
    }

    /// Tells which items of the menu bar can be picked now, and picks none of them.
    static func tellMenus(in window: NSWindow?) {
        guard let window, let real = play(window) else { return }
        defer { real() }
        for menu in (NSApp.mainMenu?.items ?? []).compactMap(\.submenu) {
            menu.update()
            let items = menu.items.filter { !$0.isSeparatorItem && !$0.isHidden }
            print("\(menu.title): \(items.filter(\.isEnabled).map(\.title)) · gray \(items.filter { !$0.isEnabled }.map(\.title))")
        }
    }

    /// Whoever asks for the window with the keys gets this one, until what is returned is called.
    static func play(_ window: NSWindow) -> (() -> Void)? {
        guard let asked = class_getInstanceMethod(NSApplication.self, #selector(getter: NSApplication.keyWindow)) else { return nil }
        let before = method_getImplementation(asked)
        let plays: @convention(block) (AnyObject) -> NSWindow? = { _ in window }
        method_setImplementation(asked, imp_implementationWithBlock(plays))
        return { method_setImplementation(asked, before) }
    }

    /// Clicks beside the words of each field in the windows, at its lower left, and tells whether that field gets the keys.
    static func clickBesideWords() async {
        func grounds(in view: NSView) -> [NSView] {
            (view is TakesClicksForField ? [view] : []) + view.subviews.filter { !$0.isHidden }.flatMap(grounds)
        }
        for window in NSApp.windows where window.isVisible {
            guard let content = window.contentView else { continue }
            for ground in grounds(in: content) {
                let place = ground.convert(ground.bounds, to: nil), point = CGPoint(x: place.minX + 14, y: place.minY + 3)
                guard content.hitTest(content.superview?.convert(point, from: nil) ?? point) === ground else { continue }
                window.makeFirstResponder(nil)
                await press(at: point, in: window)
                try? await Task.sleep(for: .milliseconds(150))
                let lines = window.firstResponder as? LinesView
                let field: NSView? = lines ?? (window.firstResponder as? NSTextView)?.delegate as? NSTextField
                let isIts = field.map { $0.convert($0.bounds, to: nil).intersects(place) } ?? false
                print("beside \(field?.accessibilityLabel() ?? "?") in \(type(of: window)) at \(Int(place.minX)),\(Int(place.minY)) \(Int(place.width))x\(Int(place.height)): \(isIts ? "takes the keys" : "NOBODY types")")
            }
        }
    }

    /// Gives the keys to a text that can only be read, as a click into it does: `reads:<a part of it>`.
    static func giveKeys(toTextWith part: String, in window: NSWindow?) {
        func find(_ view: NSView) -> NSTextView? {
            if let text = view as? NSTextView, !text.isEditable, text.string.contains(part) { return text }
            for view in view.subviews {
                if let text = find(view) { return text }
            }
            return nil
        }
        let text = (window?.contentView).flatMap(find)
        print("reads: \(text.map { "\(type(of: $0)) has the keys \(window?.makeFirstResponder($0) ?? false)" } ?? "no such text")")
    }
}
#endif
