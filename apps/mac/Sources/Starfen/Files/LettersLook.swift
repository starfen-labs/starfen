import AppKit
import StarfenKit
import SwiftUI

/// A file as it is written, in the colors of its language, with a number at each line. Only what is in sight is laid out, so
/// a long file is there as soon as a short one. Lines that are too wide go on under themselves.
struct LettersLook: NSViewRepresentable {
    let letters: Letters
    @Environment(\.theme) private var theme

    func makeNSView(context: Context) -> LettersScroll { LettersScroll() }
    func updateNSView(_ view: LettersScroll, context: Context) { view.show(letters, look: MarkLook(size: 12, sky: theme.sky)) }
}

final class LettersScroll: NSScrollView, LaysItselfOut {
    private let page = LettersPage.make()
    private var shown: Letters?
    private var look: MarkLook?
    private var setting: Task<Void, Never>?

    init() {
        super.init(frame: .zero)
        drawsBackground = false
        hasVerticalScroller = true
        autohidesScrollers = true
        scrollerStyle = .overlay
        automaticallyAdjustsContentInsets = false
        documentView = page
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not from a file") }

    /// What was set beside the main thread, on its way back.
    private nonisolated struct Ready: @unchecked Sendable {
        let text: NSAttributedString
        let starts: [Int]
    }

    func show(_ letters: Letters, look: MarkLook) {
        guard letters != shown || look != self.look else { return }
        let isNew = shown == nil
        (shown, self.look) = (letters, look)
        let ink = MarkInk.of(look)
        let plain = Self.plain(look, ink)
        // The words are there at once. Their colors come as soon as they are read.
        if isNew || letters.text.utf8.count < 20_000 { page.put(NSAttributedString(string: letters.text, attributes: plain.values), starts: Self.starts(letters.text), ink: ink.faint) }
        let colors = Dictionary(uniqueKeysWithValues: Code.Kind.allCases.map { ($0, ink.color($0)) })
        setting?.cancel()
        setting = Task { [weak self] in
            let ready = await Task.detached { () -> Ready in
                let text = NSMutableAttributedString(string: letters.text, attributes: plain.values)
                for token in Code.tokens(of: letters.text, language: letters.language, most: 400_000) where NSMaxRange(token.range) <= text.length {
                    if let color = colors[token.kind] { text.addAttribute(.foregroundColor, value: color, range: token.range) }
                }
                return Ready(text: text, starts: Self.starts(letters.text))
            }.value
            guard let self, !Task.isCancelled else { return }
            self.page.put(ready.text, starts: ready.starts, ink: ink.faint)
        }
    }

    /// How letters look before they have a color.
    private nonisolated struct Plain: @unchecked Sendable { let values: [NSAttributedString.Key: Any] }

    private static func plain(_ look: MarkLook, _ ink: MarkInk) -> Plain {
        let style = NSMutableParagraphStyle()
        (style.minimumLineHeight, style.maximumLineHeight) = (18, 18)
        style.defaultTabInterval = look.size * 2.4
        style.tabStops = []
        // What goes on under a line stands a little in, to be told from the next one.
        style.headIndent = 14
        return Plain(values: [.font: NSFont.monospacedSystemFont(ofSize: look.size, weight: .regular), .foregroundColor: ink.strong, .paragraphStyle: style, .baselineOffset: 1.5])
    }

    /// Where each line begins.
    private nonisolated static func starts(_ text: String) -> [Int] {
        var starts = [0], at = 0
        for letter in text.utf16 {
            at += 1
            if letter == 10 { starts.append(at) }
        }
        return starts
    }

    override func layout() {
        super.layout()
        page.fit(contentView.bounds.width, atLeast: contentView.bounds.height)
    }
}

/// The page that the letters stand on, with their numbers beside them.
private final class LettersPage: NSTextView {
    private var starts: [Int] = [0]
    private var ink = NSColor.labelColor
    private var column: CGFloat = 40
    // In TextKit 1 the storage owns the rest, and nobody else owns the storage.
    private var words = NSTextStorage()

    static func make() -> LettersPage {
        let storage = NSTextStorage()
        let manager = NSLayoutManager()
        manager.allowsNonContiguousLayout = true
        storage.addLayoutManager(manager)
        let container = NSTextContainer(size: NSSize(width: 100, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = true
        manager.addTextContainer(container)
        let view = LettersPage(frame: .zero, textContainer: container)
        view.words = storage
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = false
        view.drawsBackground = false
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.writingToolsBehavior = .none
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        view.textContainerInset = NSSize(width: 27, height: 10)
        return view
    }

    override var textContainerOrigin: NSPoint { NSPoint(x: column, y: 10) }

    func put(_ text: NSAttributedString, starts: [Int], ink: NSColor) {
        (self.starts, self.ink) = (starts, ink)
        let digits = String(starts.count).count
        column = max(2, CGFloat(digits)) * 7 + 26
        textContainerInset = NSSize(width: (column + 14) / 2, height: 10)
        // Another state of the same file: what is read stays where it is.
        let at = enclosingScrollView?.contentView.bounds.origin
        let picked = selectedRange()
        words.setAttributedString(text)
        if NSMaxRange(picked) <= text.length { setSelectedRange(picked) }
        if let at { scroll(at) }
        needsDisplay = true
    }

    func fit(_ width: CGFloat, atLeast height: CGFloat) {
        guard width > 0, frame.width != width || minSize.height != height else { return }
        (minSize, maxSize) = (NSSize(width: 0, height: height), NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude))
        setFrameSize(NSSize(width: width, height: max(frame.height, height)))
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let manager = layoutManager, let container = textContainer, words.length > 0 else { return }
        let origin = textContainerOrigin
        let glyphs = manager.glyphRange(forBoundingRect: rect.offsetBy(dx: -origin.x, dy: -origin.y), in: container)
        let letters = manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let style = NSMutableParagraphStyle()
        style.alignment = .right
        let look: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular), .foregroundColor: ink.withAlphaComponent(ink.alphaComponent * 0.72), .paragraphStyle: style]
        var line = first(at: letters.location)
        while line < starts.count, starts[line] <= NSMaxRange(letters) {
            let top: CGFloat
            if starts[line] < words.length {
                top = manager.lineFragmentRect(forGlyphAt: manager.glyphIndexForCharacter(at: starts[line]), effectiveRange: nil).minY
            } else {
                // The last line may have nothing in it.
                guard manager.extraLineFragmentRect.height > 0 else { break }
                top = manager.extraLineFragmentRect.minY
            }
            ("\(line + 1)" as NSString).draw(in: NSRect(x: 0, y: top + origin.y + 2.5, width: column - 13, height: 15), withAttributes: look)
            line += 1
        }
    }

    /// The line that a letter is in.
    private func first(at letter: Int) -> Int {
        var (low, high) = (0, starts.count - 1)
        while low < high {
            let middle = (low + high + 1) / 2
            if starts[middle] <= letter { low = middle } else { high = middle - 1 }
        }
        return low
    }
}

// MARK: Tables

/// A table that is written as text, with its first line as the names over the columns. Lines that are out of sight aren't made.
struct TableLook: NSViewRepresentable {
    let rows: SheetRows
    @Environment(\.theme) private var theme

    func makeCoordinator() -> Reader { Reader() }

    final class Scroll: NSScrollView, LaysItselfOut {}

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = Scroll()
        scroll.drawsBackground = false
        (scroll.hasVerticalScroller, scroll.hasHorizontalScroller, scroll.autohidesScrollers) = (true, true, true)
        scroll.scrollerStyle = .overlay
        scroll.automaticallyAdjustsContentInsets = false
        let table = Lines()
        table.headerView = Head(frame: NSRect(x: 0, y: 0, width: 100, height: 30))
        (table.dataSource, table.delegate) = (context.coordinator, context.coordinator)
        table.backgroundColor = .clear
        table.style = .plain
        table.rowHeight = 26
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.gridStyleMask = .solidHorizontalGridLineMask
        table.selectionHighlightStyle = .none
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.allowsColumnReordering = false
        scroll.documentView = table
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let table = scroll.documentView as? NSTableView else { return }
        let reader = context.coordinator
        guard reader.rows != rows || reader.theme != theme else { return }
        let isOther = reader.rows.names != rows.names || reader.theme != theme || table.tableColumns.isEmpty
        (reader.rows, reader.theme) = (rows, theme)
        table.gridColor = NSColor(theme.edge)
        if isOther {
            table.tableColumns.forEach(table.removeTableColumn)
            for (index, name) in rows.names.enumerated() {
                let column = NSTableColumn(identifier: .init("\(index)"))
                column.title = name
                column.width = reader.width(of: index)
                column.minWidth = 40
                column.headerCell = HeadCell(textCell: name)
                column.headerCell.alignment = rows.isNumber(index) ? .right : .left
                column.headerCell.textColor = NSColor(theme.text2)
                table.addTableColumn(column)
            }
        }
        table.reloadData()
    }

    final class Reader: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var rows = SheetRows("")
        var theme = Theme(sky: .night)
        private static let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)

        /// As wide as its longest word among the first lines, within limits.
        func width(of column: Int) -> CGFloat {
            let words = [rows.names[column]] + rows.rows.prefix(60).map { $0.indices.contains(column) ? $0[column] : "" }
            let widest = words.map { ($0 as NSString).size(withAttributes: [.font: Self.font]).width }.max() ?? 0
            return min(300, max(56, widest + 26))
        }

        func numberOfRows(in table: NSTableView) -> Int { rows.rows.count }

        func tableView(_ table: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
            guard let column, let index = Int(column.identifier.rawValue) else { return nil }
            let id = NSUserInterfaceItemIdentifier("cell")
            let field = table.makeView(withIdentifier: id, owner: nil) as? CellField ?? CellField(id)
            let line = rows.rows[row]
            field.words.stringValue = line.indices.contains(index) ? line[index] : ""
            field.words.textColor = NSColor(theme.text)
            field.words.font = Self.font
            field.words.alignment = rows.isNumber(index) ? .right : .left
            return field
        }
    }

    /// Has a line only under what is there, and none further down.
    private final class Lines: NSTableView {
        override func drawGrid(inClipRect clip: NSRect) {
            guard numberOfRows > 0 else { return }
            let end = min(clip.maxY, rect(ofRow: numberOfRows - 1).maxY - 1)
            if end > clip.minY { super.drawGrid(inClipRect: NSRect(x: clip.minX, y: clip.minY, width: clip.width, height: end - clip.minY)) }
        }
    }

    /// The names over the columns, without a ground or lines of their own.
    private final class Head: NSTableHeaderView {
        override func draw(_ dirtyRect: NSRect) {
            guard let table = tableView else { return }
            for (index, column) in table.tableColumns.enumerated() { column.headerCell.draw(withFrame: headerRect(ofColumn: index), in: self) }
        }
    }

    /// The name over a column, as far in as the words under it.
    private final class HeadCell: NSTableHeaderCell {
        override func draw(withFrame frame: NSRect, in view: NSView) {
            let style = NSMutableParagraphStyle()
            (style.alignment, style.lineBreakMode) = (alignment, .byTruncatingTail)
            let look: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11.5, weight: .semibold), .foregroundColor: textColor ?? .secondaryLabelColor, .paragraphStyle: style]
            (stringValue as NSString).draw(in: NSRect(x: frame.minX + 11, y: frame.midY - 8, width: max(0, frame.width - 22), height: 16), withAttributes: look)
        }
    }

    /// A word of the table, in the middle of its line.
    private final class CellField: NSView {
        let words = NSTextField(labelWithString: "")

        init(_ id: NSUserInterfaceItemIdentifier) {
            super.init(frame: .zero)
            identifier = id
            words.lineBreakMode = .byTruncatingTail
            words.isSelectable = true
            addSubview(words)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not from a file") }

        override func layout() {
            super.layout()
            words.frame = NSRect(x: 9, y: (bounds.height - 16) / 2, width: max(0, bounds.width - 18), height: 16)
        }
    }
}
