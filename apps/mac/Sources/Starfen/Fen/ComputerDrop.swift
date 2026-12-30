import StarfenKit
import SwiftUI

/// Its computer is on: a drop of glass at the top of the talk, as a piece of work has one for what runs behind it. A click
/// shows its screen (⌘J). It says more while the pointer is on it, and for a moment when something changed there.
struct ComputerDrop: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @Environment(\.isPicture) private var isPicture
    @Held({ $0.glance }) private var glance: ComputerGlance?
    @Held({ $0.world.personal.name }) private var name: String
    @State private var tells = false
    @State private var isOver = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if let glance {
                drop(glance).transition(.scale(scale: 0.6, anchor: .topTrailing).combined(with: .opacity))
            }
        }
        .animation(Motion.spring, value: glance)
        .animation(Motion.fold, value: tells || isOver)
        .task(id: glance) {
            guard glance != nil else { return tells = false }
            tells = true
            guard !isPicture, (try? await Task.sleep(for: .seconds(2.6))) != nil else { return }
            tells = false
        }
    }

    private func drop(_ glance: ComputerGlance) -> some View {
        let words = glance.words(for: name), says = tells || isOver
        return Button {
            model.showScreen()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "desktopcomputer").font(.system(size: 12, weight: .semibold)).foregroundStyle(theme.text2)
                sign(glance).frame(width: 13, height: 14)
                if says {
                    Text(words).font(.ui(12.5, .semibold)).foregroundStyle(glance == .using || glance == .idle ? theme.text : theme.text(.ember))
                        .lineLimit(1).fixedSize()
                        .transition(.opacity)
                    Text("⌘J").font(.round(11, .medium)).foregroundStyle(theme.text3).fixedSize().transition(.opacity)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 32)
            .clipShape(Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
        .glass(.control, radius: 16)
        .located(by: model.screenDrop)
        .hovers($isOver)
        .help("\(words) (⌘J)")
        .accessibilityLabel(words)
        .accessibilityHint("Shows its screen")
    }

    /// Who is at it, as a small sign: the agent at work, the agent waiting, nobody, or the user.
    @ViewBuilder private func sign(_ glance: ComputerGlance) -> some View {
        switch glance {
        case .using: Equalizer(light: .violet)
        case .asks: StatusDot(light: .ember, size: 7)
        case .idle: StatusDot(light: .green, size: 7)
        case .yours: Image(systemName: "cursorarrow").font(.system(size: 11, weight: .bold)).foregroundStyle(theme.text(.ember))
        }
    }
}
