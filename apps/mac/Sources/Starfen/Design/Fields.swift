import AppKit
import SwiftUI

/// A field to type in. Its hint isn't the field's own `prompt`: when that changes, the field begins its writing anew in the middle of
/// an update, which asks the input method, and the app can stand still for good, as at Return.
struct HintField: View {
    private let hint: String
    @Binding private var text: String
    private let axis: Axis
    private let font: Font?
    private let color: Color?

    /// The font and the color are those of the hint, where they aren't as usual.
    init(_ hint: String, text: Binding<String>, axis: Axis = .horizontal, font: Font? = nil, color: Color? = nil) {
        (self.hint, self.axis, self.font, self.color) = (hint, axis, font, color)
        _text = text
    }

    var body: some View {
        TextField("", text: $text, axis: axis).textFieldStyle(.plain).hint(hint, while: text.isEmpty, font: font, color: color)
    }
}

private struct FieldHint: ViewModifier {
    let words: String
    let isEmpty: Bool
    let font: Font?
    let color: Color?
    /// The letters that an input method hasn't settled yet are in the field, but not in the text.
    @State private var hasLetters = false
    @FocusState private var isMine: Bool
    @Environment(\.font) private var usual
    @Environment(\.multilineTextAlignment) private var lines

    func body(content: Content) -> some View {
        let isShown = isEmpty && !hasLetters, side = lines == .center ? HorizontalAlignment.center : .leading
        content
            .focused($isMine)
            .background(alignment: Alignment(horizontal: side, vertical: .firstTextBaseline)) {
                HintWords(words: words, font: font ?? usual, color: color, side: side, isShown: isShown)
            }
            .accessibilityLabel(words)
            // The editor is there a moment after the field has the keys.
            .onChange(of: isMine) { if isMine { Task { FieldDrops.teachTheOneInUse() } } }
            .onReceive(NotificationCenter.default.publisher(for: NSText.didChangeNotification)) { _ in
                let has = isMine && FieldDrops.isComposing
                if hasLetters != has { hasLetters = has }
            }
    }
}

/// The words of a hint. Another one fades in.
struct HintWords: View {
    let words: String
    let font: Font?
    var color: Color?
    var side = HorizontalAlignment.leading
    let isShown: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        Text(words).font(font).foregroundStyle(color ?? theme.text3).lineLimit(1)
            .turns(words, .swaps, alignment: Alignment(horizontal: side, vertical: .firstTextBaseline))
            .animation(.easeOut(duration: 0.25), value: words)
            // The first letter takes its place at once.
            .opacity(isShown ? 1 : 0).animation(nil, value: isShown)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

extension FocusState<Bool>.Binding {
    /// Gives a field the keys. One that is only just there can't always take them, so it is asked until it has them.
    func take() async {
        for _ in 0..<30 {
            wrappedValue = true
            try? await Task.sleep(for: .milliseconds(20))
            if wrappedValue || Task.isCancelled { return }
        }
    }
}

extension View {
    /// Gives a field the keys as it comes.
    func takesKeys(_ isFocused: FocusState<Bool>.Binding) -> some View { task { await isFocused.take() } }

    /// Does something at Return, and begins a new line with Shift, while the field goes on. By `onSubmit` it would end and begin again
    /// within the key: what changes just then has it ask the input method in the middle of an update, and the app could stand still.
    func onReturn(_ action: @escaping () -> Void) -> some View {
        onKeyPress(keys: [.return, KeyEquivalent("\u{3}")]) { press in
            guard !FieldDrops.isComposing else { return .ignored }
            // The system would take it for Return alone, and what isn't finished would be sent.
            if press.modifiers.contains(.shift), press.modifiers.isDisjoint(with: [.control, .option, .command]), FieldDrops.breakLine() { return .handled }
            guard press.modifiers.isDisjoint(with: [.shift, .control, .option, .command]) else { return .ignored }
            // Held down, it's still one Return.
            if press.phase == .down { action() }
            return .handled
        }
        // An input method may hand the key on, and by then the field has ended already.
        .onSubmit { AfterEvent.run(action) }
    }

    /// What a field says while nothing is in it. Another one fades in.
    func hint(_ words: String, while isEmpty: Bool, font: Font? = nil, color: Color? = nil) -> some View {
        modifier(FieldHint(words: words, isEmpty: isEmpty, font: font, color: color))
    }

    /// Makes the whole place around a field one to click on, and not its line of words alone.
    func typesAnywhere() -> some View { background { FieldGround().pointerStyle(.horizontalText) } }
}

/// Does something once the event that goes on now is over. What is in a queue has its turn in the middle of it too, as the system
/// goes on with that while it waits for an input method. Only the next event doesn't come before this one is done.
enum AfterEvent {
    private static var waiting: [() -> Void] = []
    private static let next = NSEvent.addLocalMonitorForEvents(matching: .applicationDefined) { event in
        let now = waiting
        waiting = []
        now.forEach { $0() }
        return event
    }

    static func run(_ action: @escaping () -> Void) {
        _ = next
        waiting.append(action)
        let turn = NSEvent.otherEvent(
            with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0,
            context: nil, subtype: 0, data1: 0, data2: 0
        )
        if let turn { NSApp.postEvent(turn, atStart: true) }
    }
}

/// What lies around a field and hands it the clicks. Whoever asks whether a click is on a field asks for this too.
protocol TakesClicksForField: NSView {}

/// The ground around a field. A click on it brings the caret to the letter that is nearest, and pulling selects from there.
private struct FieldGround: NSViewRepresentable {
    final class Ground: NSView, TakesClicksForField {
        private weak var field: NSView?
        /// The letters that the button went down at.
        private var from = NSRange()

        private var editor: NSTextView? { field as? LinesView ?? (field as? NSTextField)?.currentEditor() as? NSTextView }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            field = nearest
            guard let field else { return super.mouseDown(with: event) }
            if editor == nil || (field is LinesView && window?.firstResponder !== field) { window?.makeFirstResponder(field) }
            from = event.modifierFlags.contains(.shift) ? editor?.selectedRange() ?? NSRange() : letters(at: event)
            select(to: event)
        }

        override func mouseDragged(with event: NSEvent) { select(to: event) }

        private func select(to event: NSEvent) { editor?.setSelectedRange(NSUnionRange(from, letters(at: event))) }

        /// The caret's place that is nearest, the word there for a second click, and all of its line for a third.
        private func letters(at event: NSEvent) -> NSRange {
            guard let editor else { return NSRange() }
            let at = editor.convert(event.locationInWindow, from: nil), line = editor.bounds.insetBy(dx: 0, dy: 1)
            let caret = NSRange(location: editor.characterIndexForInsertion(at: CGPoint(x: at.x, y: min(max(at.y, line.minY), line.maxY))), length: 0)
            guard event.clickCount > 1 else { return caret }
            return editor.selectionRange(forProposedRange: caret, granularity: event.clickCount == 2 ? .selectByWord : .selectByParagraph)
        }

        /// The field that lies over this ground. The nearest are looked through first, as other pages lie at the same place.
        private var nearest: NSView? {
            let place = convert(bounds, to: nil)
            return sequence(first: self, next: \.superview).lazy.compactMap { $0.field(at: place) }.first
        }
    }

    func makeNSView(context: Context) -> Ground { Ground() }
    func updateNSView(_ ground: Ground, context: Context) {}
}

private extension NSView {
    /// The field to type in at a place of the window. It is looked for from the front, as a long talk lies behind its box, and
    /// in a loop: `first` of what is lazy asks twice for each, so twice as often with every level.
    func field(at place: CGRect) -> NSView? {
        if self is LinesView || (self as? NSTextField)?.isEditable == true, convert(bounds, to: nil).intersects(place) { return self }
        for view in subviews.reversed() where !view.isHidden {
            if let field = view.field(at: place) { return field }
        }
        return nil
    }
}
