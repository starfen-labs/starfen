import StarfenKit
import SwiftUI

/// The name of a piece of work. It can be written anew right where it stands.
struct WorkTitle: View {
    let work: Work
    let place: Renaming.Place
    var size: CGFloat = 13
    var weight: Font.Weight = .semibold
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        let here = Renaming(work: work.id, place: place)
        ZStack(alignment: .leading) {
            if model.renaming == here {
                RenameField(name: work.title, size: size) { model.endRenaming(here, as: $0) }.transition(.uncovers)
            } else {
                Text(work.title).font(.ui(size, weight)).foregroundStyle(theme.text).lineLimit(1)
                    .turns([work.title, "\(weight)"]).transition(.identity)
            }
        }
        .animation(Motion.quick, value: work.title)
    }
}

extension AnyTransition {
    /// For a field that lies where the same words stand without it: they are there at once, and it fades off them.
    static let uncovers = AnyTransition.asymmetric(insertion: .identity, removal: .opacity)
}

/// A name while it is written: Return keeps it, and so does whatever leads elsewhere. Escape leaves it as it was.
struct RenameField: View {
    let name: String
    let size: CGFloat
    let hint: String
    let done: (String?) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var typed: String
    /// The name it began with.
    @State private var begun: String
    @FocusState private var isFocused: Bool
    @State private var isOver = false
    @State private var isThere = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        HintField(hint, text: $typed)
            .font(.ui(size, .medium))
            .foregroundStyle(theme.text)
            .lineLimit(1)
            .focused($isFocused)
            .onReturn { end(typed) }
            .onKeyPress(.escape) {
                guard !FieldDrops.isComposing else { return .ignored }
                end(nil)
                return .handled
            }
            .onChange(of: isFocused) { had, has in if had, !has { end(typed) } }
            .onDisappear { end(typed) }
            .task {
                // The menu that asked for this gives the keys back first.
                try? await Task.sleep(for: .milliseconds(60))
                isFocused = true
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(shape.fill(theme.well).opacity(isThere ? 1 : 0))
            .overlay(shape.strokeBorder(Brand.violet.opacity(0.9), lineWidth: 1.5).opacity(isThere ? 1 : 0))
            .onAppear { withAnimation(Motion.quick) { isThere = true } }
            // The words stay where they stood before.
            .padding(.horizontal, -6)
            .padding(.vertical, -2)
            .accessibilityLabel(hint)
    }

    init(name: String, size: CGFloat, hint: String = "Name of this work", done: @escaping (String?) -> Void) {
        (self.name, self.size, self.hint, self.done) = (name, size, hint, done)
        _typed = State(initialValue: name)
        _begun = State(initialValue: name)
    }

    private func end(_ name: String?) {
        guard !isOver else { return }
        isOver = true
        let had = isFocused
        // Where nothing was written, the name stays as it is, whatever it became meanwhile.
        done(name == begun ? nil : name)
        // Whoever wrote a name goes on writing in the talk that is open, unless they went to write elsewhere.
        Task { if had || AppDelegate.nobodyTypes { model.focus = model.boxInSight } }
    }
}

/// What can be done to a piece of work wherever it stands in a list.
struct WorkMenu: View {
    let work: Work
    let place: Renaming.Place
    @Environment(AppModel.self) private var model

    var body: some View {
        if work.elsewhere != nil {
            Button("Go On Here") { model.perform(.goOn(work: work.id)) }
        } else {
            Button("Rename…") { model.startRenaming(work.id, in: place) }
        }
        if model.world.work(work.id)?.hasChangedFiles == true { Button("What It Changed") { model.open(work.id, showing: .changes) } }
        if work.elsewhere == nil, work.state.isWorking { Button("Stop") { model.perform(.stop(work: work.id)) } }
        Divider()
        if place == .lane {
            Button("Show Alone") { model.board.turn(to: .one) }
            Button("Close Column") { model.board.close(work.id) }.disabled(model.board.standing.works.count < 2)
        } else {
            Button("Open Beside") { model.board.stand(work.id) }
        }
        Divider()
        Button("Archive") { model.board.archive([work.id]) }
        // What runs in another app is that app's.
        if work.elsewhere == nil { Button("Delete…", role: .destructive) { model.board.delete([work.id]) } }
    }
}
