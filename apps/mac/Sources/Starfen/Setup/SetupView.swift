import StarfenKit
import SwiftUI

/// The first window: where Starfen is. On this Mac, or on another computer.
struct SetupView: View {
    @Environment(SetupModel.self) private var model
    @Environment(\.chrome) private var chrome

    var body: some View {
        let theme = Theme(sky: model.sky)
        // What comes next begins with the Personal Agent, whose sky this is already then.
        let isComing = if case .coming = model.step { true } else { false }
        ZStack {
            theme.windowBackground
            Aurora(palette: isComing ? .fen : .sky)
            LinearGradient(
                stops: [.init(color: theme.base.opacity(0.1), location: 0), .init(color: theme.base.opacity(0.55), location: 0.5), .init(color: theme.base.opacity(0.8), location: 1)],
                startPoint: .top, endPoint: .bottom
            )
            // What leaves a stack goes behind all that is in it. Here that would be the sky, so these have a stack of their own.
            ZStack {
                if case .coming(let name) = model.step {
                    Coming(name: name).transition(.opacity)
                } else {
                    GeometryReader { space in
                        question(theme, in: space.size)
                    }
                    .transition(.opacity)
                }
            }
        }
        .wears(Dress(sky: model.sky))
        .foregroundStyle(theme.text)
        .font(.ui(13))
        .modifier(DrawnFrame(isOn: chrome == .drawn))
        .preferredColorScheme(theme.sky.scheme)
        .animation(Motion.spring, value: model.step)
    }

    private func question(_ theme: Theme, in size: CGSize) -> some View {
        // A low window leaves the mark out, and keeps the question and both answers.
        let isLow = size.height < 690
        return VStack(spacing: 0) {
            Spacer(minLength: isLow ? 30 : 24)
            head(theme, isLow: isLow)
            HStack(alignment: .top, spacing: 14) {
                HereCard()
                ElsewhereCard()
            }
            .frame(maxWidth: 820)
            .padding(.top, isLow ? 18 : 26)
            Spacer(minLength: isLow ? 10 : 18)
        }
        .padding(.horizontal, 28)
        .frame(width: size.width, height: size.height)
    }

    private func head(_ theme: Theme, isLow: Bool) -> some View {
        VStack(spacing: 0) {
            if !isLow, let icon = AppIcon.image {
                Image(nsImage: icon).resizable().interpolation(.high).frame(width: 56, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .shadow(color: .black.opacity(0.45), radius: 14, y: 8)
                    .padding(.bottom, 16)
            }
            Text("Where does Starfen run?")
                .font(.ui(isLow ? 26 : 30, .bold)).tracking(-0.7)
            Text("Starfen is where your agents work.\nOne computer runs it, and your other devices join it.")
                .font(.ui(14)).foregroundStyle(theme.text2)
                .multilineTextAlignment(.center).lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
        }
    }
}

/// While Starfen comes and there is nothing yet to show: the sky, and only if it takes a while, a word for what goes on.
private struct Coming: View {
    let name: String?
    @State private var tells = false
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack {
            if tells {
                HStack(spacing: 9) {
                    ProgressView().controlSize(.small)
                    Text(name.map { "Reaching \($0)…" } ?? "Starting Starfen…").font(.ui(13.5, .medium)).foregroundStyle(theme.text2)
                }
                .transition(.opacity)
            }
        }
        .animation(Motion.glide, value: tells)
        .task {
            try? await Task.sleep(for: .seconds(1))
            tells = !Task.isCancelled
        }
    }
}

/// What both choices look like: a mark, a name, a few words, and what to do.
private struct SetupCard<Content: View>: View {
    let symbol: String
    let light: Light
    let title: String
    let words: String
    @ViewBuilder var content: Content
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .medium)).foregroundStyle(theme.text(light))
                .frame(width: 44, height: 44)
                .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(light.color.opacity(0.14)))
                .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(light.color.opacity(0.35), lineWidth: 1))
            Text(title).font(.ui(19, .semibold)).tracking(-0.3).padding(.top, 14)
            Text(words)
                .font(.ui(13)).foregroundStyle(theme.text2).lineSpacing(2.5)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
            Spacer(minLength: 16)
            content
        }
        .padding(20)
        .frame(maxWidth: .infinity, minHeight: 366, maxHeight: 366, alignment: .topLeading)
        .glass(.pane, radius: 24)
    }
}

/// A line that says how something stands, with a dot in its color.
private struct StatusLine: View {
    let light: Light?
    let text: String
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle().fill(light?.color ?? theme.ink.opacity(0.3)).frame(width: 7, height: 7)
                .shadow(color: (light?.color ?? .clear).opacity(0.8 * theme.glow), radius: 4)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
            Text(rich(text, strong: theme.text, size: 12.5)).font(.ui(12.5)).foregroundStyle(theme.text2)
                .fixedSize(horizontal: false, vertical: true)
                .turns(text)
        }
        .animation(Motion.quick, value: text)
    }
}

private struct HereCard: View {
    @Environment(SetupModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        SetupCard(
            symbol: "laptopcomputer", light: .green, title: "On this Mac",
            words: "Agents work here, and your files stay here.\nYour other devices come in from anywhere."
        ) {
            VStack(alignment: .leading, spacing: 12) {
                StatusLine(light: standing.light, text: standing.words)
                HStack(spacing: 8) {
                    if model.hasServer || model.runsHere {
                        Button(action: model.startHere) {
                            HStack(spacing: 7) {
                                if model.step == .starting { ProgressView().controlSize(.small).tint(Brand.onAurora).transition(.opacity) }
                                let words = model.step == .starting ? (model.runsHere ? "Opening…" : "Starting…") : (model.runsHere ? "Open Starfen" : "Start Starfen")
                                Text(words).turns(words, alignment: .center)
                            }
                        }
                        .buttonStyle(.star(.go, size: .large, wide: true))
                        .keyboardShortcut(.defaultAction)
                    } else {
                        Button("Find it…", action: model.findServer)
                            .buttonStyle(.star(.plain, size: .large, wide: true))
                    }
                }
                .disabled(model.isBusy)
                // While the other computer is asked, this way waits.
                .opacity(model.isBusy && model.step != .starting ? 0.45 : 1)
            }
            .animation(Motion.quick, value: [model.hasServer, model.runsHere])
        }
    }

    /// How it is with the server on this Mac.
    private var standing: (light: Light?, words: String) {
        if let problem = model.problemHere { return (.flare, problem) }
        if model.runsHere { return (.green, "**Running here already.** The app opens it.") }
        if model.hasServer { return (nil, "Not running yet. It starts and stops with the app.") }
        return (.ember, "**Starfen isn’t installed here.** Install it, or find it.")
    }
}

private struct ElsewhereCard: View {
    @Environment(SetupModel.self) private var model
    @Environment(\.theme) private var theme
    @FocusState private var focus: Field?

    private enum Field { case address, code }

    var body: some View {
        @Bindable var model = model
        SetupCard(
            symbol: "point.3.connected.trianglepath.dotted", light: .violet, title: "On another computer",
            words: "Starfen already runs somewhere else.\nThis Mac joins it as one of its devices."
        ) {
            if case .checking(let number) = model.step {
                check(number).transition(.swaps)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    field("link", "Its address, or the link it shows", text: $model.address, isCode: false)
                        .focused($focus, equals: .address)
                        .onChange(of: model.address) { _, _ in model.addressChanged() }
                        .onReturn { focus = .code }
                    field("key.horizontal", "Code: XXXX-XXXX-XXXX-XXXX", text: $model.code, isCode: true)
                        .focused($focus, equals: .code)
                        .onReturn(model.join)
                    if let problem = model.problemElsewhere {
                        StatusLine(light: .flare, text: problem).padding(.top, 2).transition(.swaps)
                    } else {
                        Text(rich("Get a code there: `starfen pair`, or **Add a device**.", strong: theme.text2, size: 11.5))
                            .font(.ui(11.5)).foregroundStyle(theme.text3)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 2)
                            .transition(.swaps)
                    }
                    Button(action: model.join) {
                        HStack(spacing: 7) {
                            if model.step == .asking { ProgressView().controlSize(.small).transition(.opacity) }
                            Text(model.step == .asking ? "Asking…" : "Join it").turns(model.step == .asking, alignment: .center)
                        }
                    }
                    .buttonStyle(.star(model.canJoin ? .violet : .plain, size: .large, wide: true))
                    .disabled(model.isBusy || !model.canJoin)
                    .opacity(model.step == .asking ? 1 : model.isBusy ? 0.45 : model.canJoin ? 1 : 0.6)
                    .padding(.top, 4)
                }
                .animation(Motion.quick, value: model.problemElsewhere)
                .animation(Motion.quick, value: model.canJoin)
                .transition(.swaps)
            }
        }
    }

    private func field(_ symbol: String, _ prompt: String, text: Binding<String>, isCode: Bool) -> some View {
        HStack(spacing: 9) {
            Image(systemName: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(theme.text3).frame(width: 16).allowsHitTesting(false)
            HintField(prompt, text: text)
                .font(isCode ? .code(13, .medium) : .ui(13))
                .autocorrectionDisabled()
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .typesAnywhere()
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(theme.well))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(theme.ink.opacity(0.12), lineWidth: 1).allowsHitTesting(false))
        .disabled(model.isBusy)
    }

    /// The number that both screens show. Who sees the same one on the other computer allows this Mac there.
    private func check(_ number: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ForEach(Array(number.enumerated()), id: \.offset) { _, digit in
                    Text(String(digit))
                        .font(.round(26, .bold))
                        .frame(width: 44, height: 52)
                        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(theme.ink.opacity(0.09)))
                        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Brand.violet.opacity(0.5), lineWidth: 1))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("The number is \(number.map(String.init).joined(separator: " "))")
            Text(rich("**The other computer shows a number too.** If it’s this one, allow this Mac there.", strong: theme.text, size: 12.5))
                .font(.ui(12.5)).foregroundStyle(theme.text2)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Waiting for a yes…").font(.ui(12.5)).foregroundStyle(theme.text3)
                Spacer(minLength: 4)
                Button("Cancel", action: model.cancel).buttonStyle(.star(.plain, size: .regular))
            }
        }
    }
}
