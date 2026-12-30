import StarfenKit
import SwiftUI

/// One thing in the Sky, as a card that floats: a piece of work, or the Personal Agent's computer.
struct SkyCard: View {
    let place: SkyMap.Place
    let seat: SkyFrame.Seat
    let lean: CGSize
    let isDim: Bool
    let isHovered: Bool
    /// Whether all of its pile lies open as a list where it was.
    var isAway = false
    /// Lays its pile out as that list. A card on its own has nothing to lay out, and a click goes into it.
    var lays: (() -> Void)?
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @GlassHere private var glass

    private var light: Light? {
        switch place.star {
        case .computer:
            return place.standing == .working ? .violet : nil
        case .work(let id):
            return model.world.work(id).flatMap(model.light(for:))
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        let color = light?.color ?? .clear
        ZStack(alignment: .topLeading) { content }
            .animation(Motion.fold, value: state)
            .padding(12)
            .frame(width: seat.width, alignment: .leading)
            // The system's glass can't be turned in space: it gets dark edges.
            .glass(.sheet, radius: 20)
            .overlay(shape.strokeBorder(color.opacity(isHovered ? 0.85 : 0.42), lineWidth: 1.5))
            .shadow(color: color.opacity((isHovered ? 0.5 : 0.3) * theme.glow), radius: 24, y: 20)
            .opacity(light == nil ? 0.8 : 1)
            .background { edges(color) }
            .contentShape(shape)
            .onTapGesture { if let lays { lays() } else { model.enter(place.star) } }
            .floats(every: seat.floats)
            .rotation3DEffect(.degrees(seat.turn + lean.width * -5), axis: (x: 0, y: 1, z: 0), perspective: 0.3)
            .rotation3DEffect(.degrees(seat.tilt + lean.height * 4), axis: (x: 1, y: 0, z: 0), perspective: 0.3)
            .opacity(isAway ? 0 : isDim ? 0.2 : 1)
            .saturation(isDim ? 0.3 : 1)
            .blur(radius: isDim ? 1.5 : 0)
            .allowsHitTesting(!isAway)
            .accessibilityElement(children: .contain)
            .accessibilityHidden(isAway)
    }

    /// Of a pile, the next two show their edges under the card. What lies deeper is not seen.
    private func edges(_ color: Color) -> some View {
        ForEach(Array((1..<min(3, place.count)).reversed()), id: \.self) { depth in
            // Each color fades by itself: faded as a whole, an edge would be put together on the side for every picture.
            let edge = PileEdge(depth: depth), fades = 1 - 0.26 * Double(depth)
            edge.fill(glass.fill(.sheet).opacity(fades))
                .overlay(edge.stroke(theme.ink.opacity(0.1 * fades), lineWidth: 1))
                .overlay(edge.stroke(color.opacity(0.3 * fades), lineWidth: 1))
        }
    }

    /// How it stands. With another one, the card says something else.
    private var state: WorkState? {
        guard case .work(let id) = place.star else { return nil }
        return model.world.work(id)?.state
    }

    @ViewBuilder private var content: some View {
        switch place.star {
        case .computer:
            if let computer = model.world.computer { computerCard(computer) }
        case .work(let id):
            if let work = model.world.work(id) { workCard(work).reads(work, in: model) }
        }
    }

    private func head<Mark: View, Sign: View>(_ title: String, _ note: String, @ViewBuilder mark: () -> Mark, @ViewBuilder sign: () -> Sign) -> some View {
        HStack(spacing: 9) {
            mark()
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.ui(13.5, .semibold)).lineLimit(1)
                Text(note).font(.ui(11)).foregroundStyle(theme.text3).lineLimit(1)
            }
            Spacer(minLength: 4)
            sign()
        }
        .padding(.bottom, 10)
    }

    private func picture(_ image: NSImage?) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Color(hex: 0x141826)
            .overlay { if let image { Image(nsImage: image).resizable().aspectRatio(contentMode: .fill) } }
            .frame(height: 124)
            .clipShape(shape)
            .overlay(shape.strokeBorder(theme.ink.opacity(0.12), lineWidth: 1))
    }

    private func foot<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 7) { content() }
            .font(.ui(11.5))
            .foregroundStyle(theme.text2)
            .lineLimit(1)
            .padding(.top, 9)
    }

    private func said(_ text: String) -> some View {
        Text(text).font(.ui(12.5)).lineSpacing(2.5).foregroundStyle(theme.text2).lineLimit(3)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func workCard(_ work: Work) -> some View {
        let light = model.light(for: work)
        let note = "\(model.agentName(for: work)) · from \(work.givenBy?.name ?? "you")"
        VStack(alignment: .leading, spacing: 0) {
            switch work.state {
            case .needsYou(.approval(let approval)):
                head(work.title, note) { AgentIcon(agent: work.agent, name: model.agentName(for: work), size: 26) } sign: { Pill(text: "Needs you", light: .ember) }
                CommandLine2(text: approval.about)
                WeightedRow(spacing: 6) {
                    Button("Deny") { model.perform(.deny(work: work.id, need: approval.id)) }
                        .buttonStyle(.star(.plain, size: .small, wide: true)).weight(1)
                    Button("Allow") { model.perform(.allow(work: work.id, need: approval.id, always: false)) }
                        .buttonStyle(.star(.ask, size: .small, wide: true)).weight(1.4)
                }
                .padding(.top, 9)
                foot {
                    PathText(work.folder, size: 11.5)
                    Spacer(minLength: 4)
                    Text("waits \(model.clock.waited(since: approval.since))").foregroundStyle(theme.text3).monospacedDigit()
                }
            case .needsYou(.question(let question)):
                head(work.title, note) { AgentIcon(agent: work.agent, name: model.agentName(for: work), size: 26) } sign: { Pill(text: "Needs you", light: .ember) }
                said(question.text)
                Button("Answer") { model.enter(place.star) }
                    .buttonStyle(.star(.ask, size: .small, wide: true))
                    .padding(.top, 9)
                foot {
                    PathText(work.folder, size: 11.5)
                    Spacer(minLength: 4)
                }
            case .needsYou(.there(let place, _)):
                head(work.title, note) { AgentIcon(agent: work.agent, name: model.agentName(for: work), size: 26) } sign: { Pill(text: "Needs you", light: .ember) }
                said("It waits for your answer \(place).")
                foot {
                    PathText(work.folder, size: 11.5)
                    Spacer(minLength: 4)
                }
            case .working(let doing, let progress):
                head(work.title, note) { AgentIcon(agent: work.agent, name: model.agentName(for: work), size: 26) } sign: { Equalizer(light: light ?? .green) }
                if let last = lastAnswer(work) { said(last) }
                foot {
                    if let progress {
                        ProgressRing(fraction: progress.fraction, light: light ?? .green, size: 14)
                    } else {
                        Image(systemName: "doc").font(.system(size: 11)).foregroundStyle(theme.text(light ?? .green))
                    }
                    doingText(doing)
                    Spacer(minLength: 4)
                    if let began = work.checkpoints.first?.time {
                        Text(Self.took(model.world.now.timeIntervalSince(began))).foregroundStyle(theme.text3)
                    }
                }
            case .done(let summary):
                head(work.title, note) { AgentIcon(agent: work.agent, name: model.agentName(for: work), size: 26) } sign: { DoneMark(size: 18, wentWrong: work.wentWrong) }
                said(lastAnswer(work) ?? summary)
                foot {
                    if work.changes.isEmpty {
                        PathText(work.folder, size: 11.5)
                    } else {
                        Image(systemName: "doc").font(.system(size: 11)).foregroundStyle(theme.text3)
                        Text("\(work.changes.count) file\(work.changes.count == 1 ? "" : "s") changed")
                    }
                    Spacer(minLength: 4)
                    if let changed = work.changedAt {
                        Text(model.clock.time(changed)).foregroundStyle(theme.text3).monospacedDigit()
                    }
                }
            case .idle:
                head(work.title, note) { AgentIcon(agent: work.agent, name: model.agentName(for: work), size: 26) } sign: { EmptyView() }
                foot {
                    PathText(work.folder, size: 11.5)
                    Spacer(minLength: 4)
                }
            }
        }
    }

    private func lastAnswer(_ work: Work) -> String? {
        work.items.reversed().compactMap { item -> String? in
            if case .answer(let text) = item.kind { return text.gist }
            return nil
        }.first
    }

    /// What it does now: a file's name at the end is set as a path.
    private func doingText(_ doing: String) -> some View {
        let words = doing.split(separator: " ").map(String.init)
        return HStack(spacing: 7) {
            if words.count > 1, let last = words.last, last.contains(".") || last.contains("/") {
                Text(words.dropLast().joined(separator: " "))
                PathText((last as NSString).lastPathComponent, size: 11.5)
            } else {
                Text(doing)
            }
        }
        .turns(doing, .swaps)
    }

    static func took(_ seconds: TimeInterval) -> String {
        let minutes = max(0, Int(seconds) / 60)
        if minutes < 1 { return "just now" }
        return minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min"
    }

    @ViewBuilder private func computerCard(_ computer: Computer) -> some View {
        let personal = model.world.personal
        let turn = !computer.isOn ? "off" : computer.turn == .agent ? "\(personal.name)’s turn" : "your turn"
        VStack(alignment: .leading, spacing: 0) {
            head(computer.name, "\(computer.system) · \(turn)") {
                Orb(emoji: personal.emoji, size: 26, asleep: !computer.isOn)
            } sign: {
                if place.standing == .working { Equalizer(light: .violet) }
            }
            picture(computer.isOn ? (model.screen ?? model.art["computer"]) : nil)
            foot {
                Image(systemName: "cursorarrow").font(.system(size: 11)).foregroundStyle(theme.text(.violet))
                Text(computer.isOn ? computer.doing.prefix(1).uppercased() + computer.doing.dropFirst() : "Asleep, with all as it was")
                Spacer(minLength: 4)
                Button("Watch") { model.enter(place.star) }
                    .buttonStyle(.star(.plain, size: .small))
            }
        }
    }
}
