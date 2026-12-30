import AppKit
import ObjectiveC
import StarfenKit

/// SwiftUI types a field's text in an editor of its own, which writes a dropped file as its path and has no Paste for a picture.
/// Where a message is written, that editor learns to give them to the message. It also learns to break its lines where it ends.
enum FieldDrops {
    /// The kinds of editor that were taught, each once.
    private static var taught: Set<ObjectIdentifier> = []

    private typealias Asks = @convention(c) (AnyObject, Selector, AnyObject?) -> UInt
    private typealias Answers = @convention(c) (AnyObject, Selector, AnyObject?) -> Bool
    private typealias Does = @convention(c) (AnyObject, Selector, AnyObject?) -> Void
    private typealias Sizes = @convention(c) (AnyObject, Selector, NSSize) -> Void

    /// Teaches the editor that has the keys now, if it is a field's.
    static func teachTheOneInUse() {
        for window in NSApp.windows {
            if let editor = window.firstResponder as? NSTextView, editor.isFieldEditor { teach(editor) }
        }
    }

    /// The editor of the field that has the keys, if these words are in it.
    static func editor(of text: String) -> NSTextView? {
        NSApp.windows.lazy.compactMap { $0.firstResponder as? NSTextView }.first { $0.isFieldEditor && $0.string == text }
    }

    /// The system selects all of a field that gets the keys, so the next letter would take the place of words that were begun.
    /// This puts the caret to where it was, or to their end.
    static func putCaret(in text: String, at was: NSRange? = nil) {
        let all = NSRange(location: 0, length: text.utf16.count)
        guard all.length > 0, let editor = editor(of: text), editor.selectedRange() == all else { return }
        editor.setSelectedRange(was.flatMap { NSMaxRange($0) <= all.length ? $0 : nil } ?? NSRange(location: all.length, length: 0))
    }

    /// Begins a new line where the caret is, in a field that has lines. One with a single line goes on for ever to the right.
    static func breakLine() -> Bool {
        let windows = (NSApp.keyWindow.map { [$0] } ?? []) + NSApp.windows
        guard let editor = windows.lazy.compactMap({ $0.firstResponder as? NSTextView }).first(where: \.isFieldEditor),
              let lines = editor.textContainer, abs(lines.size.width - editor.frame.width) < 1 else { return false }
        editor.insertNewlineIgnoringFieldEditor(nil)
        return true
    }

    /// Whether an input method puts letters together right now, as those for Chinese do. Then the arrows, Tab and Escape are
    /// for that: a field hears of a key before the input method does, and has to leave it alone.
    static var isComposing: Bool { NSApp.windows.contains { ($0.firstResponder as? NSTextView)?.hasMarkedText() == true } }

    static func teach(_ editor: NSTextView) {
        guard let kind: AnyClass = object_getClass(editor), taught.insert(ObjectIdentifier(kind)).inserted else { return }
        for selector in [#selector(NSDraggingDestination.draggingEntered(_:)), #selector(NSDraggingDestination.draggingUpdated(_:))] {
            wrap(kind, selector) { before in
                let block: @convention(block) (AnyObject, AnyObject?) -> UInt = { editor, drag in
                    if let board = (drag as? NSDraggingInfo)?.draggingPasteboard, let box = box(for: board) {
                        model?.dropping = box
                        return NSDragOperation.copy.rawValue
                    }
                    return unsafeBitCast(before, to: Asks.self)(editor, selector, drag)
                }
                return block
            }
        }
        let performs = #selector(NSDraggingDestination.performDragOperation(_:))
        wrap(kind, performs) { before in
            let block: @convention(block) (AnyObject, AnyObject?) -> Bool = { editor, drag in
                if let board = (drag as? NSDraggingInfo)?.draggingPasteboard, let box = box(for: board), let model {
                    model.dropping = nil
                    return model.take(from: board, into: box)
                }
                return unsafeBitCast(before, to: Answers.self)(editor, performs, drag)
            }
            return block
        }
        let exits = #selector(NSDraggingDestination.draggingExited(_:))
        wrap(kind, exits) { before in
            let block: @convention(block) (AnyObject, AnyObject?) -> Void = { editor, drag in
                model?.dropping = nil
                unsafeBitCast(before, to: Does.self)(editor, exits, drag)
            }
            return block
        }
        let pastes = #selector(NSText.paste(_:))
        wrap(kind, pastes) { before in
            let block: @convention(block) (AnyObject, AnyObject?) -> Void = { editor, sender in
                if let model, let box = model.typingIn, model.paste(into: box) { return }
                unsafeBitCast(before, to: Does.self)(editor, pastes, sender)
            }
            return block
        }
        // A field that gets narrower while someone types makes its editor narrower too, but not the lines in it: their ends would
        // be cut. Lines that were as wide as the editor stay so. Those of a field with a single line have no end.
        let sizes = #selector(NSView.setFrameSize(_:))
        wrap(kind, sizes) { before in
            let block: @convention(block) (AnyObject, NSSize) -> Void = { view, size in
                let editor = view as? NSTextView, was = editor?.frame.width ?? 0
                unsafeBitCast(before, to: Sizes.self)(view, sizes, size)
                guard let editor, let lines = editor.textContainer, abs(lines.size.width - was) < 1, editor.frame.width != was else { return }
                if editor.hasMarkedText() { AfterEvent.run { lines.size.width = editor.frame.width } } else { lines.size.width = editor.frame.width }
            }
            return block
        }
        // Paste is there for a picture too, which a field of words alone wouldn't take.
        let validates = #selector(NSUserInterfaceValidations.validateUserInterfaceItem(_:))
        wrap(kind, validates) { before in
            let block: @convention(block) (AnyObject, AnyObject?) -> Bool = { editor, item in
                if (item as? NSValidatedUserInterfaceItem)?.action == pastes, let model, model.typingIn != nil, model.canPasteFiles { return true }
                return unsafeBitCast(before, to: Answers.self)(editor, validates, item)
            }
            return block
        }
    }

    private static var model: AppModel? { AppDelegate.shared?.model }

    /// The box that a drag's files go to: the one that is typed in, if the drag brings files or a picture alone.
    private static func box(for board: NSPasteboard) -> String? {
        guard let box = model?.typingIn else { return nil }
        if board.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) { return box }
        return board.string(forType: .string) == nil && board.availableType(from: [.png, .tiff]) != nil ? box : nil
    }

    /// Puts something before what a kind of view does for a message. What it did is handed to `make`, to go on with.
    static func wrap(_ kind: AnyClass, _ selector: Selector, _ make: (IMP) -> Any) {
        guard let method = class_getInstanceMethod(kind, selector) else { return }
        let new = imp_implementationWithBlock(make(method_getImplementation(method)))
        // What it has from the kind above it gets one of its own here. What is its own is changed.
        if !class_addMethod(kind, selector, new, method_getTypeEncoding(method)) {
            method_setImplementation(method, new)
        }
    }
}
