import AppKit
import StarfenKit
import SwiftUI

/// A field with several lines that gets taller with each letter, also with those that an input method hasn't settled yet.
/// SwiftUI's own hears of such letters only once they are settled, and hides the lines that they have begun.
struct LinesField: View {
    /// The keys that a box may want for itself. The input method is asked first: what it takes never comes here.
    enum Key { case up, down, tab, escape, commandReturn }

    var hint: String
    /// What is written and settled.
    @Binding var text: String
    @Binding var isFocused: Bool
    /// How many lines it shows at most. More of them are scrolled.
    var most: Int
    var size: CGFloat = 13.5
    var weight: NSFont.Weight = .regular
    var tracking: CGFloat = 0
    var tint: Color?
    /// The box that files go to when they are dropped or pasted here. Without one they aren't taken.
    var box: String?
    var onReturn: () -> Void
    /// Whether the key was used.
    var onKey: (Key) -> Bool = { _ in false }

    /// All that stands in the field while some of it isn't settled, and nothing otherwise.
    @State private var unsettled = ""
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        LinesPlace(field: self, unsettled: $unsettled, ink: NSColor(theme.text), model: model)
            .background(alignment: .topLeading) {
                HintWords(words: hint, font: .ui(size, Font.Weight(weight)), isShown: text.isEmpty && unsettled.isEmpty).tracking(tracking)
            }
    }
}

private extension Font.Weight {
    init(_ weight: NSFont.Weight) { self = weight == .medium ? .medium : .regular }
}

private struct LinesPlace: NSViewRepresentable {
    let field: LinesField
    @Binding var unsettled: String
    let ink: NSColor
    let model: AppModel

    var looks: [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: field.size, weight: field.weight), .foregroundColor: ink, .kern: field.tracking]
    }

    func makeNSView(context: Context) -> LinesScroll { LinesScroll(for: self) }
    func updateNSView(_ scroll: LinesScroll, context: Context) { scroll.lines.update(to: self) }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView scroll: LinesScroll, context: Context) -> CGSize? {
        let width = proposal.width ?? 200
        return CGSize(width: width, height: scroll.lines.height(in: width.isFinite ? width : 10_000))
    }
}

/// What the lines lie in. It moves only when there are more than it shows, and else leaves the wheel to what is behind it.
final class LinesScroll: NSScrollView {
    let lines: LinesView

    fileprivate init(for place: LinesPlace) {
        lines = LinesView.make(for: place)
        super.init(frame: .zero)
        drawsBackground = false
        automaticallyAdjustsContentInsets = false
        verticalScrollElasticity = .none
        documentView = lines
    }

    required init?(coder: NSCoder) { nil }

    override func scrollWheel(with event: NSEvent) {
        if lines.frame.height > contentSize.height + 1 { super.scrollWheel(with: event) } else { nextResponder?.scrollWheel(with: event) }
    }
}

/// What Undo takes back in one field, and nowhere else in the window.
private final class Steps: NSObject, NSTextViewDelegate {
    let manager = UndoManager()
    func undoManager(for view: NSTextView) -> UndoManager? { manager }
}

final class LinesView: NSTextView {
    private var place: LinesPlace!
    private let room = LinesRoom()
    private let steps = Steps()
    /// The settled words as both sides knew them last. Only what differs from that is a change from outside.
    private var given = ""
    /// Whether SwiftUI wanted it to have the keys when it was last heard.
    private var wanted = false
    private var isTaking = false
    private var isMarking = false
    /// The key that is being pressed.
    private var press: NSEvent?

    fileprivate static func make(for place: LinesPlace) -> LinesView {
        let view = LinesView(usingTextLayoutManager: false)
        view.place = place
        // As the system sets up the fields of its own.
        view.isRichText = false
        view.allowsUndo = true
        view.delegate = view.steps
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.writingToolsBehavior = .limited
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = true
        view.maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        view.autoresizingMask = .width
        view.updateDragTypeRegistration()
        return view
    }

    fileprivate func height(in width: CGFloat) -> CGFloat { room.height(of: string, in: width, most: place.field.most, like: place.looks) }

    // MARK: What comes from SwiftUI

    fileprivate func update(to new: LinesPlace) {
        let isFirst = typingAttributes[.kern] == nil, old = place!
        place = new
        if isFirst || old.ink != new.ink || old.field.size != new.field.size {
            typingAttributes = new.looks
            font = new.looks[.font] as? NSFont
            textColor = new.ink
        }
        insertionPointColor = new.field.tint.map { NSColor($0) } ?? .controlAccentColor
        setAccessibilityLabel(new.field.hint)
        if new.field.text != given {
            given = new.field.text
            // In the middle of an update the input method mustn't be asked, and it only is for a field in use.
            if window?.firstResponder === self { AfterEvent.run { [weak self] in self?.write() } } else { write() }
        }
        guard new.field.isFocused != wanted else { return }
        wanted = new.field.isFocused
        Task { wanted ? await takeKeys() : leaveKeys() }
    }

    /// Writes what was set from outside, such as nothing after a message went out.
    private func write() {
        guard string != given else { return }
        if hasMarkedText() { inputContext?.discardMarkedText() }
        string = given
        typingAttributes = place.looks
        steps.manager.removeAllActions()
        setSelectedRange(NSRange(location: (given as NSString).length, length: 0))
        scrollRangeToVisible(selectedRange())
        tell()
        enclosingScrollView?.invalidateIntrinsicContentSize()
    }

    /// A field that is only just there can't always take the keys, so it tries until it has them.
    private func takeKeys() async {
        guard !isTaking else { return }
        isTaking = true
        for _ in 0..<30 {
            guard wanted else { break }
            if let window, window.firstResponder === self || window.makeFirstResponder(self) { break }
            try? await Task.sleep(for: .milliseconds(20))
        }
        isTaking = false
        tellKeys()
    }

    private func leaveKeys() {
        if !wanted, window?.firstResponder === self { window?.makeFirstResponder(nil) }
    }

    // MARK: What SwiftUI hears

    /// Passes on what is settled. Letters that aren't only make the field taller.
    private func tell() {
        guard !isMarking else { return }
        let has = hasMarkedText(), all = has ? string : ""
        if !has, string != given {
            given = string
            place.field.text = string
        }
        if place.unsettled != all { place.unsettled = all }
    }

    override func didChangeText() {
        super.didChangeText()
        tell()
        enclosingScrollView?.invalidateIntrinsicContentSize()
    }

    override func setMarkedText(_ words: Any, selectedRange: NSRange, replacementRange: NSRange) {
        isMarking = true
        super.setMarkedText(words, selectedRange: selectedRange, replacementRange: replacementRange)
        isMarking = false
        tell()
    }

    override func unmarkText() {
        super.unmarkText()
        tell()
    }

    /// Settles the letters as they are, so that none is left behind when a click sends the message.
    static func settle() {
        guard let view = NSApp.windows.lazy.compactMap({ $0.firstResponder as? LinesView }).first(where: { $0.hasMarkedText() }) else { return }
        view.unmarkText()
        view.inputContext?.discardMarkedText()
    }

    private func tellKeys() {
        guard !isTaking else { return }
        let has = window?.firstResponder === self
        // What is only told here isn't a wish: a click may have changed it again by the time it comes back.
        wanted = has
        if place.field.isFocused != has { place.field.isFocused = has }
    }

    override func becomeFirstResponder() -> Bool {
        let does = super.becomeFirstResponder()
        // It can come in the middle of an update, and who has the keys is sure only after.
        Task { tellKeys() }
        return does
    }

    override func resignFirstResponder() -> Bool {
        let does = super.resignFirstResponder()
        Task { tellKeys() }
        return does
    }

    // MARK: Keys

    override func keyDown(with event: NSEvent) {
        let isReturn = event.keyCode == 36 || event.keyCode == 76
        if isReturn, event.modifierFlags.contains(.command), !hasMarkedText(), place.field.onKey(.commandReturn) { return }
        press = event
        super.keyDown(with: event)
        press = nil
    }

    /// What a key means, once the input method has left it alone.
    override func doCommand(by selector: Selector) {
        let field = place.field
        switch selector {
        case #selector(insertNewline(_:)):
            // Held down, it's still one Return.
            if press?.modifierFlags.contains(.shift) == true { insertNewlineIgnoringFieldEditor(nil) } else if press?.isARepeat != true { field.onReturn() }
        case #selector(insertLineBreak(_:)): insertNewlineIgnoringFieldEditor(nil)
        case #selector(moveUp(_:)): if !field.onKey(.up) { super.doCommand(by: selector) }
        case #selector(moveDown(_:)): if !field.onKey(.down) { super.doCommand(by: selector) }
        case #selector(insertTab(_:)): if !field.onKey(.tab) { window?.selectNextKeyView(nil) }
        case #selector(insertBacktab(_:)): window?.selectPreviousKeyView(nil)
        case #selector(cancelOperation(_:)): if !field.onKey(.escape) { nextResponder?.tryToPerform(selector, with: nil) }
        default: super.doCommand(by: selector)
        }
    }

    // MARK: Files

    override func paste(_ sender: Any?) {
        if let box = place.field.box, place.model.paste(into: box) { return }
        super.paste(sender)
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        // Paste is there for a picture too, which a field of words alone wouldn't take.
        if item.action == #selector(paste(_:)), place.field.box != nil, place.model.canPasteFiles { return true }
        return super.validateUserInterfaceItem(item)
    }

    /// Without a box of its own it leaves files to what lies around it.
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        place?.field.box == nil ? [] : super.acceptableDragTypes + [.fileURL, .png, .tiff]
    }

    override func updateDragTypeRegistration() {
        let kinds = acceptableDragTypes
        if kinds.isEmpty { unregisterDraggedTypes() } else { registerForDraggedTypes(kinds) }
    }

    /// The box that the files of a drag go to, if it brings any, or a picture alone.
    private func box(for drag: any NSDraggingInfo) -> String? {
        let board = drag.draggingPasteboard
        if board.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) { return place.field.box }
        return board.string(forType: .string) == nil && board.availableType(from: [.png, .tiff]) != nil ? place.field.box : nil
    }

    override func draggingEntered(_ drag: any NSDraggingInfo) -> NSDragOperation {
        guard let box = box(for: drag) else { return super.draggingEntered(drag) }
        place.model.dropping = box
        return .copy
    }

    override func draggingUpdated(_ drag: any NSDraggingInfo) -> NSDragOperation { box(for: drag) == nil ? super.draggingUpdated(drag) : .copy }

    override func draggingExited(_ drag: (any NSDraggingInfo)?) {
        place.model.dropping = nil
        super.draggingExited(drag)
    }

    override func prepareForDragOperation(_ drag: any NSDraggingInfo) -> Bool { box(for: drag) != nil || super.prepareForDragOperation(drag) }

    override func performDragOperation(_ drag: any NSDraggingInfo) -> Bool {
        guard let box = box(for: drag) else { return super.performDragOperation(drag) }
        place.model.dropping = nil
        return place.model.take(from: drag.draggingPasteboard, into: box)
    }

    override func concludeDragOperation(_ drag: (any NSDraggingInfo)?) {
        if let drag, box(for: drag) != nil { return }
        super.concludeDragOperation(drag)
    }
}
