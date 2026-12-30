import AppKit
import StarfenKit
import SwiftUI

/// Adds a provider: first which of the four it is, and then only what the app can't know about that one.
struct AddProvider: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var chosen: KnownPlace?
    @State private var new = NewProvider()
    @FocusState private var isInAddress: Bool
    @FocusState private var isInKey: Bool

    /// Whoever comes back here while their browser is open finds that one still chosen.
    private var place: KnownPlace? { chosen ?? (model.joining == Joining(step: .inBrowser) ? .subscription : nil) }
    private var isAsking: Bool { model.joining?.step == .asking }
    private var problem: String? { model.joining?.provider == nil ? model.joining?.problem : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let place {
                about(place).id(place.id).transition(.swaps)
            } else {
                Grid(horizontalSpacing: 9, verticalSpacing: 9) {
                    ForEach([0, 2], id: \.self) { row in
                        GridRow {
                            ForEach(KnownPlace.all[row..<row + 2]) { one in PlaceTile(place: one) { withAnimation(Motion.fold) { choose(one) } } }
                        }
                    }
                }
                .transition(.swaps)
            }
        }
        .onDisappear { if model.joining?.step != .inBrowser { model.joining = nil } }
    }

    private func about(_ place: KnownPlace) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ProviderMark(maker: place.maker, size: 18)
                Text(place.name).font(.ui(14, .semibold)).lineLimit(1)
                Spacer(minLength: 8)
                Button("Back", action: goBack).buttonStyle(.star(.quiet, size: .small))
            }
            .padding(.bottom, 2)
            if place == .subscription {
                FoldWords("It uses what your plan includes. OpenAI asks first whether you agree.").padding(.bottom, 3)
                ChatGPTButton()
            } else {
                form(place)
                    .task { await (place.needsOnlyKey ? $isInKey : $isInAddress).take() }
            }
        }
    }

    private func isReady(_ place: KnownPlace) -> Bool {
        !(place.needsOnlyKey ? new.key : new.url).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func form(_ place: KnownPlace) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if !place.needsOnlyKey {
                HintField("Its address, such as http://localhost:11434/v1", text: $new.url)
                    .font(.code(12.5)).autocorrectionDisabled()
                    .focused($isInAddress).onReturn(add).inWell()
                    .accessibilityLabel("Address")
            }
            SecureField("", text: $new.key)
                .hint(place.needsOnlyKey ? "API key, \(place.begins)…" : "API key, if it needs one", while: new.key.isEmpty)
                .textFieldStyle(.plain).font(.code(12.5))
                .focused($isInKey).onReturn(add).inWell()
                .onChange(of: new.key) { recognize() }
                .accessibilityLabel("API key")
            if !place.needsOnlyKey, new.url.lowercased().trimmingCharacters(in: .whitespaces).hasPrefix("https:") {
                HStack(spacing: 9) {
                    Toggle2(isOn: $new.isInsecure)
                    Text("Accept its self-signed certificate").font(.ui(12.5)).foregroundStyle(theme.text2)
                }
                .padding(.vertical, 2)
                .transition(.unfolds)
            }
            HStack(spacing: 10) {
                Button(action: add) {
                    HStack(spacing: 7) {
                        if isAsking { ProgressView().controlSize(.mini).tint(.white).transition(.opacity) }
                        Text(isAsking ? "Looking for its models…" : "Add").turns(isAsking)
                    }
                }
                .buttonStyle(.star(isReady(place) ? .violet : .plain))
                .disabled(!isReady(place) || isAsking)
                .opacity(isReady(place) ? 1 : 0.55)
                if let keys = place.keys {
                    Button { NSWorkspace.shared.open(keys) } label: { Label("Get a key", systemImage: "arrow.up.right").labelStyle(TrailingIcon()) }
                        .buttonStyle(.star(.quiet))
                }
            }
            .padding(.top, 2)
            if let problem { FoldWords(Text(problem).foregroundStyle(theme.text(.flare))).transition(.unfolds) }
        }
        .frame(maxWidth: 440, alignment: .leading)
        .animation(Motion.fold, value: problem)
        .animation(Motion.fold, value: new.url.lowercased().hasPrefix("https:"))
        .animation(Motion.quick, value: [isAsking, isReady(place)])
    }

    private func choose(_ one: KnownPlace) {
        // A key for one of them is nothing that somebody else's server should get.
        let key = one.needsOnlyKey ? new.key : ""
        chosen = one
        new = NewProvider(one)
        new.key = key
        if model.joining?.problem != nil { model.joining = nil }
    }

    private func goBack() {
        if model.joining?.step == .inBrowser { model.perform(.stopSigningIn) } else { model.joining = nil }
        withAnimation(Motion.fold) { (chosen, new) = (nil, NewProvider()) }
    }

    /// A key says whose it is.
    private func recognize() {
        guard let place, place.needsOnlyKey, let owner = KnownPlace.owner(ofKey: new.key), owner != place else { return }
        withAnimation(Motion.fold) { choose(owner) }
    }

    private func add() {
        guard let place, isReady(place), !isAsking else { return }
        model.perform(.addProvider(new))
    }
}

/// The way to ChatGPT's own page, where the user signs in. The button is as OpenAI wants it, in black or in white.
struct ChatGPTButton: View {
    /// The account that is signed out. Nil for a new one.
    var provider: String?
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        let joining = model.joining?.provider == provider ? model.joining : nil
        VStack(alignment: .leading, spacing: 10) {
            if joining?.step == .inBrowser {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Go on in your browser.").font(.ui(13)).foregroundStyle(theme.text2)
                    Button("Cancel") { model.perform(.stopSigningIn) }.buttonStyle(.star(.quiet, size: .small))
                }
                .frame(height: 36)
                .transition(.swaps)
            } else {
                Button { model.perform(.signIn(provider: provider)) } label: {
                    let isNight = theme.sky == .night
                    HStack(spacing: 9) {
                        AgentIcon(agent: "chatgpt", name: "ChatGPT", size: 17, isBare: true).environment(\.theme, Theme(sky: isNight ? .day : .night))
                        Text("Continue with ChatGPT").font(.ui(13.5, .semibold))
                    }
                    .foregroundStyle(isNight ? .black : .white)
                    .padding(.horizontal, 18)
                    .frame(height: 36)
                    .background(Capsule().fill(isNight ? .white : .black))
                    .contentShape(Capsule())
                }
                .buttonStyle(PressStyle(scale: 0.97))
                .disabled(joining?.step == .asking)
                .transition(.swaps)
            }
            if let problem = joining?.problem { FoldWords(Text(problem).foregroundStyle(theme.text(.flare))).turns(problem).transition(.unfolds) }
        }
        .animation(Motion.quick, value: joining)
    }
}

/// Stands in the talk for as long as the Personal Agent has nothing to think with: what it needs, and the ways to give it that.
struct NeedsModel: View {
    let name: String
    let emoji: String
    let thinking: Thinking
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    /// Whether something was written for it just now, which it answers with its own light.
    @State private var isAsked = false

    var body: some View {
        // One that was signed in before only has to be asked again. Of others, the user still has to pick a model.
        let unpicked = thinking.unpicked, left = unpicked == nil ? thinking.providers.first(where: \.isSignedOut) : nil
        ChatRow(place: Talk.Place(isFirst: true, isLast: true)) {
            Orb(emoji: emoji, size: 28)
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                Text(left == nil ? "\(name) needs a model to think with" : "\(name) can’t think right now").font(.ui(16, .semibold)).tracking(-0.2)
                Text(unpicked.map { "\($0.title) is in. Pick the one that it should use." } ?? left.map { "\($0.title) is signed out." } ?? "Sign in with your OpenAI subscription, or use a key of your own.")
                    .font(.ui(13)).lineSpacing(2).foregroundStyle(theme.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 5)
                HStack(alignment: .top, spacing: 8) {
                    if unpicked != nil {
                        Button("Pick a model") { opens(nil) }.buttonStyle(.star(.violet))
                    } else {
                        ChatGPTButton(provider: left?.id)
                        Button(left == nil ? "Another way" : "Use another one") { opens("add") }
                            .buttonStyle(.star(.quiet))
                            .frame(height: 36)
                    }
                }
                .padding(.top, 16)
            }
            .padding(.init(top: 17, leading: 19, bottom: 18, trailing: 19))
            .frame(maxWidth: 440, alignment: .leading)
            .overlay { WaitsLight(isOn: isAsked, in: RoundedRectangle(cornerRadius: 20, style: .continuous)) }
            .talkCard(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .scaleEffect(isAsked && !model.reducesMotion ? 1.012 : 1, anchor: .leading)
            .animation(Motion.bounce, value: isAsked)
        }
        .onChange(of: model.askedForModel) { _, asked in
            isAsked = true
            Task {
                try? await Task.sleep(for: .seconds(1.3))
                if asked == model.askedForModel { isAsked = false }
            }
        }
    }

    /// The page with its models, where the list to pick from opens by itself.
    private func opens(_ part: String?) {
        withAnimation(Motion.glide) { (model.fenView, model.mindTab, model.openThinking) = (.mind, .models, part) }
    }
}

/// The light of something that waits for the user, along the edge of a card: it comes fast and goes slowly.
struct WaitsLight<S: InsettableShape>: View {
    let isOn: Bool
    let shape: S
    @Environment(\.theme) private var theme

    init(isOn: Bool, in shape: S) { (self.isOn, self.shape) = (isOn, shape) }

    var body: some View {
        ZStack {
            shape.strokeBorder(Brand.ember.opacity(0.4 * theme.glow), lineWidth: 7).blur(radius: 6)
            shape.strokeBorder(Brand.ember.opacity(0.85), lineWidth: 1.5)
        }
        .clipShape(shape)
        .opacity(isOn ? 1 : 0)
        .animation(.easeOut(duration: isOn ? 0.16 : 0.7), value: isOn)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension KnownPlace {
    /// Whose mark it goes by.
    var maker: Provider.Maker { self == .compatible ? .other : id == "anthropic" ? .anthropic : .openAI }
}

/// One of the four, by its mark and its name.
private struct PlaceTile: View {
    let place: KnownPlace
    let action: () -> Void
    @Environment(\.theme) private var theme
    @State private var isOver = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ProviderMark(maker: place.maker, size: 19)
                Text(place.name).font(.ui(13.5, .semibold)).lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 15)
            .frame(height: 54)
            .background { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Brand.violet.opacity(isOver ? 0.2 : 0)) }
            .glass(.sheet, in: RoundedRectangle(cornerRadius: 16, style: .continuous), fill: theme.chosen)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.97))
        .onHover { isOver = $0 }
        .animation(Motion.quick, value: isOver)
    }
}

/// Words with their sign behind them.
struct TrailingIcon: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.title
            configuration.icon.font(.system(size: 9.5, weight: .semibold))
        }
    }
}

extension View {
    /// Puts a field to type in into a place of its own on the sheet.
    func inWell() -> some View { modifier(Well()) }
}

private struct Well: ViewModifier {
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content.padding(.horizontal, 11).frame(minHeight: 32)
            .typesAnywhere()
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.well))
    }
}
