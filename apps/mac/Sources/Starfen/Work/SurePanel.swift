import StarfenKit
import SwiftUI

/// Asks before work is deleted for good, or stopped to be archived. Only its button is a yes: Return is one where nothing is
/// lost by it, and never where something is deleted.
struct SurePanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var asks: WorkAsk?
    @FocusState private var isFocused: Bool

    var body: some View {
        // What was asked stays in sight while the panel goes.
        ZStack { if let asks = asks ?? model.board.asks { card(asks) } }
            .onAppear { asks = model.board.asks }
    }

    private func card(_ ask: WorkAsk) -> some View {
        let isGrave = ask.act == .delete
        return VStack(spacing: 6) {
            Text(ask.title).font(.ui(15, .bold)).foregroundStyle(theme.text)
            Text(ask.note).font(.ui(13)).lineSpacing(3).foregroundStyle(theme.text2)
            HStack(spacing: 9) {
                Button("Cancel") { model.overlay = nil }.buttonStyle(.star(.plain, size: .roomy, wide: true)).keyboardShortcut(.cancelAction)
                Button(isGrave ? "Delete" : "Stop and archive", action: yes).buttonStyle(.star(isGrave ? .danger : .violet, size: .roomy, wide: true))
            }
            .padding(.top, 11)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.init(top: 22, leading: 20, bottom: 18, trailing: 20))
        .frame(width: 340)
        .glass(.solid, radius: 24)
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        .takesKeys($isFocused)
        .onKeyPress(.return) {
            guard !isGrave else { return .ignored }
            yes()
            return .handled
        }
        .onExitCommand { model.overlay = nil }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    /// The second click of a double click was meant for the button that asked for this.
    private func yes() {
        if let event = NSApp.currentEvent, event.type == .leftMouseUp, event.clickCount > 1 { return }
        model.board.isSure()
    }
}
