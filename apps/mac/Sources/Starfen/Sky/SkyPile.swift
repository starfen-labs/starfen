import StarfenKit
import SwiftUI

extension SkyMap.Place {
    /// What all in the pile have in common, as its list is called.
    var pileTitle: String {
        switch standing {
        case .needsYou: "Needs you"
        case .working: "Working"
        case .done: "Done today"
        }
    }

    /// The same with how many they are, under the pile.
    var pileWords: String {
        switch standing {
        case .needsYou: "All \(count) need you"
        case .working: "All \(count) working"
        case .done: "All \(count) done today"
        }
    }
}

/// The edge of a card that lies under another: only what the one above leaves in sight.
nonisolated struct PileEdge: Shape {
    /// How many cards lie above it.
    let depth: Int

    private func card(_ depth: Int, in rect: CGRect) -> CGPath {
        let room = rect.insetBy(dx: 11 * CGFloat(depth), dy: 0).offsetBy(dx: 0, dy: 9 * CGFloat(depth))
        return Path(roundedRect: room, cornerRadius: 20, style: .continuous).cgPath
    }

    func path(in rect: CGRect) -> Path {
        Path(card(depth, in: rect).subtracting(card(depth - 1, in: rect)))
    }
}

/// Says how many lie in a pile, under it. A click lays them out.
struct PileBadge: View {
    let place: SkyMap.Place
    let action: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(place.pileWords).font(.ui(11.5, .semibold))
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(theme.text3)
            }
            .foregroundStyle(theme.text2)
            .padding(.horizontal, 11)
            .frame(height: 26)
            .glass(.control, radius: 13, shadow: false)
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle(scale: 0.96))
        .fixedSize()
        .help("Show them all")
    }
}

/// All that lies in a pile, a line each, where the pile was.
struct PileList: View {
    let place: SkyMap.Place
    let width: CGFloat
    let close: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var isOverLess = false

    /// So many lines are seen at once. More of them are scrolled to.
    private static let most = 6

    var body: some View {
        let works = place.pile.compactMap(model.world.work)
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Text(place.pileTitle).font(.ui(13, .semibold))
                Text("\(works.count)").font(.ui(12, .semibold)).foregroundStyle(theme.text3).monospacedDigit()
                Spacer(minLength: 4)
                Button(action: close) {
                    Text("Show less").font(.ui(11.5, .semibold)).foregroundStyle(theme.text2)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(Capsule().fill(isOverLess ? theme.hovered : .clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(PressStyle(scale: 0.96))
                .hovers($isOverLess)
            }
            .padding(.leading, 14)
            .padding(.trailing, 8)
            .frame(height: 40)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(works) { work in PileRow(work: work) }
                }
            }
            .scrollIndicators(works.count > Self.most ? .automatic : .never)
            .frame(height: CGFloat(min(Self.most, max(1, works.count))) * PileRow.height)
        }
        .padding(.bottom, 6)
        .frame(width: width)
        .glass(.solid, radius: 20)
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        // A click in the list is not one beside it.
        .onTapGesture {}
        .accessibilityElement(children: .contain)
        .accessibilityLabel(place.pileTitle)
    }
}

/// One piece of work in the list of a pile: who does it, and how it stands. A click goes into it.
private struct PileRow: View {
    let work: Work
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var isOver = false

    static let height: CGFloat = 46

    private var note: String {
        switch work.state {
        case .needsYou: "needs you"
        case .working(let doing, _): doing.isEmpty ? "working" : doing
        case .done, .idle: work.changedAt.map { "done at \(model.clock.time($0))" } ?? "done"
        }
    }

    var body: some View {
        let name = model.agentName(for: work), light = model.light(for: work)
        Button {
            model.enter(.work(work.id))
        } label: {
            HStack(spacing: 10) {
                AgentIcon(agent: work.agent, name: name, size: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(work.title).font(.ui(12.5, .semibold)).lineLimit(1)
                    Text("\(name) · \(note)").font(.ui(11)).foregroundStyle(theme.text3).lineLimit(1)
                }
                Spacer(minLength: 4)
                switch SkyMap.standing(of: work) {
                case .needsYou: StatusDot(light: .ember, size: 8)
                case .working: Equalizer(light: light ?? .green)
                case .done: DoneMark(size: 16, wentWrong: work.wentWrong)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: Self.height - 4)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(isOver ? theme.hovered : .clear))
            .padding(.horizontal, 4)
            .frame(height: Self.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.985))
        .hovers($isOver)
        .help(work.title)
    }
}
