import AppKit
import StarfenKit
import SwiftUI

extension AppModel {
    /// The switch of the network. Turned on, it asks first, and only at the computer that is on that network. Off is off at once.
    func turnNetwork(_ isOn: Bool) {
        guard let network = world.machine.network else { return }
        if !isOn { perform(.setOnNetwork(false)) } else if isHere, network.here != nil { networkAsk = network.isPaused ? .another : .first }
    }

    /// What the user says to that question. Only the button of its card says yes.
    func answerNetworkAsk(_ yes: Bool) {
        guard networkAsk != nil else { return }
        networkAsk = nil
        if yes { perform(.setOnNetwork(true)) }
    }

    /// Escape on the page of this Mac says no to that question first, as “Cancel” does.
    func closesNetworkAsk() -> Bool {
        guard networkAsk != nil else { return false }
        answerNetworkAsk(false)
        return true
    }
}

/// The Tailscale app of this Mac, if it has one: the one from Tailscale's own site, or the one from the App Store.
enum TailscaleApp {
    private static let names = ["io.tailscale.ipn.macsys", "io.tailscale.ipn.macos"]
    static let download = URL(string: "https://tailscale.com/download")

    static var place: URL? { names.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first }

    static func open() {
        if let place { NSWorkspace.shared.openApplication(at: place, configuration: NSWorkspace.OpenConfiguration()) }
    }
}

/// The switch that the question about a network comes out of. Its place is only told while that is asked.
private struct NetworkSwitch: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

// MARK: The rows

/// The two ways that other devices reach this computer, as the last rows of how it runs. A switch is what the owner wants,
/// and the line under its name is how that is right now.
struct ReachRows: View {
    @Environment(AppModel.self) private var model
    @Environment(\.isPicture) private var isPicture
    /// Whether this Mac has an app that “Open Tailscale” can open. A picture shows the button in any case.
    @State private var hasTailscale = false

    var body: some View {
        let machine = model.world.machine, away = machine.tailscale.standing
        // A network is let in at the computer that is on it. From afar it is only seen while it is on, and can be switched off.
        if let network = machine.network, model.isHere || network.isOn {
            let near = network.standing
            ReachRow(
                title: "Reachable on your network", standing: near, words: words(near: near), isOn: network.isOn,
                canTurn: network.isOn || network.here != nil, asks: model.networkAsk != nil, set: { model.turnNetwork($0) }
            ) {
                if near == .paused, model.isHere {
                    Button("Allow here too") { model.turnNetwork(true) }.buttonStyle(.star(.plain, size: .small)).fixedSize()
                        .transition(.opacity)
                }
            }
        }
        ReachRow(title: "Reachable away from home", standing: away, words: words(away: away), isOn: machine.tailscale.isOn, set: { model.perform(.setReachable($0)) }) {
            // Only the Mac that Tailscale runs on can open it, or get it.
            if model.isHere, away.isStuck, let fix = machine.tailscale.fix, fix == .get || hasTailscale || isPicture {
                Button(fix == .open ? "Open Tailscale" : "Get Tailscale") {
                    if fix == .open { TailscaleApp.open() } else if let page = TailscaleApp.download { NSWorkspace.shared.open(page) }
                }
                .buttonStyle(.star(.plain, size: .small)).fixedSize()
                .transition(.opacity)
            }
        }
        .task(id: machine.tailscale.fix) { hasTailscale = machine.tailscale.fix == .open && TailscaleApp.place != nil }
        .onDisappear { model.networkAsk = nil }
    }

    private func words(near standing: Standing) -> String {
        switch standing {
        case .off, .address: "Devices on the same network reach it directly, without Tailscale."
        case .settingUp: "Setting it up…"
        case .trouble(let why): why
        case .paused: model.isHere ? "Paused on this network. It’s on for the one you allowed." : "Paused on the network it is on now. It’s on for the one you allowed."
        case .noNetwork: model.isHere ? "This Mac isn’t on a network right now." : "It isn’t on a network right now."
        }
    }

    private func words(away standing: Standing) -> String {
        switch standing {
        case .settingUp: "Setting it up…"
        case .trouble(let why): why
        case .off, .address, .paused, .noNetwork: "Through Tailscale. Your own devices find it from anywhere, and nobody else does."
        }
    }
}

/// Takes an address along, and says so with a check for a moment.
private struct CopiesLink: View {
    let link: String
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var copies = 0
    @State private var isCopied = false
    @State private var isOver = false

    var body: some View {
        Button {
            model.pasteboard.clearContents()
            model.pasteboard.setString(link, forType: .string)
            copies += 1
            isCopied = true
        } label: {
            Image(systemName: isCopied ? "checkmark" : "doc.on.doc").font(.system(size: 10, weight: .semibold))
                .foregroundStyle(isCopied ? theme.text(.green) : isOver ? theme.text : theme.text3)
                .turns(isCopied, alignment: .center)
                .frame(width: 26, height: 24)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.ink.opacity(isOver ? 0.09 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .hovers($isOver)
        .animation(Motion.quick, value: isCopied)
        // It is taller than the line it stands in, and the row stays as it is.
        .padding(.vertical, -5)
        .help("Copy \(link)")
        .accessibilityLabel(isCopied ? "Copied" : "Copy \(link)")
        .task(id: copies) {
            guard isCopied, (try? await Task.sleep(for: .seconds(1.6))) != nil else { return }
            isCopied = false
        }
    }
}

/// One of those rows. What stands under the name gives way to how it is now, and the row grows for words that need more room.
private struct ReachRow<Does: View>: View {
    let title: String
    let standing: Standing
    /// What stands under the name, unless that is an address.
    let words: String
    let isOn: Bool
    var canTurn = true
    /// Whether the question about the network is asked: then it comes out of this switch.
    var asks = false
    let set: (Bool) -> Void
    @ViewBuilder var does: Does
    @Environment(\.theme) private var theme
    @Environment(\.stillSky) private var stillSky
    @Environment(\.isResting) private var isResting
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // A switch that is on while nothing gets through has the light of what waits for the user. Without a network there is nothing to say loudly.
        let isStuck = isOn && standing.isStuck, light: Light = isStuck ? .ember : .green, told = Told(standing: standing, isStuck: isStuck && standing != .noNetwork)
        FormRow {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.ui(13.5, .medium))
                line(isStuck: told.isStuck).turns(told, .swaps, alignment: .topLeading)
            }
            .padding(.vertical, 9)
            .animation(Motion.quick, value: told)
            Spacer(minLength: 8)
            does
            Toggle2(isOn: Binding(get: { isOn }, set: { set($0) }), light: light)
                .shadow(color: Light.ember.color.opacity(isStuck ? 0.5 * theme.glow : 0), radius: 5)
                .animation(Motion.quick, value: light)
                .opacity(canTurn ? 1 : 0.45)
                .disabled(!canTurn)
                .accessibilityLabel(title)
                .transformAnchorPreference(key: NetworkSwitch.self, value: .bounds) { spot, here in if asks { spot = here } }
        }
    }

    /// What decides how the line under the name looks. Another look takes the place of the one before.
    private struct Told: Hashable {
        let standing: Standing
        let isStuck: Bool
    }

    @ViewBuilder private func line(isStuck: Bool) -> some View {
        if case .address(let address) = standing {
            HStack(spacing: 3) {
                Text(address).font(.code(11.5)).foregroundStyle(theme.text(.glacier)).lineLimit(1).truncationMode(.middle)
                    .textSelection(.enabled)
                if let link = standing.link { CopiesLink(link: link) }
            }
        } else {
            HStack(alignment: .top, spacing: 7) {
                if isStuck {
                    StatusDot(light: .ember, size: 7).padding(.top, 4)
                } else if standing == .settingUp {
                    Lights<TurningView>(isStill: stillSky || reduceMotion, isPaused: isResting) { view in
                        view.color = Light.violet.layerColor()
                        view.track = (theme.sky == .night ? NSColor.white : NSColor.black).withAlphaComponent(0.16).cgColor
                        (view.thick, view.inset) = (1.6, 0.8)
                    }
                    .frame(width: 11, height: 11)
                    .padding(.top, 2)
                }
                Text(words).font(.ui(11.5)).foregroundStyle(isStuck || standing == .settingUp ? theme.text2 : theme.text3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: The question

/// The question before the devices of a network are let in: what can happen there, where this computer is reached, and who gets in.
private struct NetworkAskCard: View {
    static let width: CGFloat = 384
    let ask: NetworkAsk
    /// Where devices would reach it on the network that it is on now.
    let address: String?
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        let title = ask == .first ? "Turn on for this network?" : "Allow this network too?"
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.ui(20, .bold)).tracking(-0.4).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 8) {
                StatusDot(light: .ember, size: 7).padding(.top, 5.5)
                Text("What’s sent isn’t encrypted here. Anyone on this network could read it and take control.")
                    .font(.ui(13.5)).lineSpacing(2).foregroundStyle(theme.text2).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 6)
            VStack(spacing: 0) {
                line("Address") {
                    Text(address ?? "").font(.code(12.5, .semibold)).foregroundStyle(theme.text(.glacier)).lineLimit(1).truncationMode(.middle)
                        .contentTransition(.opacity)
                }
                line("Who gets in") { Text("Devices you paired, nobody else") }
                line("Other networks") { Text("Wait for your yes") }
                theme.edge.frame(height: 1)
            }
            .padding(.top, 16)
            .animation(Motion.quick, value: address)
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                Button("Cancel") { model.answerNetworkAsk(false) }.buttonStyle(.star(.plain, size: .roomy)).fixedSize()
                // The only yes there is to this. No key says it, and no word that was typed.
                Button(ask == .first ? "Turn on" : "Allow") { model.answerNetworkAsk(true) }.buttonStyle(.star(.go, size: .roomy)).fixedSize()
            }
            .padding(.top, 18)
        }
        .padding(.init(top: 24, leading: 24, bottom: 20, trailing: 24))
        .frame(width: Self.width, alignment: .leading)
        .glass(.solid, radius: 28)
        .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .onTapGesture {}
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityLabel(title)
    }

    /// What it is about at the left, and how that is at the right, under a hair.
    private func line(_ name: String, @ViewBuilder _ value: () -> some View) -> some View {
        VStack(spacing: 0) {
            theme.edge.frame(height: 1)
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text(name).font(.ui(13.5, .semibold)).fixedSize()
                Spacer(minLength: 0)
                value().font(.ui(12.5)).foregroundStyle(theme.text3).multilineTextAlignment(.trailing)
            }
            .padding(.vertical, 10)
        }
    }
}

/// Lays that question over all of the settings for as long as it is asked, with a veil under it.
private struct AsksAboutNetwork: ViewModifier {
    /// What is asked, and where the switch is, as far as that is told.
    private struct Asked: Equatable {
        var ask: NetworkAsk?
        var from: CGRect?
    }

    /// The card as it came out. It stays so on its way back, whatever the page does meanwhile.
    private struct Shown: Equatable {
        var ask: NetworkAsk
        var from: CGRect
        var turn: Int
    }

    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var shown: Shown?
    @State private var isGoing = false
    @State private var turns = 0

    func body(content: Content) -> some View {
        content.overlayPreferenceValue(NetworkSwitch.self) { spot in
            GeometryReader { room in
                ZStack {
                    if let shown {
                        theme.base.opacity(isGoing ? 0 : 0.45).allowsHitTesting(false).transition(.opacity)
                        // The card is as small as the switch where it comes out, with its middle on the middle of that.
                        let small = max(0.05, shown.from.width / NetworkAskCard.width)
                        ComesOut(of: Self.still(from: shown.from, in: room.size, small: small), small: Double(small), bounce: 0.08, isGoing: isGoing) {
                            ZStack {
                                // A click beside the card says no. One on its glass, where nothing is, does nothing.
                                Color.clear.contentShape(Rectangle()).onTapGesture { model.answerNetworkAsk(false) }
                                NetworkAskCard(ask: shown.ask, address: model.world.machine.network?.here)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        .id(shown.turn)
                        .allowsHitTesting(!isGoing)
                    }
                }
                .onChange(of: Asked(ask: model.networkAsk, from: spot.map { room[$0] }), initial: true) { _, asked in take(asked) }
                // Where there is no network anymore, there is none to say yes for.
                .onChange(of: model.world.machine.network?.here == nil) { _, isGone in if isGone { model.answerNetworkAsk(false) } }
            }
        }
    }

    /// The point of the room that stays where it is while the card grows. Its middle is the room's, and begins on the switch's.
    private static func still(from: CGRect, in room: CGSize, small: CGFloat) -> CGRect {
        CGRect(x: (from.midX - room.width / 2 * small) / (1 - small), y: (from.midY - room.height / 2 * small) / (1 - small), width: 0, height: 0)
    }

    private func take(_ asked: Asked) {
        if let ask = asked.ask {
            guard shown?.ask != ask || isGoing, let from = asked.from else { return }
            turns += 1
            withAnimation(.easeOut(duration: 0.2)) { (shown, isGoing) = (Shown(ask: ask, from: from, turn: turns), false) }
        } else if let leaving = shown, !isGoing {
            withAnimation(.easeOut(duration: 0.18)) { isGoing = true }
            Task {
                // As long as the card takes to be back in its switch.
                try? await Task.sleep(for: .milliseconds(380))
                if shown == leaving, isGoing { (shown, isGoing) = (nil, false) }
            }
        }
    }
}

extension View {
    /// Has the question about the network asked over this, from where its switch is.
    func asksAboutNetwork() -> some View { modifier(AsksAboutNetwork()) }
}
