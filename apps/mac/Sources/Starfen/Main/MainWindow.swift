import StarfenKit
import SwiftUI

/// Who draws the window's frame: the system for a real window, the app itself for a picture.
enum Chrome: Sendable {
    case system, drawn
}

private struct ChromeKey: EnvironmentKey {
    static let defaultValue = Chrome.system
}

extension EnvironmentValues {
    var chrome: Chrome {
        get { self[ChromeKey.self] }
        set { self[ChromeKey.self] = newValue }
    }
}

/// The window: a sky over all of it, the list as a sheet of glass at the left, and beside it the bar and one of the three places.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.chrome) private var chrome
    @Environment(\.stillSky) private var stillSky
    /// The list at the left, which can be hidden for a while.
    @State private var list = PagesKeeper()

    var body: some View {
        let theme = model.theme, isArriving = model.arrival?.isLeaving == false, palette = isArriving ? .sky : model.palette
        ZStack {
            SkyBackdrop(palette: palette)
                .animation(Motion.glide, value: palette)
            HStack(spacing: 0) {
                if !model.isSidebarHidden {
                    Sidebar(keeper: list)
                        .padding(.init(top: 8, leading: 8, bottom: 8, trailing: 0))
                        .underLights(.shrinks)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                }
                VStack(spacing: 0) {
                    WindowBar()
                    if let problem = model.problem ?? model.coming {
                        ProblemBar(
                            text: problem, needsKey: model.needsKey, canStart: model.canStart, isStarting: model.isStarting, startProblem: model.startProblem,
                            isComing: model.problem == nil
                        )
                            .padding(.horizontal, 16).padding(.bottom, 8)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    } else if let words = model.fit.words(on: model.serverPlace) {
                        // It is reached, but one of the two is too old for the other.
                        ProblemBar(text: "\(words.what).", why: words.why)
                            .padding(.horizontal, 16).padding(.bottom, 8)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                    // The three places stay as they were left, so that going from one to another takes no time.
                    KeptPages(front: model.tab, among: Tab.allCases, ahead: Tab.allCases, beside: model.isSidebarHidden) { tab in
                        switch tab {
                        case .work: WorkPlace()
                        case .fen: FenPlace()
                        case .files: FilesPlace()
                        }
                    }
                    .transaction(value: model.isSidebarHidden) { if model.glidesAside { $0.animation = nil } }
                }
                .underLights(.moves)
            }
            .animation(Motion.fold, value: model.problem ?? model.coming)
            // The window is there behind the first pages, and only has to be lit after the last one. Were it to grow as well,
            // all of it would be laid out anew for each picture.
            .opacity(isArriving ? 0 : 1)
            .animation(Motion.glide.delay(isArriving ? 0 : 0.14), value: isArriving)
            .disabled(isArriving)
            .accessibilityHidden(isArriving)
            if let arrival = model.arrival {
                ArrivalView(arrival: arrival).transition(.asymmetric(insertion: .opacity, removal: .identity))
            }
            UpdateCard()
            Panels()
                .underLights(.moves)
            UpdateCurtain()
            LightsRow()
                .frame(maxHeight: .infinity, alignment: .top)
            // A folder of the other computer is chosen over whatever asked for it.
            ZStack {
                if let ask = model.folderAsk { FolderAskCard(ask: ask).transition(.opacity) }
            }
            .animation(Motion.quick, value: model.folderAsk == nil)
        }
        .overlayPreferenceValue(Spots.self) { spots in
            if let arrival = model.arrival { ArrivalCast(arrival: arrival, spots: spots) }
        }
        .showsPicker(model)
        .showsKinds(model)
        .overlay { HandStage() }
        .overlay { SkyTurn() }
        // A click that brings the window to the front does what it is on, a file as well as a button.
        .allowsWindowActivationEvents(true)
        .environment(\.theme, theme)
        .environment(\.pagePlace, model.place)
        .environment(\.stillSky, stillSky || model.isSkyStill)
        .foregroundStyle(theme.text)
        .font(.ui(13))
        .modifier(DrawnFrame(isOn: chrome == .drawn))
        .preferredColorScheme(theme.sky.scheme)
        .onChange(of: model.sky) { AppDelegate.shared?.wear(model.sky) }
        .animation(Motion.spring, value: model.isFullScreen)
        // Pinching the window together shows the whole Sky, as a map that is zoomed out of.
        .simultaneousGesture(MagnifyGesture().onEnded { pinch in
            if model.overlay == nil, pinch.magnification < 0.85 { model.overlay = .sky }
        })
    }
}

/// A line under the bar while the server can't be reached. What is shown below it is how things were.
struct ProblemBar: View {
    let text: String
    /// Trying again doesn't help: this Mac has to be let in anew.
    var needsKey = false
    /// Starfen is gone from this Mac, and the app may start it.
    var canStart = false
    var isStarting = false
    var startProblem: String?
    /// Nothing is wrong: Starfen is only on its way.
    var isComing = false
    /// Why, when the problem is something to do: then nothing else goes with it.
    var why: String?
    /// Whether what goes with the problem shows whole.
    @State private var isOpen = false
    @Environment(\.theme) private var theme
    private static let height: CGFloat = 34

    /// What goes with the problem: what it means for what is shown, or how a start went.
    private var more: String {
        if let why { return why }
        if isComing { return "What you see is how it was." }
        if needsKey { return "It was taken away, or wasn’t used for 30 days." }
        if isStarting { return "Starting it again…" }
        if let startProblem { return startProblem }
        return canStart ? "What you see is how it was." : "What you see is how it was. Starfen keeps trying."
    }

    private var hasButton: Bool { needsKey || (canStart && !isStarting) }

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Group { if isComing { ProgressView().controlSize(.small) } else { StatusDot(light: .ember) } }.transition(.opacity).frame(height: Self.height)
            Button {
                withAnimation(Motion.fold) { isOpen.toggle() }
            } label: {
                HStack(alignment: .top, spacing: 9) {
                    Text(text).font(.ui(12.5, .semibold)).lineLimit(1).turns(text).frame(height: Self.height).layoutPriority(1)
                    OpeningText(text: more, size: 12, isOpen: isOpen).padding(.vertical, 9.5)
                }
            }
            .buttonStyle(OpensStyle())
            Spacer(minLength: 0)
            Group {
                if needsKey {
                    Button("Join Again…") { AppDelegate.shared?.changeHome() }
                        .buttonStyle(.star(.plain, size: .small))
                } else if isStarting {
                    ProgressView().controlSize(.small)
                } else if canStart {
                    Button(startProblem == nil ? "Start It" : "Try Again") { AppDelegate.shared?.startServer() }
                        .buttonStyle(.star(.plain, size: .small))
                        .help("Run Starfen on this Mac from this app")
                }
            }
            .transition(.opacity)
            .frame(height: Self.height)
        }
        .padding(.leading, 14)
        .padding(.trailing, hasButton ? 5 : 14)
        .background(RoundedRectangle(cornerRadius: Self.height / 2, style: .continuous).fill(isComing ? theme.ink.opacity(0.08) : Brand.ember.opacity(0.16)))
        .animation(Motion.fold, value: text + more)
        .onChange(of: more) { isOpen = false }
    }
}

/// The corners and the rim that a real window gets from the system.
struct DrawnFrame: ViewModifier {
    let isOn: Bool
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        if isOn {
            let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
            content
                .clipShape(shape)
                .overlay(shape.strokeBorder(theme.ink.opacity(0.14), lineWidth: 1))
        } else {
            content
        }
    }
}

/// The bar at the top: where to go, how to search, and which computer this is.
struct WindowBar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        @Bindable var model = model
        ZStack {
            Segments(selection: $model.tab, options: [
                .init(value: Tab.fen, title: model.world.personal.name, icon: AnyView(Orb(emoji: model.world.personal.emoji, size: 18))),
                .init(value: Tab.work, title: "Work", badge: model.world.busy, light: .green),
                .init(value: Tab.files, title: "Files", light: .glacier),
            ])
            .fixedSize()
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { tabs = $0 }
            HStack(spacing: 8) {
                if model.isSidebarHidden {
                    // Without the list, its button stands where it stood on it: right after the three lights.
                    LightsRoom()
                    SidebarButton(floats: true)
                }
                Spacer(minLength: 8)
                ends(name: letters).frame(width: side, alignment: .trailing)
            }
        }
        .padding(.leading, model.isSidebarHidden ? 20 : 14)
        .padding(.trailing, 14)
        .frame(height: 54)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    @State private var width: CGFloat = 780
    @State private var tabs: CGFloat = 260
    /// The room at the right of the three places, which stay in the middle of what is beside the list.
    private var side: CGFloat { max(90, (width - 28 - tabs) / 2 - 12) }

    private static let nameFont = NSFont.systemFont(ofSize: 12.5, weight: .medium)
    /// How wide the search is with the gap after it, and the computer with its sign alone.
    private static let searchRoom: CGFloat = 40, signRoom: CGFloat = 60

    /// The room that the drop of an update takes, while there is one.
    private var dropRoom: CGFloat {
        let updates = model.updates
        return updates.update.drop(atWork: updates.atWork.count).map { UpdateDrop.room(for: $0.words) } ?? 0
    }

    /// How many letters of the computer's name there is room for: the right end gives them up before it reaches the
    /// middle. That is worked out, since trying three of them on for size makes all their glass three times.
    private var letters: Int {
        let name = model.world.machine.name
        // The buttons beside it, and its own light and edges.
        let map = columnsMap.map { $0 + 8 } ?? 0, room = side - Self.searchRoom - dropRoom - map - 40
        return [40, 14].first { (name.clipped($0) as NSString).size(withAttributes: [.font: Self.nameFont]).width <= room } ?? 0
    }

    /// How wide the small picture of all columns is. Nil where they all fit on the page, or where there is no room for it here.
    private var columnsMap: CGFloat? {
        guard model.tab == .work, model.workView == .beside, model.board.hasMore, !model.board.showsHistory else { return nil }
        // The computer keeps its place with its sign alone.
        let room = min(260, side - Self.searchRoom - dropRoom - Self.signRoom - 8)
        return room < 40 ? nil : room
    }

    /// The right end, with the computer's name in at most so many letters. It is never left out.
    private func ends(name: Int) -> some View {
        HStack(spacing: 8) {
            UpdateDrop()
            Button {
                model.overlay = .search
            } label: {
                CapsuleControl(square: true) { Image(systemName: "magnifyingglass").font(.system(size: 12.5, weight: .semibold)) }
            }
            .buttonStyle(PressStyle())
            .help("Search everything (⌘K)")
            .accessibilityLabel("Search")
            Button {
                model.settingsTab = .mac
                model.overlay = model.overlay == .machine ? nil : .machine
            } label: {
                CapsuleControl {
                    StatusDot(light: model.problem == nil ? .green : .ember)
                    if name > 0 {
                        Text(model.world.machine.name.clipped(name)).foregroundStyle(theme.text2)
                    } else {
                        Image(systemName: "laptopcomputer").font(.system(size: 12, weight: .semibold)).foregroundStyle(theme.text2)
                    }
                }
            }
            .buttonStyle(PressStyle())
            .help(model.problem ?? "\(model.world.machine.name), where Starfen runs, and how it is set (⌘,)")
        }
        .animation(.easeOut(duration: 0.2), value: name)
        .animation(Motion.spring, value: dropRoom > 0)
        .fixedSize()
        // It has its place beside them all the time, so that nothing is laid out anew when it comes.
        .overlay(alignment: .leading) {
            ZStack { if let room = columnsMap { ColumnsMap(room: room).transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .trailing))) } }
                .animation(Motion.quick, value: columnsMap == nil)
                .fixedSize()
                .alignmentGuide(.leading) { $0.width + 8 }
        }
    }
}

/// Hides the list, or shows it.
struct SidebarButton: View {
    /// Whether it stands on the sky by itself, as a piece of glass, or on the list.
    var floats = false
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var isOver = false

    var body: some View {
        Button {
            model.toggleSidebar()
        } label: {
            if floats {
                CapsuleControl(square: true) { Image(systemName: "sidebar.left").font(.system(size: 13, weight: .medium)) }
            } else {
                Image(systemName: "sidebar.left").font(.system(size: 13, weight: .medium)).foregroundStyle(theme.text2)
                    .frame(width: 30, height: 28)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(isOver ? theme.hovered : .clear))
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(PressStyle())
        .hovers($isOver)
        .help(model.isSidebarHidden ? "Show the list (⌃⌘S)" : "Hide the list (⌃⌘S)")
        .accessibilityLabel(model.isSidebarHidden ? "Show the list" : "Hide the list")
    }
}

/// The list at the left of the window: one sheet of glass over the sky, from the top of the window to its
/// bottom. It shows what the place in front has.
struct Sidebar: View {
    static let width: CGFloat = 232
    let keeper: PagesKeeper
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                LightsRoom()
                SidebarButton()
                Spacer(minLength: 0)
            }
            .padding(.leading, 12)
            .frame(height: 38)
            KeptPages(front: model.tab, among: Tab.allCases, way: 10, ahead: Tab.allCases, keeper: keeper) { tab in
                switch tab {
                case .fen: FenSidebar()
                case .work: WorkSidebar()
                case .files: FilesSidebar()
                }
            }
            .padding(.bottom, 8)
        }
        .frame(width: Self.width)
        .glass(.pane, radius: 20)
    }
}

/// One line of the list: something to go to.
struct SideRow<Mark: View>: View {
    var title: String
    var key: String?
    var isOn = false
    /// It goes there as it is pressed, as the Mac's own lists do. What opens a panel waits until it is let go of.
    var goesAtOnce = true
    /// What it has to tell beside its name, at the end of the row.
    var aside: AnyView?
    @ViewBuilder var mark: Mark
    var action: () -> Void
    @Environment(\.theme) private var theme
    @State private var isOver = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                HStack(spacing: 10) {
                    mark.frame(width: 20)
                    Text(title).font(.ui(13, isOn ? .semibold : .medium)).lineLimit(1)
                }
                .foregroundStyle(isOn ? theme.text : theme.text2)
                .turns(isOn)
                Spacer(minLength: 4)
                if let aside { aside.transition(.scale(scale: 0.7).combined(with: .opacity)) }
                if let key { Text(key).font(.round(11, .medium)).foregroundStyle(theme.text3) }
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .animation(Motion.quick, value: aside == nil)
            .background(Lozenge(isOn: isOn, isOver: isOver, radius: 11))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.98, onPress: goesAtOnce ? action : nil))
        .hovers($isOver)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

extension SideRow where Mark == AnyView {
    init(symbol: String, title: String, key: String? = nil, isOn: Bool = false, goesAtOnce: Bool = true, aside: AnyView? = nil, action: @escaping () -> Void) {
        let mark = AnyView(Image(systemName: symbol).font(.system(size: 13.5, weight: .medium)))
        self.init(title: title, key: key, isOn: isOn, goesAtOnce: goesAtOnce, aside: aside, mark: { mark }, action: action)
    }
}

/// What is chosen among its neighbors: a lighter piece of the same glass. What the pointer is over is a hint of it.
struct Lozenge: View {
    var isOn: Bool
    var isOver = false
    var radius: CGFloat = 11
    @Environment(\.theme) private var theme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if isOn {
            shape.fill(theme.chosen)
                .overlay(shape.strokeBorder(theme.rim, lineWidth: 1).opacity(theme.sky == .night ? 0.7 : 1))
                .shadow(color: theme.shadow.opacity(theme.sky == .night ? 0.35 : 0.75), radius: 5, y: 2)
        } else {
            shape.fill(isOver ? theme.hovered : .clear)
        }
    }
}

/// A few words over a group in the list.
struct SideHead: View {
    let title: String
    /// Its color, when what is under it is more than one group of many.
    let light: Light?
    @Environment(\.theme) private var theme

    init(_ title: String, light: Light? = nil) {
        self.title = title
        self.light = light
    }

    var body: some View {
        Text(title).font(.ui(11.5, .semibold)).foregroundStyle(light.map(theme.text) ?? theme.text3).lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.top, 14)
            .padding(.bottom, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A small line in the list that leads to more: what came before, right under it, or what is somewhere else.
struct SideMore: View {
    let title: String
    /// Whether what it leads to is open under it.
    var isOpen = false
    let action: () -> Void
    @Environment(\.theme) private var theme
    @State private var isOver = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title).font(.ui(12)).lineLimit(1).turns(title)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.system(size: 8.5, weight: .bold))
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
            }
            .foregroundStyle(isOver ? theme.text2 : theme.text3)
            .padding(.leading, 10)
            .padding(.trailing, 12)
            .frame(height: 28)
            .background(Lozenge(isOn: false, isOver: isOver, radius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.98))
        .hovers($isOver)
        .animation(Motion.quick, value: isOpen)
    }
}
