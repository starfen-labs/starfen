import AppKit
import StarfenKit
import SwiftUI

/// Stands where the box to write in would be, under work that runs outside of Starfen: where that is, and the way
/// to go on with it here.
struct ElsewhereBar: View {
    let work: Work
    let there: Elsewhere
    /// In a narrow place: only where it is, and the button.
    var isNarrow = false
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var isGoing = false

    private var waits: Bool { work.state.need != nil }

    private var words: String {
        if there.isOver { return "Closed \(there.place)" }
        if waits { return "Waits for you \(there.place)" }
        return "\(work.state.isWorking ? "Runs" : "Open") \(there.place)"
    }

    private var note: String {
        if there.isOver { return "it can go on here" }
        if waits { return "answer it there" }
        return "what happens there shows here"
    }

    var body: some View {
        // Looked for when the bar is drawn: the app of a session doesn't change.
        let host = model.host(of: work.id)
        HStack(spacing: 9) {
            Group {
                if waits, there.host == nil {
                    StatusDot(light: .ember, size: 7)
                } else {
                    AppSign(there: there, size: 13).foregroundStyle(theme.text2)
                }
            }
            .frame(width: 18)
            .contentTransition(.opacity)
            HStack(spacing: 6) {
                Text(words).font(.ui(isNarrow ? 12 : 13, .semibold)).foregroundStyle(theme.text)
                    .contentTransition(.opacity)
                    .layoutPriority(1)
                if !isNarrow {
                    Text("· \(note)").font(.ui(12.5)).foregroundStyle(theme.text3).contentTransition(.opacity)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 6)
            if let host, !isNarrow {
                Button("Show \(there.app ?? "it there")") { host.comeForward() }
                    .buttonStyle(.star(waits ? .ask : .plain, size: .small))
                    .fixedSize()
                    .help("Bring the window forward in which it runs")
            }
            Button {
                isGoing = true
                model.perform(.goOn(work: work.id))
                Task {
                    try? await Task.sleep(for: .seconds(3))
                    isGoing = false
                }
            } label: {
                Text(isGoing ? "One moment…" : isNarrow ? "Go on" : "Go on here").turns(isGoing)
            }
            .buttonStyle(.star(there.isOver ? .go : .plain, size: .small))
            .fixedSize()
            .disabled(isGoing)
            .help(there.isOver ? "Go on with it, with all it knew" : "Go on in a copy that knows all of this. The one \(there.place) stays as it is.")
        }
        .padding(.leading, isNarrow ? 8 : 12)
        .padding(.trailing, isNarrow ? 4 : 6)
        .frame(maxWidth: .infinity)
        .frame(height: isNarrow ? 34 : 40)
        .glass(.control, radius: isNarrow ? 17 : 20)
        .animation(Motion.quick, value: "\(words)\(isGoing)")
    }
}

/// The app that a session runs in: its own icon if it is on this Mac, as large as a symbol of that size looks.
struct AppSign: View {
    let there: Elsewhere
    let size: CGFloat

    var body: some View {
        if let host = there.host {
            Image(nsImage: AppIcons.icon(at: host.path)).resizable().interpolation(.high).frame(width: size * 1.35, height: size * 1.35)
        } else {
            Image(systemName: symbol).font(.system(size: size, weight: .medium))
        }
    }

    private var symbol: String {
        switch there.app {
        case "Terminal": "apple.terminal"
        case "Agent View": "rectangle.stack"
        default: "macwindow"
        }
    }
}

/// The icons of apps on this Mac. Each is asked for once.
private enum AppIcons {
    private static var known: [String: NSImage] = [:]

    static func icon(at path: String) -> NSImage {
        if let icon = known[path] { return icon }
        let icon = NSWorkspace.shared.icon(forFile: path)
        known[path] = icon
        return icon
    }
}
