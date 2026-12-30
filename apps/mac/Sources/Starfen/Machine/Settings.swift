import StarfenKit
import SwiftUI

/// Settings: how the app looks, the Working Agents, the devices that have a key, and how Starfen runs here.
/// One of them is on the page at a time, and the list at the left says which.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack {
            SkyBackdrop(palette: .files).padding(.top, model.isFullScreen ? -PanelStageView.over : 0)
            // The Devices page has a wall of frosted glass before the sky. Its windows are cut into that.
            (theme.sky == .night ? Color(.sRGB, red: 0.035, green: 0.045, blue: 0.1, opacity: 0.64) : Color.white.opacity(0.56))
                .opacity(model.settingsTab == .devices ? 1 : 0)
                .allowsHitTesting(false)
            HStack(spacing: 0) {
                list
                    .frame(width: Sidebar.width)
                    .glass(.pane, radius: 20)
                    .padding(.init(top: 8, leading: 8, bottom: 8, trailing: 0))
                ZStack {
                    if model.settingsTab == .devices {
                        // The devices have the whole page, and nothing of it scrolls.
                        DevicesPane().transition(.swaps)
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 0) {
                                // The words of two pages on top of each other can't be read, so the one gives way to the other.
                                Group {
                                    switch model.settingsTab {
                                    case .appearance: AppearancePane()
                                    case .agents: CrewPane()
                                    case .devices: EmptyView()
                                    case .mac: MacPane()
                                    }
                                }
                                .transition(.swaps)
                            }
                            .padding(.horizontal, 24)
                            .padding(.top, 52)
                            .padding(.bottom, 28)
                            .column(Page.column)
                        }
                        .scrollIndicators(.never)
                        .transition(.swaps)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .topTrailing) {
                    Button {
                        // Escape closes what is open on a page first: a card of the devices, or the question about the network.
                        if NSApp.currentEvent?.type == .keyDown, model.closesNetworkAsk() || model.closesDeviceCard() { return }
                        model.overlay = nil
                    } label: {
                        CapsuleControl { Text("Done").fontWeight(.semibold) }
                    }
                    .buttonStyle(PressStyle())
                    .keyboardShortcut(model.closesPanel)
                    .help("Back to where you were (esc)")
                    .padding(.top, 10)
                    .padding(.trailing, 14)
                }
            }
        }
        .asksAboutNetwork()
        .onExitCommand { if model.folderAsk == nil, !model.closesNetworkAsk() { model.overlay = nil } }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 0) {
                LightsRoom()
                Spacer(minLength: 0)
            }
            .padding(.leading, 12)
            .frame(height: 38)
            Text("Settings").font(.ui(20, .bold)).tracking(-0.4)
                .padding(.horizontal, 18)
                .padding(.top, 6)
                .padding(.bottom, 12)
            VStack(spacing: 2) {
                ForEach(SettingsTab.allCases, id: \.self) { tab in
                    SideRow(symbol: tab.symbol, title: tab.title, isOn: model.settingsTab == tab) {
                        withAnimation(Motion.quick) { model.settingsTab = tab }
                    }
                }
            }
            .padding(.horizontal, 8)
            Spacer(minLength: 8)
            Text("Starfen \(model.updates.update.current)").font(.ui(11)).foregroundStyle(theme.text3)
                .padding(.horizontal, 18)
                .padding(.bottom, 14)
        }
    }

    /// The version of the app, as its bundle says it.
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "in the making"
    }

    /// The name of this build, from what `scripts/build` wrote down about its commit. A release is only its numbers.
    static let fullVersion: String = {
        func said(_ key: String) -> String? { Bundle.main.object(forInfoDictionaryKey: key) as? String }
        if let named = said("StarfenVersion") { return named }
        guard let commit = said("StarfenCommit"), let commits = said("StarfenCommits").flatMap({ Int($0) }) else { return version }
        return VersionWords.name(file: version, released: said("StarfenReleased"), commits: commits, commit: commit, built: said("StarfenBuilt"))
    }()
}

/// One part of a page of settings: a name over a sheet with what belongs there, and under it a line on how
/// it works.
struct SettingsPart<Trailing: View, Content: View, Foot: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content
    @ViewBuilder var foot: Foot

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                GroupLabel(title).lineLimit(1)
                Spacer(minLength: 4)
                trailing
            }
            .frame(minHeight: 24)
            .padding(.horizontal, 4)
            .padding(.bottom, 8)
            VStack(alignment: .leading, spacing: 0) { content }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .glass(.sheet, radius: 16)
            foot.padding(.horizontal, 4).padding(.top, 8)
        }
        // A row that comes in goes along with its part, when something closes above that at the same time.
        .geometryGroup()
        .padding(.bottom, 28)
    }
}

extension SettingsPart where Foot == FootWords? {
    init(title: String, foot: String? = nil, @ViewBuilder trailing: () -> Trailing, @ViewBuilder content: () -> Content) {
        self.init(title: title, trailing: trailing, content: content) { foot.map { FootWords($0) } }
    }
}

extension SettingsPart where Trailing == EmptyView, Foot == FootWords? {
    init(title: String, foot: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title: title, foot: foot, trailing: { EmptyView() }, content: content)
    }
}

extension SettingsPart where Trailing == EmptyView {
    /// With more than words under it, such as something to set.
    init(title: String, @ViewBuilder content: () -> Content, @ViewBuilder foot: () -> Foot) {
        self.init(title: title, trailing: { EmptyView() }, content: content, foot: foot)
    }
}

/// A line on how something works, in small letters under it.
struct FootWords: View {
    let text: AttributedString
    @Environment(\.theme) private var theme

    /// Words that may have links in them, as Markdown writes them.
    init(_ text: String) {
        self.text = (text.contains("](") ? try? AttributedString(markdown: text) : nil) ?? AttributedString(text)
    }

    var body: some View {
        Text(text).tint(theme.text(.glacier)).font(.ui(11.5)).lineSpacing(2).foregroundStyle(theme.text3).fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: How it looks

/// How the app looks: by night or by day, how clear its glass is, and how much of the aurora there is.
/// Everything changes as it is set, so the window itself is where it is tried.
private struct AppearancePane: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        @Bindable var model = model
        let appearance = model.appearance
        PageHead(title: "Appearance", about: "How Starfen looks on this Mac. It changes as you set it.")
        SettingsPart(title: "Sky") {
            HStack(spacing: 10) {
                ForEach(Appearance.Mode.allCases, id: \.self) { mode in
                    ModeCard(mode: mode, isOn: appearance.mode == mode) {
                        withAnimation(.easeInOut(duration: 0.35)) { model.choose(mode) }
                    }
                }
            }
            .padding(12)
        }
        SettingsPart(
            title: "Glass",
            foot: model.reducesTransparency
                ? "This Mac is set to reduce transparency, so the glass is solid whatever is chosen here. That is in System Settings, under Accessibility, Display."
                : "Solid glass is the easiest to read. Clear glass lets more of the sky through."
        ) {
            FormRow(isFirst: true) {
                Text("Glass").font(.ui(13.5, .medium)).frame(width: 64, alignment: .leading)
                Text("Solid").font(.ui(11.5)).foregroundStyle(theme.text3)
                Slider(value: $model.appearance.glass, in: 0...1)
                    .tint(Brand.violet)
                    .disabled(model.reducesTransparency)
                    .accessibilityLabel("How clear the glass is")
                Text("Clear").font(.ui(11.5)).foregroundStyle(theme.text3)
            }
        }
        SettingsPart(title: "Aurora", foot: "It holds still by itself while the window is behind others, when nobody has touched this Mac for a while, in Low Power Mode, and when this Mac is set to reduce motion.") {
            FormRow(isFirst: true) {
                Text("Light").font(.ui(13.5, .medium)).frame(width: 64, alignment: .leading)
                Text("Faint").font(.ui(11.5)).foregroundStyle(theme.text3)
                Slider(value: $model.appearance.aurora, in: 0...1)
                    .tint(Brand.violet)
                    .accessibilityLabel("How bright the aurora is")
                Text("Bright").font(.ui(11.5)).foregroundStyle(theme.text3)
            }
            FormRow {
                VStack(alignment: .leading, spacing: 2) {
                    Text("The aurora moves").font(.ui(13.5, .medium))
                    Text("So do the lights of an agent that thinks.").font(.ui(11.5)).foregroundStyle(theme.text3)
                }
                Spacer(minLength: 8)
                Toggle2(isOn: $model.appearance.moves, light: .green)
                    .accessibilityLabel("The aurora moves")
            }
        }
        HStack {
            Spacer()
            Button("Back to the usual") { model.wearUsual() }
            .buttonStyle(.star(.plain))
            .disabled(appearance == .usual)
            .animation(Motion.quick, value: appearance == .usual)
        }
    }
}

/// One of the skies to choose from, with a small picture of the window under it.
private struct ModeCard: View {
    let mode: Appearance.Mode
    let isOn: Bool
    let action: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var isOver = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 9) {
                picture
                    .frame(height: 84)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                HStack(spacing: 6) {
                    Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(isOn ? theme.text(.violet) : theme.text3)
                    Text(mode.title).font(.ui(13, isOn ? .semibold : .medium)).foregroundStyle(isOn ? theme.text : theme.text2)
                }
            }
            .padding(8)
            .padding(.bottom, 2)
            .frame(maxWidth: .infinity)
            .background(Lozenge(isOn: isOn, isOver: isOver, radius: 14))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.98))
        .hovers($isOver)
        .accessibilityLabel(mode.title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// The window, small: by night, by day, or half of each for the sky that follows the Mac.
    @ViewBuilder private var picture: some View {
        switch mode {
        case .night: SmallWindow(sky: .night)
        case .day: SmallWindow(sky: .day)
        case .system:
            SmallWindow(sky: .day).overlay {
                GeometryReader { geometry in
                    SmallWindow(sky: .night)
                        .mask(alignment: .leading) { Rectangle().frame(width: geometry.size.width / 2) }
                }
            }
        }
    }
}

/// A small picture of the window under one sky: its list at the left, and two things that were said.
private struct SmallWindow: View {
    let sky: Sky
    @Environment(AppModel.self) private var model

    var body: some View {
        let dress = Dress(sky: sky, clear: model.dress.clear, aurora: model.dress.aurora)
        let (theme, glass) = (dress.theme, dress.glass)
        let isNight = sky == .night
        ZStack(alignment: .topLeading) {
            theme.windowBackground
            // The light of the aurora, as two soft bands.
            GeometryReader { geometry in
                Ellipse().fill(Brand.green.opacity(isNight ? 0.5 : 0.3)).blur(radius: 14)
                    .frame(width: geometry.size.width * 0.8, height: 30)
                    .offset(x: geometry.size.width * 0.3, y: -6)
                Ellipse().fill(Brand.violet.opacity(isNight ? 0.55 : 0.32)).blur(radius: 16)
                    .frame(width: geometry.size.width * 0.7, height: 34)
                    .offset(x: geometry.size.width * 0.05, y: 22)
            }
            .opacity(dress.auroraOpacity)
            HStack(alignment: .top, spacing: 6) {
                RoundedRectangle(cornerRadius: 5, style: .continuous).fill(glass.fill(.pane))
                    .frame(width: 34)
                    .overlay(alignment: .topLeading) {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(0..<3, id: \.self) { index in
                                Capsule().fill(theme.ink.opacity(index == 0 ? 0.5 : 0.22)).frame(width: index == 1 ? 16 : 22, height: 3)
                            }
                        }
                        .padding(6)
                    }
                VStack(alignment: .leading, spacing: 5) {
                    Capsule().fill(glass.fill(.sheet)).frame(width: 46, height: 11)
                    Capsule().fill(glass.mine).frame(width: 36, height: 11).frame(maxWidth: .infinity, alignment: .trailing)
                    Spacer(minLength: 0)
                    Capsule().fill(glass.fill(.control)).frame(height: 11)
                }
            }
            .padding(6)
        }
        .accessibilityHidden(true)
    }
}

// MARK: This Mac

/// How Starfen runs here: since when, whether it starts by itself, stays awake, and can be reached from afar.
private struct MacPane: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    /// How this app stands to the Starfen it shows: it runs it, it found it running, or it is a device of it.
    private var note: String {
        if !model.isHere { return "This Mac is one of its devices." }
        if model.runsItself { return "Started by this app, and stops when you quit it." }
        return "It goes on when this window is closed."
    }

    var body: some View {
        let machine = model.world.machine
        PageHead(title: "This Mac", about: "Where Starfen runs, and how.")
        SettingsPart(title: "Starfen") {
            // Its light ends in a line of its own, so the row under it begins like a first one.
            VersionHero()
            FormRow(isFirst: true) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.isHere ? "Runs on this Mac" : "Runs on \(model.serverName ?? machine.name)")
                        .font(.ui(13.5, .medium)).lineLimit(1)
                    Text([machine.since.isEmpty ? "" : "Since \(machine.since).", note].filter { !$0.isEmpty }.joined(separator: " "))
                        .font(.ui(11.5)).foregroundStyle(theme.text3).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button("Change…") { AppDelegate.shared?.changeHome() }
                    .buttonStyle(.star(.plain, size: .small))
                    .help("Run Starfen on this Mac, or look at one that runs elsewhere")
            }
            .padding(.vertical, 6)
            if let words = model.fit.words(on: model.serverPlace) {
                FormRow {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(words.what).font(.ui(13.5, .medium)).lineLimit(1)
                        Text(words.why).font(.ui(11.5)).foregroundStyle(theme.text(.ember)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                }
                .padding(.vertical, 6)
                .transition(.unfolds)
            }
            // The number stands above. Until there is somewhere to ask for new versions, nothing else is to say or to switch on.
            if model.updates.update.canLook {
                UpdateRow()
                option("Updates by itself", about: "A new version is put in when no agent is at work.", isOn: model.updates.update.isAutomatic) {
                    model.updates.sets(automatic: $0)
                }
            }
        }
        SettingsPart(title: "Files") {
            FormRow(isFirst: true) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Shared folder").font(.ui(13.5, .medium))
                    if let shared = machine.shared {
                        Text(shared).font(.code(11.5)).foregroundStyle(theme.text(.glacier)).lineLimit(1).truncationMode(.middle)
                            .textSelection(.enabled)
                            .turns(shared).transition(.swaps)
                        if model.desk.sharedLack != nil {
                            Text("It can’t be opened right now.").font(.ui(11.5)).foregroundStyle(theme.text(.ember)).transition(.swaps)
                        }
                    } else {
                        Text("One folder that all of your devices see and change.").font(.ui(11.5)).foregroundStyle(theme.text3).transition(.swaps)
                    }
                }
                .padding(.vertical, 9)
                Spacer(minLength: 8)
                if machine.shared != nil {
                    Button("Stop sharing") { model.perform(.setShared(nil)) }
                        .buttonStyle(.star(.quiet, size: .small))
                        .help("Its files stay where they are")
                        .transition(.opacity)
                }
                Button(machine.shared == nil ? "Choose…" : "Change…") { model.chooseShared() }.buttonStyle(.star(.plain, size: .small))
                    .turns(machine.shared == nil, alignment: .trailing)
            }
        }
        .animation(Motion.fold, value: machine.shared)
        .animation(Motion.fold, value: model.desk.sharedLack != nil)
        .task { await model.desk.checkShared() }
        SettingsPart(title: "How it runs") {
            option("Starts when you log in", about: "So the agents are there before you are.", isOn: machine.startsAtLogin, isFirst: true) {
                model.perform(.setStartsAtLogin($0))
            }
            // A Mac that only looks in from afar has no agents of its own to stay awake for.
            if model.isHere {
                option("Stays awake while agents work", about: "It may sleep again as soon as they are done.", isOn: machine.staysAwake) {
                    model.perform(.setStaysAwake($0))
                }
            }
            ReachRows()
        }
        // What is told of a way to reach it changes by itself, and may need another line. The rows make room for that.
        .animation(Motion.fold, value: machine.tailscale.standing)
        .animation(Motion.fold, value: machine.network?.standing)
    }

    private func option(_ title: String, about: String, isOn: Bool, isFirst: Bool = false, set: @escaping (Bool) -> Void) -> some View {
        FormRow(isFirst: isFirst) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.ui(13.5, .medium))
                Text(about).font(.ui(11.5)).foregroundStyle(theme.text3)
            }
            Spacer(minLength: 8)
            Toggle2(isOn: Binding(get: { isOn }, set: set), light: .green)
                .accessibilityLabel(title)
        }
    }
}
