import StarfenKit
import SwiftUI

/// What an agent wrote, set as it meant it: headings, lists, code and tables, in the app's own type.
/// It is as wide as what is in it, up to the room there is.
struct MarkText: View {
    let text: String
    var size: CGFloat = 14
    var voice = MarkLook.Voice.agent
    /// Whether more of it is coming: then no sign shows of a mark that has no end yet.
    var isBeingWritten = false
    @Environment(\.theme) private var theme

    var body: some View {
        MarkPage(text: text, look: MarkLook(size: size, sky: theme.sky, voice: voice), isBeingWritten: isBeingWritten)
    }
}

private struct MarkPage: NSViewRepresentable, Equatable {
    let text: String
    let look: MarkLook
    let isBeingWritten: Bool

    func makeNSView(context: Context) -> MarkView { (isBeingWritten ? nil : MarkAhead.take(text, look)) ?? MarkView() }

    func updateNSView(_ view: MarkView, context: Context) {
        if isBeingWritten { view.write(text, look: look) } else { view.show(MarkSetter.parts(of: text, look), look: look) }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: MarkView, context: Context) -> CGSize? {
        // A row asks how wide its parts can get at most, to know which has room to give. Nobody shows it like that, so it
        // isn't set for it: no line of it is wider than all of its letters in a row.
        if proposal.width == .infinity { return CGSize(width: min(100_000, CGFloat(text.utf16.count) * look.size * 1.2 + 60), height: look.size * 1.5) }
        let width = proposal.width ?? 100_000
        if !view.isKnown(in: width) { MarkAhead.note(width, for: text, look, in: context.environment.talk) }
        return view.size(in: width)
    }
}
