import AppKit
import StarfenKit
import SwiftUI

/// Lines of a file in the colors of its language, each with its number: what came in stands on green, and what went on red.
/// The numbers stay where they are when a hand goes sideways through lines that are too wide.
struct CodePage: View {
    struct Line: Equatable {
        var number: Int
        var text: String
        var kind = DiffLine.Kind.same
    }

    let lines: [Line]
    /// Whose lines they are. Its name tells the language.
    let file: String
    var size: CGFloat = 11.5
    /// The room of a line.
    var height: CGFloat = 20
    /// Whether what came and went also has a sign, as a change has it.
    var hasSigns = false
    /// Whether the last line is still being written.
    var isBeingWritten = false
    @Environment(\.theme) private var theme
    @Environment(\.stillSky) private var stillSky
    @Environment(\.isResting) private var isResting

    var body: some View {
        CodeRows(
            lines: lines, language: Code.language(of: file), look: MarkLook(size: size, sky: theme.sky), height: height,
            hasSigns: hasSigns, isBeingWritten: isBeingWritten, isStill: stillSky, isResting: isResting
        )
    }
}

private struct CodeRows: NSViewRepresentable {
    let lines: [CodePage.Line]
    let language: String
    let look: MarkLook
    let height: CGFloat
    let hasSigns: Bool
    let isBeingWritten: Bool
    let isStill: Bool
    let isResting: Bool

    func makeNSView(context: Context) -> CodeRowsView { CodeRowsView() }

    func updateNSView(_ view: CodeRowsView, context: Context) {
        view.show(lines, language: language, look: look, height: height, hasSigns: hasSigns)
        view.caret(isBeingWritten, isStill: isStill, isPaused: isResting)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: CodeRowsView, context: Context) -> CGSize? {
        let whole = nsView.size
        guard let width = proposal.width, width.isFinite else { return whole }
        // It takes the room that it is given: the grounds of its lines go to the edge.
        return CGSize(width: max(width, 40), height: whole.height)
    }
}

final class CodeRowsView: NSView, LaysItselfOut {
    private struct Shown: Equatable {
        var lines: [CodePage.Line] = []
        var language = ""
        var look = MarkLook()
        var height: CGFloat = 20
        var hasSigns = false
    }

    private static let edge: CGFloat = 12
    private static let air: CGFloat = 8

    private var shown = Shown()
    private let numbers = WordsView.make()
    private let words = WordsView.make()
    private let came = CAShapeLayer()
    private let went = CAShapeLayer()
    private var side: SideScroll?
    private var blink: BreathView?

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = true
        for ground in [came, went] { layer?.addSublayer(ground) }
        // The numbers belong to the page, and aren't taken along with what is selected.
        numbers.isSelectable = false
        [numbers, words].forEach(addSubview)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not from a file") }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self || hit === numbers ? nil : hit
    }

    func show(_ lines: [CodePage.Line], language: String, look: MarkLook, height: CGFloat, hasSigns: Bool) {
        let new = Shown(lines: lines, language: language, look: look, height: height, hasSigns: hasSigns)
        guard new != shown else { return }
        shown = new
        let ink = MarkInk.of(look)
        let style = NSMutableParagraphStyle()
        (style.minimumLineHeight, style.maximumLineHeight) = (height, height)
        style.defaultTabInterval = look.size * 2.4
        style.tabStops = []
        style.lineBreakMode = .byClipping
        let font = NSFont.monospacedSystemFont(ofSize: look.size, weight: .regular)
        let plain: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: ink.strong, .paragraphStyle: style, .markBelow: below(height, look.size)]
        let code = NSMutableAttributedString(string: lines.map(\.text).joined(separator: "\n"), attributes: plain)
        for token in Code.tokens(of: code.string, language: language) where NSMaxRange(token.range) <= code.length {
            code.addAttribute(.foregroundColor, value: ink.color(token.kind), range: token.range)
        }
        words.show(code)
        let column = NSMutableAttributedString()
        // A room that isn't seen keeps the numbers under each other where a line has no sign.
        let signs: [DiffLine.Kind: String] = [.added: " +", .removed: " −", .same: "\u{00A0}\u{00A0}"]
        let atEnd = style.mutableCopy() as? NSMutableParagraphStyle ?? style
        atEnd.alignment = .right
        for (index, line) in lines.enumerated() {
            let color = line.kind == .added ? ink.color(.added) : line.kind == .removed ? ink.color(.removed) : ink.faint
            var marks = plain
            marks[.foregroundColor] = color
            marks[.paragraphStyle] = atEnd
            column.append(NSAttributedString(string: "\(line.number)" + (hasSigns ? signs[line.kind] ?? "" : "") + (index < lines.count - 1 ? "\n" : ""), attributes: marks))
        }
        numbers.show(column)
        came.fillColor = ink.came.cgColor
        went.fillColor = ink.went.cgColor
        needsLayout = true
        setAccessibilityLabel("\(lines.count) lines of code")
    }

    func caret(_ isThere: Bool, isStill: Bool, isPaused: Bool) {
        guard isThere else {
            blink?.removeFromSuperview()
            blink = nil
            return
        }
        let blink = blink ?? BreathView()
        if self.blink == nil {
            self.blink = blink
            (blink.color, blink.blinks, blink.seconds) = (Light.green.layerColor(), true, 0.5)
            words.addSubview(blink)
        }
        (blink.isStill, blink.isPaused) = (isStill, isPaused)
        needsLayout = true
    }

    /// The room that the numbers take, with their signs.
    private var column: CGFloat {
        let digits = String(shown.lines.map(\.number).max() ?? 0).count
        return max(2, CGFloat(digits) + (shown.hasSigns ? 2 : 0)) * shown.look.size * 0.605 + 4
    }

    /// How large it is with all that is in it.
    var size: CGSize {
        CGSize(width: Self.edge * 2 + column + 14 + words.size(in: 100_000).width, height: CGFloat(shown.lines.count) * shown.height + Self.air * 2)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let (greens, reds) = (CGMutablePath(), CGMutablePath())
        for (index, line) in shown.lines.enumerated() where line.kind != .same {
            let row = CGRect(x: 0, y: Self.air + CGFloat(index) * shown.height, width: bounds.width, height: shown.height)
            (line.kind == .added ? greens : reds).addRect(row)
        }
        (came.path, went.path) = (greens, reds)
        CATransaction.commit()
        let high = CGFloat(shown.lines.count) * shown.height
        _ = numbers.size(in: column)
        numbers.place(NSRect(x: Self.edge, y: Self.air, width: column, height: high))
        let start = Self.edge + column + 14
        let size = words.size(in: 100_000)
        let room = bounds.width - start - Self.edge
        // The caret stands where the last line ends, and needs a place there.
        if let blink {
            let last = lastLine
            blink.frame = NSRect(x: last.maxX + WordsView.air.width + 1, y: last.minY + WordsView.air.height + (shown.height - 13) / 2, width: 6, height: 13)
        }
        if size.width + (blink == nil ? 0 : 8) <= room + 0.5 {
            if side != nil {
                side?.removeFromSuperview()
                side = nil
                addSubview(words)
            }
            words.place(NSRect(x: start, y: Self.air, width: max(room, 0), height: high))
        } else {
            let side = side ?? SideScroll()
            if self.side == nil {
                self.side = side
                side.hold(words)
                addSubview(side)
            }
            side.frame = NSRect(x: start - 6, y: Self.air - 1, width: max(0, bounds.width - start + 6), height: high + 2)
            side.show(CGSize(width: size.width + (blink == nil ? 0 : 8), height: high), before: 6, after: Self.edge)
        }
    }

    /// Where the last line is, in the words.
    private var lastLine: CGRect {
        guard let manager = words.layoutManager, manager.numberOfGlyphs > 0 else { return CGRect(x: 0, y: 0, width: 0, height: shown.height) }
        let isEmpty = shown.lines.last?.text.isEmpty ?? true
        let used = isEmpty ? manager.extraLineFragmentUsedRect : manager.lineFragmentUsedRect(forGlyphAt: manager.numberOfGlyphs - 1, effectiveRange: nil)
        return CGRect(x: used.minX, y: CGFloat(shown.lines.count - 1) * shown.height, width: used.width, height: shown.height)
    }
}

/// One line of code in its colors, such as a command that an agent wants to run.
struct CodeLineText: View {
    let text: String
    var language = "sh"
    /// The sky that it is under, where that isn't the window's own.
    var sky: Sky?
    @Environment(\.theme) private var theme

    var body: some View { Text(Self.colored(text, language, under: sky ?? theme.sky)) }

    private static var kept: [Key: AttributedString] = [:]

    private struct Key: Hashable {
        let text: String
        let language: String
        let sky: Sky
    }

    private static func colored(_ text: String, _ language: String, under sky: Sky) -> AttributedString {
        let key = Key(text: text, language: language, sky: sky)
        if let line = kept[key] { return line }
        let ink = MarkInk.of(MarkLook(sky: sky))
        let whole = text as NSString
        var (line, at) = (AttributedString(), 0)
        func add(_ range: NSRange, _ color: NSColor) {
            guard range.length > 0 else { return }
            var part = AttributedString(whole.substring(with: range))
            part.foregroundColor = Color(nsColor: color)
            line += part
        }
        for token in Code.tokens(of: text, language: language) {
            add(NSRange(location: at, length: token.range.location - at), ink.strong)
            add(token.range, ink.color(token.kind))
            at = NSMaxRange(token.range)
        }
        add(NSRange(location: at, length: whole.length - at), ink.strong)
        if kept.count > 300 { kept.removeAll() }
        kept[key] = line
        return line
    }
}
