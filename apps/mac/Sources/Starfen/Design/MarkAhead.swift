import AppKit
import StarfenKit
import SwiftUI

/// Texts that are set before they are shown, a few at a time. What comes into a talk finds them ready, so nothing halts for
/// it while the user scrolls.
enum MarkAhead {
    /// A text as a talk is going to show it.
    struct Text: Hashable {
        var text: String
        var look: MarkLook
    }

    /// Whose talk a text is in: each gives its lines another room.
    enum Talk: Hashable { case fen, work }

    /// What decides how much room a text gets. One with parts has more around itself.
    private struct Room: Hashable {
        var talk: Talk
        var voice: MarkLook.Voice
        var size: CGFloat
        var hasParts: Bool

        init(_ text: Text, in talk: Talk) {
            (self.talk, voice, size, hasParts) = (talk, text.look.voice, text.look.size, text.text.hasParts)
        }
    }

    private static let most = 40
    private static var ready: [Text: MarkView] = [:]
    private static var rooms: [Room: CGFloat] = [:]
    private static var clearing: Task<Void, Never>?

    /// The view of a text, if it was set before. Only the first who asks for it gets it.
    static func take(_ text: String, _ look: MarkLook) -> MarkView? {
        ready.isEmpty ? nil : ready.removeValue(forKey: Text(text: text, look: look))
    }

    /// How much room a text got just now. The next one like it is likely to get as much.
    static func note(_ width: CGFloat, for text: String, _ look: MarkLook, in talk: Talk?) {
        guard let talk, width < 10_000 else { return }
        rooms[Room(Text(text: text, look: look), in: talk)] = width
    }

    /// Sets these. It stops again and again, for whatever moves meanwhile.
    static func set(_ texts: [Text], for talk: Talk) async {
        clearing?.cancel()
        var began = CACurrentMediaTime()
        for text in texts.suffix(most) where ready[text] == nil {
            let parts = MarkSetter.parts(of: text.text, text.look)
            if let width = rooms[Room(text, in: talk)] {
                let view = MarkView()
                view.show(parts, look: text.look)
                view.frame.size = view.size(in: width)
                view.layoutSubtreeIfNeeded()
                ready[text] = view
            }
            guard CACurrentMediaTime() - began > 0.004 else { continue }
            try? await Task.sleep(for: .milliseconds(10))
            began = CACurrentMediaTime()
        }
        // What nobody came for goes again.
        clearing = Task {
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { ready = [:] }
        }
    }

    /// What of a piece of work is said in sight. What a turn did on its way there is folded.
    static func texts(of items: [WorkItem], goesOn: Bool = false, sky: Sky) -> [Text] {
        let away = Folds.find(in: items, goesOn: goesOn).reduce(into: IndexSet()) { $0.insert(integersIn: $1.range) }
        return items.indices.filter { !away.contains($0) }.compactMap { index in
            switch items[index].kind {
            case .task(let text), .said(let text, _): Text(text: text, look: MarkLook(sky: sky, voice: .mine))
            case .answer(let text): Text(text: text, look: MarkLook(sky: sky))
            default: nil
            }
        }
    }

    /// What is said in the talk with the Personal Agent.
    static func texts(of thread: [Said], sky: Sky) -> [Text] {
        thread.compactMap { said in
            switch said.kind {
            case .user(let text): Text(text: text, look: MarkLook(sky: sky, voice: .mine))
            case .agent(let text, _, _): Text(text: text, look: MarkLook(sky: sky))
            default: nil
            }
        }
    }
}

private struct TalkKey: EnvironmentKey {
    static let defaultValue: MarkAhead.Talk? = nil
}

extension EnvironmentValues {
    /// Whose talk this is a part of, if it is part of one.
    var talk: MarkAhead.Talk? {
        get { self[TalkKey.self] }
        set { self[TalkKey.self] = newValue }
    }
}
