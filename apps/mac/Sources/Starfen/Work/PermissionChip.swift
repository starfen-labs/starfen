import StarfenKit
import SwiftUI

/// How far the agent may go in this work, in the box where it is told more. It is only there while that isn't
/// what the user set for the agent: then this piece of work is on a longer lead than others, or on a shorter one.
struct PermissionChip: View {
    let work: Work
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    /// Whether there is anything to say about it here.
    static func isThere(for work: Work, of agent: WorkingAgent?) -> Bool {
        guard let agent else { return false }
        return work.permissions != agent.permissions || work.waitsForTurn
    }

    var body: some View {
        let isFree = work.permissions == .fullAccess
        Menu {
            ForEach(modes.filter { $0 != .fullAccess }, id: \.self) { mode in
                Toggle(mode.title, isOn: isOn(mode))
            }
            if modes.contains(.fullAccess) {
                Divider()
                Toggle(isOn: isOn(.fullAccess)) { Label(isFree ? "Full access" : "Full access…", systemImage: "touchid") }
            }
            if model.world.agent(work.agent)?.changesAtOnce == false, work.state.isWorking || work.state.need != nil {
                Divider()
                Text(Permissions.fromNextTurn)
            }
        } label: {
            HStack(spacing: 5) {
                Text(work.permissions.short).foregroundStyle(isFree ? theme.text(.flare) : theme.text).turns(work.permissions)
                if work.waitsForTurn { Text("· from the next turn").fontWeight(.regular).foregroundStyle(theme.text2).transition(.opacity) }
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(theme.text3)
            }
            .font(.ui(11.5, .semibold))
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(Capsule().fill(isFree ? Brand.flare.opacity(0.16) : theme.ink.opacity(0.1)))
            .contentShape(Capsule())
            .animation(Motion.quick, value: work.permissions)
            .animation(Motion.quick, value: work.waitsForTurn)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("How far \(model.agentName(for: work)) may go in this work: \(work.permissions.title.lowercasedFirst)")
        .accessibilityLabel("How far it may go")
        .accessibilityValue(work.permissions.title + (work.waitsForTurn ? ", from the next turn" : ""))
    }

    private var modes: [Permissions] { model.world.agent(work.agent)?.modes ?? Permissions.common }

    private func isOn(_ mode: Permissions) -> Binding<Bool> {
        Binding(get: { work.permissions == mode }, set: { _ in
            Task { if await !model.allow(mode, in: work) { model.tell("That was not you, so it stays as it was.") } }
        })
    }
}

extension Permissions {
    /// Said where someone changes how far an agent may go in the middle of its turn, and it hears of that only with the next.
    static let fromNextTurn = "Counts from its next turn: the one that runs keeps what it began with."
}
