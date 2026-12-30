import AppKit
import StarfenKit
import SwiftUI

/// What the Personal Agent thinks with: who answers and who takes over, how much they think, and whose models these are.
/// Without any yet, there is only the question where they should come from, and the rest grows from there.
struct ModelsPage: View {
    @Environment(AppModel.self) private var model
    /// Those that were there when the page opened. Whatever comes later pops up.
    @State private var known: Set<String>?

    /// What stands on the page, and what of it is open.
    struct Rows: Equatable {
        private let providers: [String]
        private let open: String?

        init(_ model: AppModel) { (providers, open) = (model.world.personal.thinking.providers.map(\.id), model.openThinking) }
    }

    var body: some View {
        @Bindable var model = model
        let thinking = model.world.personal.thinking, isNew = known?.isEmpty == true
        VStack(alignment: .leading, spacing: 0) {
            if !thinking.models.isEmpty || thinking.unpicked != nil {
                VStack(alignment: .leading, spacing: 0) {
                    SettingsPart(title: "Who answers") {
                        LineRow(line: .strong, isFirst: true, isNew: isNew)
                        if !thinking.models.isEmpty { LineRow(line: .fast, isNew: isNew).transition(.folds) }
                    } foot: {
                        if !thinking.models.isEmpty { PatienceLine() }
                    }
                    if !thinking.models.isEmpty { EffortCard() }
                }
                // What comes out of the slider's window lies over what is beside its card.
                .zIndex(1)
                .transition(.unfolds)
            }
            if thinking.isKnown {
                SettingsPart(title: thinking.providers.isEmpty ? "Where should its models come from?" : "Providers") {
                    ForEach(thinking.providers) { provider in
                        ProviderPart(
                            provider: provider, isFirst: provider.id == thinking.providers.first?.id,
                            isNew: known.map { !$0.contains(provider.id) } ?? false, isOpen: $model.openThinking.isAt(provider.id)
                        )
                        .geometryGroup()
                        .transition(.folds)
                    }
                    if thinking.providers.isEmpty {
                        AddProvider().padding(16).transition(.swaps)
                    } else {
                        FoldRow(symbol: "plus", title: "Add a provider", isOpen: $model.openThinking.isAt("add")) { AddProvider() }.transition(.swaps)
                    }
                }
            }
        }
        .animation(Motion.glide, value: thinking.models.map(\.id) + thinking.strong + thinking.fast)
        .asksForTheFirst(thinking.unpicked)
        .onAppear { if known == nil { known = Set(thinking.providers.map(\.id)) } }
    }
}

/// The mark that a provider goes by: its maker's own, or a sign for a computer that has some.
struct ProviderMark: View {
    let maker: Provider.Maker
    var isHere = false
    var size: CGFloat = 16
    @Environment(\.theme) private var theme

    init(_ provider: Provider?, size: CGFloat = 16) {
        self.init(maker: provider?.maker ?? .other, isHere: provider?.isHere ?? false, size: size)
    }

    init(maker: Provider.Maker, isHere: Bool = false, size: CGFloat = 16) {
        self.maker = maker
        self.isHere = isHere
        self.size = size
    }

    var body: some View {
        switch maker {
        case .openAI: AgentIcon(agent: "chatgpt", name: "ChatGPT", size: size, isBare: true)
        case .anthropic: AgentIcon(agent: "claude-code", name: "Claude", size: size, isBare: true)
        case .other: Image(systemName: isHere ? "desktopcomputer" : "server.rack").font(.system(size: size * 0.78)).foregroundStyle(theme.text2).frame(width: size, height: size)
        }
    }
}

// MARK: Who answers

/// Who answers, and after them whoever takes over: one piece of glass after the other, as in a relay.
struct LineRow: View {
    let line: Thinking.Line
    var isFirst = false
    /// Whether there was none before, so that they come in one by one.
    var isNew = false
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        let thinking = model.world.personal.thinking, ids = thinking[line]
        HStack(alignment: .top, spacing: 12) {
            HStack(spacing: 11) {
                Image(systemName: line == .strong ? "bubble.left" : "moon").font(.system(size: 13)).foregroundStyle(theme.text2)
                    .frame(width: RowLine.mark)
                Text(line == .strong ? "When you ask" : "On its own").font(.ui(13.5, .medium)).lineLimit(1)
            }
            .frame(width: 128, height: 32, alignment: .leading)
            Flow(spacing: 6, lineSpacing: 8) {
                ForEach(ids, id: \.self) { id in
                    link(id, at: ids.firstIndex(of: id) ?? 0, thinking)
                        .popsIn(isNew, after: line == .strong ? 0.3 : 0.45)
                        .transition(.pops)
                }
                if ids.count < Thinking.most { PickPlus(picking: .line(line, at: ids.count), words: ids.isEmpty ? "Pick a model" : "") }
            }
        }
        .padding(.horizontal, RowLine.edge)
        .padding(.vertical, 14)
        .overlay(alignment: .top) { if !isFirst { RowLine() } }
        .animation(Motion.glide, value: ids)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(line == .strong ? "When you ask" : "On its own")
    }

    private func link(_ id: String, at place: Int, _ thinking: Thinking) -> some View {
        let one = thinking.model(id), picking = Picking.line(line, at: place)
        return HStack(spacing: 6) {
            if place > 0 {
                Image(systemName: "chevron.right").font(.system(size: 9.5, weight: .bold)).foregroundStyle(theme.text3).transition(.opacity)
            }
            ModelChip(
                name: thinking.label(id), provider: one.flatMap { thinking.provider($0.provider) }, isLit: place == 0, isReady: one?.isReady != false,
                about: one?.about ?? "", leave: thinking[line].count > 1 ? { change { $0.take(id, outOf: line) } } : nil
            ) { model.pick(picking) }
                .opensPicker(picking, now: model.picking)
        }
    }

    private func change(_ change: (inout Thinking) -> Void) {
        var thinking = model.world.personal.thinking
        change(&thinking)
        model.perform(.setThinking(thinking))
    }
}

/// When the next one takes over, with the time that is up to the user right in the sentence.
private struct PatienceLine: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var isOver = false

    var body: some View {
        let thinking = model.world.personal.thinking
        HStack(spacing: 5) {
            FootWords("The next one takes over when one can’t answer, or says nothing for")
            Menu {
                ForEach(Set(Thinking.waits + [thinking.patience]).sorted(), id: \.self) { minutes in
                    Toggle(SleepScale.words(minutes), isOn: Binding { minutes == thinking.patience } set: { _ in
                        var new = thinking
                        new.patience = minutes
                        model.perform(.setThinking(new))
                    })
                }
            } label: {
                HStack(spacing: 4) {
                    Text(SleepScale.words(thinking.patience)).font(.ui(11.5, .semibold))
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 7, weight: .bold)).opacity(0.7)
                }
                .foregroundStyle(theme.text2)
                .padding(.horizontal, 7)
                .frame(height: 20)
                .background(Capsule().fill(theme.ink.opacity(isOver ? 0.13 : 0.07)))
                .contentShape(Capsule())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .hovers($isOver)
            .accessibilityLabel("How long it waits for an answer")
        }
    }
}

/// How much they think, for all to see. Hidden for models that know only one way.
private struct EffortCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        let personal = model.world.personal, thinking = personal.thinking, levels = EffortLevel.levels(thinking.efforts)
        // Whether it may think harder by itself is one of its limits.
        let goesUp = (personal.scopes.first { $0.id == "models" }?.trust ?? .off) > .look && !["high", "xhigh", "max"].contains(thinking.effort)
        if levels.count > 1 {
            EffortSlider(levels: levels, level: thinking.effort, more: goesUp ? "When something is hard, it goes up by itself, to High at most." : "") { id in
                var new = model.world.personal.thinking
                new.effort = id
                model.perform(.setThinking(new))
            } title: {
                HStack(spacing: 9) {
                    Image(systemName: "brain").font(.system(size: 13)).foregroundStyle(theme.text2)
                    Text("How much it thinks").font(.ui(13.5, .medium)).lineLimit(1)
                }
            }
            .padding(.init(top: 11, leading: 13, bottom: 13, trailing: 13))
            .glass(.sheet, radius: 16)
            .glowsAtTheEnd(radius: 16)
            .padding(.bottom, 28)
        }
    }
}

// MARK: Whose they are

/// A provider, with those of its models that may be used as pieces of glass, and a plus for more. What else can be done with it
/// comes with a click on its name.
private struct ProviderPart: View {
    let provider: Provider
    var isFirst = false
    var isNew = false
    @Binding var isOpen: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var name: String?
    @FocusState private var isNaming: Bool

    private var value: String {
        if provider.isSignedOut { return "Signed out" }
        if provider.problem != nil { return "Doesn’t answer" }
        if provider.isPlan { return provider.account ?? "Signed in" }
        if provider.maker != .other { return provider.hasKey ? "Key saved" : "" }
        // One without a name of its own is called after its address already.
        return provider.place.hasPrefix(provider.title) ? "" : provider.place
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            FoldRow(symbol: "", title: provider.title, icon: AnyView(ProviderMark(provider, size: 17)), value: value, isFirst: isFirst, isOpen: $isOpen) {
                if provider.problem != nil || provider.isSignedOut { StatusDot(light: .ember, size: 6).transition(.opacity) }
            } inside: {
                if provider.isPlan, !provider.isSignedOut {
                    FoldWords("What it asks a model counts towards your plan. How much that is, and a limit for it, is in ChatGPT’s settings.").padding(.bottom, 12)
                }
                foot
            }
            VStack(alignment: .leading, spacing: 12) {
                if let problem = provider.problem { FoldWords(Text(problem).foregroundStyle(theme.text(.flare))).transition(.unfolds) }
                if provider.isSignedOut { ChatGPTButton(provider: provider.id).transition(.swaps) } else { cloud.transition(.swaps) }
            }
            .padding(.init(top: 0, leading: RowLine.words, bottom: 17, trailing: RowLine.edge))
        }
        .animation(Motion.fold, value: provider)
    }

    private var cloud: some View {
        let thinking = model.world.personal.thinking
        let used = thinking.models.filter { $0.provider == provider.id }
        return Flow(spacing: 8) {
            ForEach(used) { one in
                ModelChip(name: one.name, isSmall: true, isReady: one.isReady, about: one.about, leave: thinking.models.count > 1 ? { take(one) } : nil)
                    .popsIn(isNew, after: 0.24 + 0.09 * Double(used.firstIndex(of: one) ?? 0))
                    .transition(.pops)
            }
            if !provider.offers.isEmpty { PickPlus(picking: .provider(provider.id), words: used.isEmpty ? "Add a model" : "", isSmall: true) }
        }
    }

    private func take(_ one: Thinking.Model) {
        var new = model.world.personal.thinking
        new.allow(Provider.Offer(id: one.model, name: one.name), of: provider, false)
        model.perform(.setThinking(new))
    }

    @ViewBuilder private var foot: some View {
        if let name {
            HStack(spacing: 8) {
                HintField("Its name", text: Binding { name } set: { self.name = $0 })
                    .font(.ui(12.5))
                    .focused($isNaming).takesKeys($isNaming)
                    .onReturn(rename)
                    .onExitCommand { withAnimation(Motion.quick) { self.name = nil } }
                    .inWell()
                    .frame(maxWidth: 260)
                Button("Save", action: rename).buttonStyle(.star(.violet, size: .small))
                Button("Cancel") { withAnimation(Motion.quick) { self.name = nil } }.buttonStyle(.star(.quiet, size: .small))
            }
            .transition(.swaps)
        } else {
            HStack(spacing: 8) {
                Button("Rename") { withAnimation(Motion.quick) { name = provider.title } }.buttonStyle(.star(.plain, size: .small)).fixedSize()
                if provider.isPlan, !provider.isSignedOut {
                    Button("Manage usage") { NSWorkspace.shared.open(Self.usage) }.buttonStyle(.star(.plain, size: .small)).fixedSize()
                }
                AsksOnce(what: provider.isPlan && !provider.isSignedOut ? "Sign out" : "Remove", question: farewell) {
                    withAnimation(Motion.fold) { model.openThinking = nil }
                    model.perform(.removeProvider(provider.id))
                }
                Spacer(minLength: 0)
            }
            .transition(.swaps)
        }
    }

    private static let usage = URL(string: "https://chatgpt.com/settings/usage")!

    private var farewell: String {
        if provider.isPlan { return provider.isSignedOut ? "It’s forgotten here then." : "It can’t use your plan then." }
        return provider.hasKey ? "Its models and its key are forgotten." : "Its models are gone from here then."
    }

    private func rename() {
        let new = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        withAnimation(Motion.quick) { name = nil }
        if new != provider.title { model.perform(.renameProvider(provider.id, to: new)) }
    }
}
