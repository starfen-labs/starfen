import StarfenKit
import SwiftUI

// What is read of one agent, kind by kind, in a sheet that comes out of the line under its name.

extension AppModel {
    /// Opens that for an agent, or closes it if it is open for this one already.
    func showKinds(of agent: String) {
        if kindsOf == agent { hideKinds() } else { withAnimation(Motion.quick) { (kindsOf, namedKind) = (agent, nil) } }
    }

    func hideKinds() { withAnimation(.easeIn(duration: 0.15)) { (kindsOf, namedKind) = (nil, nil) } }
}

/// The line that the sheet comes out of.
private struct KindsSpot: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

extension View {
    /// The sheet comes out of here, if it is this agent that it is open for.
    func opensKinds(of agent: String, now: String?) -> some View {
        transformAnchorPreference(key: KindsSpot.self, value: .bounds) { spot, here in if agent == now { spot = here } }
    }

    /// Lays the sheet over all there is, for as long as it is open. A click anywhere else puts it away.
    func showsKinds(_ model: AppModel) -> some View {
        overlayPreferenceValue(KindsSpot.self) { spot in
            GeometryReader { room in
                if let arrival = model.arrival, arrival.page == .sources, !arrival.isLeaving, let spot,
                   let agent = arrival.knowing.first(where: { $0.id == model.kindsOf }) {
                    ComesOut(of: room[spot]) {
                        ZStack(alignment: .topLeading) {
                            Color.clear.contentShape(Rectangle()).onTapGesture(perform: model.hideKinds)
                            KindsSheet(agent: agent, arrival: arrival, spot: room[spot], room: room.size)
                        }
                    }
                    .id(agent.id)
                    .transition(.asymmetric(insertion: .identity, removal: .opacity))
                }
            }
        }
    }
}

/// Each kind of thing that an agent knows about the user, with a switch. A click on one names its folders or files.
private struct KindsSheet: View {
    let agent: Introduction.Found
    let arrival: Arrival
    let spot: CGRect
    let room: CGSize
    @FocusState private var hasKeys: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    private static let width: CGFloat = 296

    var body: some View {
        // It hangs under the line that it came out of, in the middle of that agent.
        let left = min(max(12, spot.midX - Self.width / 2), room.width - Self.width - 12)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(agent.sources) { source in
                KindRow(source: source, isOn: arrival.chosen.contains(source.id), isNamed: model.namedKind == source.id) {
                    withAnimation(Motion.fold) { model.namedKind = model.namedKind == source.id ? nil : source.id }
                }
            }
            Text("Passwords and keys are left out.").font(.ui(12)).foregroundStyle(theme.text3)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                .overlay(alignment: .top) { Rectangle().fill(theme.ink.opacity(0.08)).frame(height: 1) }
                .padding(.top, 2)
        }
        .padding(6)
        .frame(width: Self.width)
        .glass(.solid, radius: 19)
        .focusable().focused($hasKeys).focusEffectDisabled().takesKeys($hasKeys)
        .onKeyPress(.escape) {
            model.hideKinds()
            return .handled
        }
        .offset(x: left, y: spot.maxY + 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("What is read of \(agent.name)")
    }
}

private struct KindRow: View {
    let source: Introduction.Source
    let isOn: Bool
    let isNamed: Bool
    let name: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    /// How many of them are named before the rest is only counted.
    private static let few = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button(action: name) {
                    HStack(spacing: 8) {
                        Text(source.title).font(.ui(13, .medium)).foregroundStyle(theme.text)
                        Text(source.count).font(.ui(12)).foregroundStyle(theme.text3)
                        Spacer(minLength: 0)
                    }
                    .frame(height: 30)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isNamed ? "Hide them" : "Show which")
                Toggle2(isOn: Binding { isOn } set: { isOn in model.arrival?.choose(source, isOn) })
                    .accessibilityLabel(source.title)
            }
            if isNamed {
                Text(names).font(.ui(12)).foregroundStyle(theme.text3).lineLimit(2)
                    .padding(.bottom, 8)
                    .help(source.paths.map { Live.short($0, home: model.world.machine.home) }.joined(separator: "\n"))
                    .transition(.unfolds)
            }
        }
        .padding(.horizontal, 12)
    }

    private var names: String {
        let all = source.names(home: model.world.machine.home), rest = all.count - Self.few
        return all.prefix(Self.few).joined(separator: ", ") + (rest > 0 ? " and \(rest) more" : "")
    }
}
