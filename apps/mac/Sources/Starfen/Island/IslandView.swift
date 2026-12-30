import StarfenKit
import SwiftUI

/// The Island: one black shape at the notch that stretches, splits and opens.
struct IslandView: View {
    @Environment(AppModel.self) private var model
    var notch: Notch = .design
    /// Told how big the Island is now, so that the panel knows where clicks land.
    var onForm: (IslandForm) -> Void = { _ in }
    @State private var below: [String: CGFloat] = [:]

    var body: some View {
        let scene = model.island
        let form = IslandForm.of(scene, notch: notch, below: below[scene.name] ?? Self.designBelow[scene.name] ?? 0)
        ZStack(alignment: .top) {
            IslandGlow(form: form, notch: notch)
            IslandBody(form: form, notch: notch)
                .offset(y: -IslandBody.above)
                .padding(.bottom, -IslandBody.above)
            // In a stack of its own, or what goes would have a frame of its own too: under the black, and out of its shape.
            ZStack(alignment: .top) { content(scene, form: form) }
                .frame(width: form.width, height: form.height, alignment: .top)
                .clipShape(Hanging(radius: form.radius))
                .animation(Motion.spring, value: form)
            if case .split(_, let second, let more) = scene {
                BudContent(work: second, more: more)
                    .frame(width: form.bud, height: notch.bar)
                    .background(alignment: .bottom) {
                        LinearGradient(colors: [.clear, Brand.pink.opacity(0.22)], startPoint: .top, endPoint: .bottom)
                            .frame(height: 12)
                    }
                    .clipShape(Hanging(radius: 16))
                    .offset(x: form.width / 2 + form.budGap + form.bud / 2)
                    // Its black comes out of the Island before it, and is gone soon after it.
                    .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.2)), removal: .opacity.animation(.easeOut(duration: 0.08))))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .wears(Dress(sky: .night))
        .environment(\.colorScheme, .dark)
        .foregroundStyle(Color(hex: 0xF6F8FF))
        .font(.ui(12.5))
        .background { TellsForm(form: form, tell: onForm).allowsHitTesting(false) }
    }

    /// How tall each open scene is under the notch in the design, until the real one is measured.
    static let designBelow: [String: CGFloat] = [
        "peek": 171, "approve": 125, "ask": 99, "there": 106, "fen": 90, "asked": 110, "handover": 129, "drop": 117, "listen": 63, "done": 84, "several": 210, "pair": 79,
    ]

    @ViewBuilder private func content(_ scene: IslandScene, form: IslandForm) -> some View {
        ZStack(alignment: .top) {
            switch scene {
            case .rest:
                Color.clear
            case .work(let work), .split(let work, _, _):
                let line = work.state.line
                Wings(notch: notch) {
                    AgentIcon(agent: work.agent, name: model.agentName(for: work), size: 21, onBlack: true).turns(work.agent)
                    Text(line).turns(line, .swaps)
                } right: {
                    WorkMark(work: work, size: 15)
                }
                .animation(Motion.quick, value: work.agent + line)
            case .wake(let doing):
                Wings(notch: notch) {
                    Orb(emoji: model.world.personal.emoji, size: 21)
                    Text(doing).turns(doing, .swaps)
                } right: {
                    Equalizer(light: .violet)
                }
                .animation(Motion.quick, value: doing)
            case .remote(let word):
                Wings(notch: notch) {
                    Image(systemName: "iphone").font(.system(size: 13, weight: .medium)).foregroundStyle(Brand.glacier)
                    Text("From \(word.device)")
                } right: {
                    Text("“\(word.text)”").fontWeight(.medium).foregroundStyle(.white.opacity(0.75))
                }
            case .peek:
                opened(scene, notch: notch) {
                    BrandMark(variant: .white, size: 15)
                    Text(model.world.machine.name)
                } right: {
                    let count = model.world.working.count
                    Text(count == 0 ? "Nobody at work" : "\(count) at work").fontWeight(.medium).foregroundStyle(.white.opacity(0.7))
                        .turns(count, alignment: .trailing).animation(Motion.quick, value: count)
                } below: {
                    PeekList()
                }
            case .approve(let work, let approval):
                opened(scene, notch: notch) {
                    AgentIcon(agent: work.agent, name: model.agentName(for: work), size: 21, onBlack: true)
                    Fitting("\(model.agentName(for: work)) needs a yes", or: model.agentName(for: work))
                } right: {
                    Text(approval.folder).font(.code(12)).foregroundStyle(Brand.glacier).truncationMode(.middle)
                } below: {
                    ApproveBody(work: work, approval: approval)
                }
            case .ask(let work, let question):
                opened(scene, notch: notch) {
                    AgentIcon(agent: work.agent, name: model.agentName(for: work), size: 21, onBlack: true)
                    Fitting("\(model.agentName(for: work)) asks", or: model.agentName(for: work))
                } right: {
                    Text(work.title).fontWeight(.medium).foregroundStyle(.white.opacity(0.7))
                } below: {
                    AskBody(question: question) { model.perform(.answer(work: work.id, question: question.id, text: $0)) }
                }
            case .there(let work, let place):
                opened(scene, notch: notch) {
                    AgentIcon(agent: work.agent, name: model.agentName(for: work), size: 21, onBlack: true)
                    Fitting("\(model.agentName(for: work)) waits for you", or: model.agentName(for: work))
                } right: {
                    Text(place).foregroundStyle(Brand.ember)
                } below: {
                    ThereBody(work: work)
                }
            case .word(let word):
                opened(scene, notch: notch) {
                    if word.isNote { BrandMark(variant: .white, size: 15) } else { Orb(emoji: model.world.personal.emoji, size: 21) }
                    Text(word.isNote ? "Starfen" : model.world.personal.name)
                } right: {
                    Text(word.time).fontWeight(.medium).foregroundStyle(.white.opacity(0.7))
                } below: {
                    WordBody(word: word)
                }
            case .asked(let said):
                opened(scene, notch: notch) {
                    Orb(emoji: model.world.personal.emoji, size: 21)
                    Text(model.world.personal.name)
                } right: {
                    Text("Waits for you").foregroundStyle(Brand.ember)
                } below: {
                    AskedBody(said: said)
                }
            case .handover(let computer):
                opened(scene, notch: notch) {
                    Orb(emoji: model.world.personal.emoji, size: 21)
                    Text("\(model.world.personal.name) needs you")
                } right: {
                    Text("Waiting").foregroundStyle(Brand.ember)
                } below: {
                    HandoverBody(computer: computer)
                }
            case .drop(let file):
                opened(scene, notch: notch) {
                    Text("Drop to hand it over")
                } right: {
                    HStack(spacing: 6) {
                        Image(systemName: FileEntry.kind(of: file).symbol).font(.system(size: 11)).foregroundStyle(Brand.green)
                        Text(file).font(.ui(11.5, .semibold)).lineLimit(1)
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 22)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(0.14)))
                } below: {
                    DropBody()
                }
            case .listen(let heard):
                opened(scene, notch: notch) {
                    Orb(emoji: model.world.personal.emoji, size: 21)
                    Text("Listening")
                } right: {
                    Text("let go to send").fontWeight(.medium).foregroundStyle(.white.opacity(0.6))
                } below: {
                    ListenBody(heard: heard)
                }
            case .done(let work):
                opened(scene, notch: notch) {
                    AgentIcon(agent: work.agent, name: model.agentName(for: work), size: 21, onBlack: true)
                    Text(work.wentWrong ? "\(work.title) failed" : "\(work.title) is done")
                } right: {
                    if work.wentWrong { FailSign() } else { DoneTick() }
                } below: {
                    DoneBody(work: work)
                }
            case .several(let works):
                let wrong = works.count(where: \.wentWrong)
                opened(scene, notch: notch) {
                    Text(Self.count(done: works.count - wrong, wrong: wrong)).contentTransition(.numericText())
                } right: {
                    if wrong == 0 { DoneTick() } else if wrong == works.count { FailSign() }
                } below: {
                    SeveralBody(works: works)
                }
            case .pair(let request):
                opened(scene, notch: notch) {
                    Image(systemName: "key.fill").font(.system(size: 12, weight: .medium)).foregroundStyle(Brand.glacier)
                    Text("A device wants in")
                } right: {
                    Text(request.system).fontWeight(.medium).foregroundStyle(.white.opacity(0.7))
                } below: {
                    PairBody(request: request)
                }
            }
        }
        .transition(.asymmetric(
            insertion: .opacity.combined(with: .scale(scale: 0.94)).animation(Motion.spring.delay(0.12)),
            removal: .opacity.animation(.easeOut(duration: 0.18))
        ))
        .id(scene.subject)
    }

    /// How several ended: "2 done, 1 failed".
    static func count(done: Int, wrong: Int) -> String {
        [done > 0 ? "\(done) done" : nil, wrong > 0 ? "\(wrong) failed" : nil].compactMap(\.self).joined(separator: ", ")
    }

    /// A scene that is open below the notch: its wings, and what is under them.
    private func opened<Left: View, Right: View, Below: View>(
        _ scene: IslandScene, notch: Notch,
        @ViewBuilder left: () -> Left, @ViewBuilder right: () -> Right, @ViewBuilder below: () -> Below
    ) -> some View {
        let way = way(from: scene)
        return VStack(spacing: 0) {
            Wings(notch: notch, left: left) {
                right()
                if way != nil { Image(systemName: "chevron.right").font(.system(size: 9.5, weight: .bold)).foregroundStyle(.white.opacity(0.5)) }
            }
            below()
                .padding(.init(top: 10, leading: 18, bottom: 16, trailing: 18))
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                    if abs((self.below[scene.name] ?? 0) - height) > 0.5 {
                        withAnimation(Motion.spring) { self.below[scene.name] = height }
                    }
                }
        }
        .modifier(LeadsAll(to: way))
    }

    /// Where a click on the card leads, wherever there is no button. A list has such a way in each of its rows.
    private func way(from scene: IslandScene) -> (() -> Void)? {
        switch scene {
        case .approve(let work, _), .ask(let work, _), .done(let work):
            { model.open(work.id) }
        case .there(let work, _):
            {
                model.foldIsland()
                model.open(work.id)
            }
        case .word(let word) where !word.isNote: { model.openTalk() }
        case .asked: { model.openTalk() }
        default: nil
        }
    }
}

/// Tells each form that the Island takes. `onChange` leaves out the second of two within one picture, as when a long text is
/// measured: then the Island is taller than its panel knows, and clicks on its lower part go through it.
private struct TellsForm: NSViewRepresentable {
    let form: IslandForm
    let tell: (IslandForm) -> Void

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) { tell(form) }
}

/// Words beside the notch, where a long name has little room: all of them if they fit, else the short form.
struct Fitting: View {
    let long: String
    let short: String

    init(_ long: String, or short: String) {
        self.long = long
        self.short = short
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(long)
            Text(short)
        }
    }
}

/// What stands left and right of the notch.
struct Wings<Left: View, Right: View>: View {
    let notch: Notch
    @ViewBuilder var left: Left
    @ViewBuilder var right: Right

    var body: some View {
        HStack(spacing: 0) {
            HStack(alignment: .letters, spacing: 7) { left }
                .padding(.leading, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .clipped()
            Color.clear.frame(width: notch.width)
            HStack(alignment: .letters, spacing: 7) { right }
                .padding(.trailing, 12)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .clipped()
        }
        .font(.ui(12.5, .semibold))
        .lineLimit(1)
        .padding(.bottom, IslandBody.hem)
        .frame(height: notch.bar)
    }
}

extension VerticalAlignment {
    private enum Letters: AlignmentID {
        /// Most letters are small ones, and those stand lower in their line than its middle.
        static func defaultValue(in size: ViewDimensions) -> CGFloat {
            size[VerticalAlignment.center] + (size[.firstTextBaseline] < size.height ? 0.5 : 0)
        }
    }

    /// For words next to a picture: the middle of what the eye takes for the words, not of their line.
    static let letters = VerticalAlignment(Letters.self)
}

/// The second agent, in the drop beside the Island.
struct BudContent: View {
    let work: Work
    let more: Int
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(alignment: .letters, spacing: 7) {
            AgentIcon(agent: work.agent, name: model.agentName(for: work), size: 21, onBlack: true)
            if case .working(_, let progress?) = work.state {
                ProgressRing(fraction: progress.fraction, light: .pink, size: 15)
                Text("\(progress.done)").contentTransition(.numericText(value: Double(progress.done))).animation(Motion.quick, value: progress.done)
            } else {
                Equalizer(light: .pink)
            }
            if more > 0 {
                Text("+\(more)").foregroundStyle(.white.opacity(0.7))
            }
        }
        .font(.ui(12, .semibold))
        .lineLimit(1)
        .padding(.bottom, IslandBody.hem)
    }
}

/// A button on the Island: always on black, whatever the sky.
struct IslandButtonStyle: ButtonStyle {
    var kind: ButtonKind = .plain
    var wide = true
    var ground: Color?
    var ink: Color?

    /// The way on from what went wrong: green would say that all is well.
    static let light = IslandButtonStyle(ground: Color(hex: 0xF6F8FF), ink: Brand.onAurora)
    /// The way on in one row of several, quieter than one that stands alone.
    static let soft = IslandButtonStyle(wide: false, ground: Brand.green.opacity(0.16), ink: Brand.green)

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.ui(12.5, .semibold))
            .lineLimit(1)
            .foregroundStyle(ink ?? (kind == .go || kind == .ask ? Brand.onAurora : .white))
            .padding(.horizontal, 13)
            .frame(maxWidth: wide ? .infinity : nil)
            .frame(height: 30)
            .background(Capsule().fill(ground ?? fill))
            .overlay(Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.16), .clear], startPoint: .top, endPoint: .center), lineWidth: 1))
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .animation(Motion.spring, value: configuration.isPressed)
    }

    private var fill: Color {
        switch kind {
        case .go: Brand.green
        case .ask: Brand.ember
        case .violet: Brand.violet
        default: .white.opacity(0.13)
        }
    }
}

extension ButtonStyle where Self == IslandButtonStyle {
    static func island(_ kind: ButtonKind = .plain, wide: Bool = true) -> IslandButtonStyle {
        IslandButtonStyle(kind: kind, wide: wide)
    }
}

/// The big line on the Island, and the quieter one under it.
private extension Text {
    func islandTitle() -> some View {
        font(.ui(15, .semibold)).foregroundStyle(Color(hex: 0xF6F8FF)).lineLimit(2)
    }

    func islandNote() -> some View {
        font(.ui(12.5)).foregroundStyle(Color(hex: 0xF6F8FF).opacity(0.7)).lineSpacing(2.5)
    }
}

/// A place to type on the Island.
struct IslandField: View {
    let hint: String
    var icon: String?
    @Binding var text: String
    let onReturn: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            if let icon { Image(systemName: icon).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.55)).allowsHitTesting(false) }
            HintField(hint, text: $text, color: .white.opacity(0.55))
                .font(.ui(12.5))
                .onReturn {
                    onReturn()
                    AppDelegate.shared?.island?.giveKeysBack()
                }
                .onExitCommand { AppDelegate.shared?.island?.giveKeysBack() }
                .onDisappear { AppDelegate.shared?.island?.giveKeysBack() }
        }
        .padding(.horizontal, 12)
        .frame(height: 30)
        .frame(maxWidth: .infinity)
        .typesAnywhere()
        .background(Capsule().fill(.white.opacity(0.09)))
    }
}

struct PeekList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let personal = model.world.personal
        let works = model.world.outlines { $0.state.isWorking || $0.state.need != nil }
        VStack(spacing: 0) {
            row {
                Orb(emoji: personal.emoji, size: 28, asleep: !personal.isAwake)
            } title: {
                personal.name
            } detail: {
                let next = personal.next.map { "\(personal.nextTitle.isEmpty ? "wakes" : personal.nextTitle) \(model.clock.then($0))" }
                return (personal.isAwake ? "Awake" : "Asleep") + (next.map { " · \($0)" } ?? "")
            } trailing: {
                if [.thinking, .working, .talking].contains(personal.mood) { StatusDot(light: .violet) }
            }
            .modifier(Leads { model.openTalk() })
            ForEach(works) { work in
                Divider().overlay(.white.opacity(0.08))
                row {
                    AgentIcon(agent: work.agent, name: model.agentName(for: work), size: 28, onBlack: true)
                } title: {
                    work.title
                } detail: {
                    work.state.line
                } trailing: {
                    WorkMark(work: work, size: 18)
                    if work.elsewhere == nil {
                        Button {
                            model.perform(.stop(work: work.id))
                        } label: {
                            Image(systemName: "stop.fill").font(.system(size: 9, weight: .bold))
                                .frame(width: 28, height: 28)
                                .background(Circle().fill(.white.opacity(0.12)))
                        }
                        .buttonStyle(PressStyle(scale: 0.9))
                        .help("Stop it")
                    }
                }
                .modifier(Leads { model.open(work.id) })
                .transition(.swaps)
            }
        }
        .animation(Motion.fold, value: works.map(\.id))
    }

    private func row<Lead: View, Trail: View>(
        @ViewBuilder lead: () -> Lead, title: () -> String, detail: () -> String, @ViewBuilder trailing: () -> Trail
    ) -> some View {
        let detail = detail()
        return HStack(spacing: 10) {
            lead()
            VStack(alignment: .leading, spacing: 1) {
                Text(title()).font(.ui(13, .semibold)).lineLimit(1)
                Text(detail).font(.ui(11.5)).foregroundStyle(.white.opacity(0.62)).lineLimit(1)
                    .turns(detail, .swaps).animation(Motion.quick, value: detail)
            }
            Spacer(minLength: 0)
            trailing()
        }
        .padding(.vertical, 7)
    }
}

/// A row of the Island that leads into the window, wherever it is clicked: it lights up under the pointer.
private struct Leads: ViewModifier {
    let to: () -> Void
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .background { RoundedRectangle(cornerRadius: 11, style: .continuous).fill(.white.opacity(isHovered ? 0.1 : 0)).padding(.horizontal, -8).padding(.vertical, 1) }
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
            .animation(Motion.hover, value: isHovered)
            .onTapGesture {
                to()
                AppDelegate.shared?.showMain()
            }
            .accessibilityAddTraits(.isButton)
    }
}

/// The same for a whole card: it lights up as one.
private struct LeadsAll: ViewModifier {
    let to: (() -> Void)?
    @State private var isHovered = false

    func body(content: Content) -> some View {
        if let to {
            content
                .background { Color.white.opacity(isHovered ? 0.07 : 0) }
                .contentShape(Rectangle())
                .onHover { isHovered = $0 }
                .animation(Motion.hover, value: isHovered)
                .onTapGesture {
                    to()
                    AppDelegate.shared?.showMain()
                }
                .accessibilityAction(named: "Open") {
                    to()
                    AppDelegate.shared?.showMain()
                }
        } else {
            content
        }
    }
}

struct ApproveBody: View {
    let work: Work
    let approval: Approval
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(approval.asks).islandTitle()
                Group {
                    if approval.type == "execute" { CodeLineText(text: approval.about, sky: .night) } else { Text(approval.about).foregroundStyle(Brand.glacier) }
                }
                    .font(.code(12))
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.white.opacity(0.08)))
                Text("?").islandTitle()
            }
            if !approval.reason.isEmpty {
                Text("“\(approval.reason)”").islandNote().padding(.top, 5)
            }
            HStack(spacing: 8) {
                Button("Deny") { model.perform(.deny(work: work.id, need: approval.id)) }
                    .buttonStyle(.island())
                if approval.canAlways {
                    Button("Always here") { model.perform(.allow(work: work.id, need: approval.id, always: true)) }
                        .buttonStyle(.island())
                }
                Button {
                    model.perform(.allow(work: work.id, need: approval.id, always: false))
                } label: {
                    HStack(spacing: 6) { Text("Allow"); DarkKbd("⌘↩") }
                }
                .buttonStyle(.island(.ask))
                .keyboardShortcut(.return, modifiers: .command)
            }
            .padding(.top, 12)
        }
    }
}

struct AskBody: View {
    let question: Question
    let answer: (String) -> Void
    @State private var other = ""
    @State private var picked: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(question.text).islandTitle()
            WeightedRow(spacing: 8) {
                ForEach(Array(question.options.prefix(3).enumerated()), id: \.element.id) { index, option in
                    let isPicked = picked.contains(option.title)
                    Button(option.title) {
                        guard question.several else { return answer(option.title) }
                        if isPicked { picked.removeAll { $0 == option.title } } else { picked.append(option.title) }
                    }
                    .buttonStyle(.island(question.several ? isPicked ? .go : .plain : index == 0 ? .go : .plain))
                    .accessibilityAddTraits(isPicked ? .isSelected : [])
                }
                if question.several {
                    Button(picked.isEmpty ? "Choose" : "Choose \(picked.count)") { answer(picked.joined(separator: Question.comma)) }
                        .buttonStyle(.island(.ask))
                        .disabled(picked.isEmpty)
                        .opacity(picked.isEmpty ? 0.5 : 1)
                } else {
                    IslandField(hint: "Something else…", text: $other) {
                        let text = other.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !text.isEmpty else { return }
                        other = ""
                        answer(text)
                    }
                    .weight(1.4)
                }
            }
            .padding(.top, 12)
            .animation(Motion.quick, value: picked)
        }
    }
}

/// It can only be answered where it runs, so this leads there.
struct ThereBody: View {
    let work: Work
    @Environment(AppModel.self) private var model

    var body: some View {
        // What it wants is in what it did, which an outline doesn't have.
        let wish = model.world.work(work.id)?.wish ?? ""
        VStack(alignment: .leading, spacing: 0) {
            Text(wish.isEmpty ? work.title : wish).islandTitle()
            Text(wish.isEmpty ? work.folder : "\(work.title) · \(work.folder)").islandNote().lineLimit(1).padding(.top, 3)
            ShowThere(work: work, style: .island(.ask)) { model.foldIsland() }
                .padding(.top, 11)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What the Personal Agent said, and a field to answer it right here. A note of Starfen is only read.
struct WordBody: View {
    let word: Word
    @Environment(AppModel.self) private var model
    @State private var reply = ""

    private var said: String { reply.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if word.isNote { Text(word.text).islandTitle() } else { LongWords(text: word.text) }
            if !word.detail.isEmpty {
                Text(word.detail).islandNote().padding(.top, 4)
            }
            if !word.isNote {
                HStack(spacing: 8) {
                    IslandField(hint: "Reply to \(model.world.personal.name)…", text: $reply, onReturn: send)
                    if !said.isEmpty {
                        Button(action: send) { Text("Send").frame(minWidth: 34) }
                            .buttonStyle(.island(.violet, wide: false))
                            .transition(.opacity.combined(with: .scale(scale: 0.8, anchor: .trailing)))
                    }
                }
                .animation(Motion.quick, value: said.isEmpty)
                .padding(.top, 12)
            }
        }
    }

    private func send() {
        let text = said
        guard !text.isEmpty else { return }
        reply = ""
        model.word = nil
        model.perform(.tell(text))
    }
}

/// Words of any length: a long text shows how it begins, and grows down until all of it is there or the Island is full.
private struct LongWords: View {
    let text: String
    private static let few: CGFloat = 96
    private static let most: CGFloat = 270
    @Environment(AppModel.self) private var model
    @State private var high: CGFloat = 0
    @State private var isWhole = false

    private var isLong: Bool { high > Self.few + 24 }

    var body: some View {
        let height = !isLong ? max(high, 20) : isWhole ? min(high, Self.most) : Self.few, scrolls = isWhole && high > Self.most
        VStack(spacing: 4) {
            ScrollView {
                MarkText(text: text, size: 13.5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .allowsHitTesting(false)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { high = $0 }
            }
            .scrollDisabled(!scrolls)
            .onChange(of: scrolls, initial: true) { model.islandScrolls = scrolls }
            .onDisappear { model.islandScrolls = false }
            .scrollIndicators(.never)
            .frame(height: height)
            .mask {
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, isLong && (scrolls || !isWhole) ? .clear : .black], startPoint: .top, endPoint: .bottom).frame(height: scrolls ? 18 : 44)
                }
            }
            if isLong {
                Button { withAnimation(Motion.spring) { isWhole.toggle() } } label: {
                    HStack(spacing: 6) {
                        Text(isWhole ? "Show less" : "Read all")
                        Image(systemName: "chevron.down").font(.system(size: 9.5, weight: .bold)).rotationEffect(.degrees(isWhole ? 180 : 0))
                    }
                    .font(.ui(12.5, .semibold)).foregroundStyle(Color(hex: 0xB9AEFF))
                    .padding(.horizontal, 12).frame(height: 26).contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
            }
        }
    }
}

/// What the Personal Agent asks. What needs a longer look has no button for a yes here: that is on its card.
struct AskedBody: View {
    let said: Said
    @Environment(AppModel.self) private var model

    var body: some View {
        switch said.kind {
        case .handoff(let handoff):
            let about = handoff.isWork ? [handoff.title, handoff.folder].filter { !$0.isEmpty }.joined(separator: " · ") : handoff.note
            VStack(alignment: .leading, spacing: 0) {
                Text(handoff.head(for: model.world.agent(handoff.agent)?.name ?? handoff.agent)).islandTitle()
                if !about.isEmpty { Text(about).islandNote().lineLimit(3).padding(.top, 3) }
                if handoff.isPlain, !handoff.task.isEmpty, !handoff.title.contains(handoff.task) { Text(handoff.task).font(.ui(12.5)).foregroundStyle(.white).padding(.top, 6) }
                HStack(spacing: 8) {
                    if handoff.isPlain {
                        Button("Deny") { model.perform(.answerHandoff(work: handoff.work, yes: false)) }
                            .buttonStyle(.island())
                        Button(handoff.yes) { model.perform(.answerHandoff(work: handoff.work, yes: true)) }
                            .buttonStyle(.island(.ask))
                    } else {
                        Button("Open") {
                            model.openTalk()
                            AppDelegate.shared?.showMain()
                        }
                        .buttonStyle(.island(.ask))
                    }
                }
                .padding(.top, 12)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .question(let question, _):
            AskBody(question: question) { model.perform(.choose(question: question.id, text: $0)) }
        default:
            EmptyView()
        }
    }
}

/// A small picture of something, on the Island.
struct IslandThumb: View {
    let image: NSImage?

    var body: some View {
        ZStack {
            Color.white.opacity(0.06)
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            }
        }
        .frame(width: 124, height: 78)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.16), lineWidth: 1))
    }
}

struct HandoverBody: View {
    let computer: Computer
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            IslandThumb(image: model.screen ?? model.art["computer"])
            VStack(alignment: .leading, spacing: 0) {
                Text(computer.page.isEmpty ? "Take over its computer" : "Sign in at \(computer.page)").islandTitle()
                Text("What you type goes straight into its computer, never into the conversation.").islandNote().padding(.top, 4)
                Button("Take over") {
                    model.perform(.takeOver)
                    model.tab = .fen
                    model.fenView = .computer
                    AppDelegate.shared?.showMain()
                }
                .buttonStyle(.island(.ask))
                .padding(.top, 9)
            }
        }
    }
}

struct DropBody: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 6) {
            DropTarget(title: model.world.personal.name, target: .personal) {
                Orb(emoji: model.world.personal.emoji, size: 40)
            }
            ForEach(Array(model.world.agents.filter(\.isOn).prefix(3).enumerated()), id: \.element.id) { index, agent in
                DropTarget(title: agent.name, target: .agent(agent.id)) {
                    AgentIcon(agent: agent.id, name: agent.name, size: 40, onBlack: true)
                }
            }
            DropTarget(title: "Share a link", target: .link) {
                Image(systemName: "link").font(.system(size: 16, weight: .semibold)).foregroundStyle(Brand.glacier)
                    .frame(width: 40, height: 40)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Brand.glacier.opacity(0.14)))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Brand.glacier.opacity(0.8), lineWidth: 1.5))
            }
        }
        .padding(.top, -4)
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

/// Where a file that is dropped on the Island goes.
enum DropPlace: Hashable, Sendable {
    case personal
    case agent(String)
    /// One piece of work, by its conversation: what is added in its own box goes there.
    case work(String)
    case link
}

struct DropTarget<Icon: View>: View {
    let title: String
    let target: DropPlace
    @ViewBuilder var icon: Icon
    @Environment(AppModel.self) private var model
    @State private var isOver = false

    var body: some View {
        let isHot = isOver || model.dropHot == target
        VStack(spacing: 7) {
            icon
            Text(title).font(.ui(11.5, .semibold)).lineLimit(1)
        }
        .foregroundStyle(isHot ? .white : Color(hex: 0xF6F8FF).opacity(0.75))
        .padding(.top, 10)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.white.opacity(isHot ? 0.1 : 0)))
        .scaleEffect(isHot ? 1.08 : 1)
        .animation(Motion.spring, value: isHot)
        .onDrop(of: [.fileURL], isTargeted: $isOver) { providers in
            model.dropped(providers, on: target)
            return true
        }
    }
}

struct ListenBody: View {
    let heard: String
    @Environment(\.stillSky) private var stillSky

    var body: some View {
        HStack(spacing: 14) {
            Wave(isStill: stillSky)
            if heard.isEmpty {
                Text("Say what you want…").font(.ui(15, .medium)).foregroundStyle(.white.opacity(0.45))
            } else {
                Text("\(Text(heard))\(Text("…").foregroundStyle(.white.opacity(0.4)))").font(.ui(15, .medium)).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 37)
    }
}

/// The tick of something done: a green dot that the tick is drawn into.
struct DoneTick: View {
    var size: CGFloat = 20
    @State private var drawn: CGFloat = 0
    @Environment(\.isPicture) private var isPicture

    var body: some View {
        Circle().fill(Brand.green).frame(width: 20, height: 20)
            .shadow(color: Brand.green.opacity(0.8), radius: 7)
            .overlay {
                Path { path in
                    path.move(to: CGPoint(x: 5.6, y: 10.4))
                    path.addLine(to: CGPoint(x: 8.7, y: 13.4))
                    path.addLine(to: CGPoint(x: 14.4, y: 7))
                }
                .trim(from: 0, to: isPicture ? 1 : drawn)
                .stroke(Brand.onAurora, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
            }
            .scaleEffect(size / 20).frame(width: size, height: size)
            .onAppear {
                withAnimation(.easeOut(duration: 0.5).delay(0.35)) { drawn = 1 }
            }
    }
}

/// The same for what ended because something went wrong.
struct FailSign: View {
    var size: CGFloat = 20
    var body: some View {
        Circle().fill(Brand.flare).frame(width: 20, height: 20)
            .shadow(color: Brand.flare.opacity(0.7), radius: 7)
            .overlay { Image(systemName: "exclamationmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(Brand.onAurora) }
            .scaleEffect(size / 20).frame(width: size, height: size)
    }
}

struct DoneBody: View {
    let work: Work
    @Environment(AppModel.self) private var model

    var body: some View {
        // What it said and changed is in the work itself, and not in its outline.
        let whole = model.world.work(work.id)
        let last = whole?.lastWords ?? ""
        VStack(alignment: .leading, spacing: 0) {
            if !last.isEmpty {
                Text("“\(last)”").font(.ui(12.5)).foregroundStyle(.white).lineLimit(2)
            }
            HStack(spacing: 4) {
                Text(work.changes.isEmpty ? "In" : "\(work.changes.count) file\(work.changes.count == 1 ? "" : "s") changed in")
                    .font(.ui(12.5)).foregroundStyle(.white.opacity(0.7))
                Text(work.folder).font(.code(11.5)).foregroundStyle(Brand.glacier)
            }
            .lineLimit(1)
            .padding(.top, 3)
            Group {
                if work.elsewhere != nil {
                    ShowThere(work: work, style: work.wentWrong ? .light : .island(.go)) { model.acknowledge([work.id]) }
                } else if whole?.hasChangedFiles == true {
                    Button("Changes") {
                        model.open(work.id, showing: .changes)
                        AppDelegate.shared?.showMain()
                    }
                    .buttonStyle(.island())
                }
            }
            .padding(.top, 9)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Several that ended: each row leads to its work.
struct SeveralBody: View {
    let works: [Work]
    /// How many have a row. The others are in the list of work.
    private static let most = 4
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(works.prefix(Self.most)) { work in
                row(work).transition(.folds)
            }
            if works.count > Self.most {
                Text("and \(works.count - Self.most) more").islandNote().padding(.vertical, 6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(Motion.fold, value: works.map(\.id))
    }

    private func row(_ work: Work) -> some View {
        // Its last words are in the work itself, and not in its outline.
        let whole = model.world.work(work.id)
        let told = (work.wentWrong ? whole?.problem : whole?.lastWords) ?? ""
        return HStack(spacing: 11) {
            AgentIcon(agent: work.agent, name: model.agentName(for: work), size: 25, onBlack: true)
                .overlay(alignment: .bottomTrailing) {
                    Group {
                        if work.wentWrong { FailSign(size: 13) } else { DoneTick(size: 13) }
                    }
                    .background(Circle().fill(.black).padding(-2))
                    .offset(x: 5, y: 4)
                }
            VStack(alignment: .leading, spacing: 1) {
                Text(work.title).font(.ui(13, .semibold)).foregroundStyle(.white)
                Text(told.isEmpty ? work.wentWrong ? Work.failure : work.folder : told)
                    .font(.ui(12)).foregroundStyle(work.wentWrong ? Brand.flare : .white.opacity(0.7))
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            ShowThere(work: work, style: .soft) { model.acknowledge([work.id]) } orElse: {
                Image(systemName: "chevron.right").font(.system(size: 9.5, weight: .bold)).foregroundStyle(.white.opacity(0.5))
            }
            .fixedSize()
        }
        .frame(height: 48)
        .modifier(Leads { model.open(work.id) })
    }
}

/// The button that brings the app forward in which a piece of work runs. Without such an app, something else or nothing.
struct ShowThere<Else: View>: View {
    let work: Work
    let style: IslandButtonStyle
    let onShow: () -> Void
    @ViewBuilder var orElse: Else
    @Environment(AppModel.self) private var model
    @Environment(\.isPicture) private var isPicture

    var body: some View {
        let host = model.host(of: work.id)
        if host != nil || (isPicture && work.elsewhere != nil) {
            Button("Show \(work.elsewhere?.app ?? "it there")") {
                onShow()
                host?.activate()
            }
            .buttonStyle(style)
        } else {
            orElse
        }
    }
}

extension ShowThere where Else == EmptyView {
    init(work: Work, style: IslandButtonStyle, onShow: @escaping () -> Void) {
        self.init(work: work, style: style, onShow: onShow) { EmptyView() }
    }
}

struct PairBody: View {
    let request: PairingRequest
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Text(request.code).font(.round(26, .bold)).tracking(3).foregroundStyle(Brand.glacier)
            VStack(alignment: .leading, spacing: 2) {
                Text("“\(request.name)”").islandTitle()
                Text("Allow it only if it shows this number.").islandNote()
            }
            Spacer(minLength: 0)
            Button("Review") {
                model.overlay = .machine
                AppDelegate.shared?.showMain()
            }
            .buttonStyle(.island(wide: false))
        }
    }
}

extension FileEntry.Kind {
    /// The system's symbol for a kind of file.
    var symbol: String {
        switch self {
        case .page: "globe"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .style: "paintbrush"
        case .data: "curlybraces"
        case .image: "photo"
        case .folder: "folder.fill"
        case .text: "doc.text"
        case .sheet: "tablecells"
        case .pdf: "doc.richtext"
        case .video: "film"
        case .sound: "waveform"
        case .document: "doc.richtext"
        case .archive: "archivebox"
        case .other: "doc"
        }
    }
}
