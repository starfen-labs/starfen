import AppKit
#if DEMO
import StarfenDemo
#endif
import StarfenKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// The one delegate, for the few places that need to bring a window forward.
    static var shared: AppDelegate?

    private(set) var model: AppModel?
    private var source: Source?
    private(set) var mainWindow: NSWindow?
    /// Whether nothing in the window has the keys.
    static var nobodyTypes: Bool { (NSApp.delegate as? AppDelegate)?.mainWindow.map { $0.firstResponder === $0 } ?? false }
    /// Whether something is written in the box that has the keys.
    static var hasWords: Bool { !(((NSApp.delegate as? AppDelegate)?.mainWindow?.firstResponder as? NSText)?.string.isEmpty ?? true) }
    private(set) var island: IslandHost?
    private var lights: LightsKeeper?
    private(set) var edges: Edges?
    private var listener: Listener?
    /// The question where Starfen is, as long as it is asked.
    private var setup: SetupModel?
    /// What was chosen, and the server if this app started it.
    private(set) var home: Home?
    private var server: ServerProcess?
    /// The user chose that this Mac runs Starfen, so the app may start it again when it is gone.
    private var keeps = false
    /// Watches whether the Mac itself is light or dark, for the sky that follows it.
    private var lookWatch: NSKeyValueObservation?
    private var easeWatch: NSObjectProtocol?
    private var revival = Revival()
    private var starting: Task<Void, Never>?
    /// The model that the window shows.
    private weak var shown: AppModel?
    private var takesSelfie = false
    /// Whether how things are is kept for the next launch, and when it was last.
    private var keepsPast = false
    private var keptPastAt = Date.distantPast
    /// The user said already that quitting is meant.
    private var asked = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.shared = self
        let launch = Launch.current
        Marks.reached("launched")
        // What is printed for a script to read is there line by line, also when it goes to a file.
        if launch.probe != nil || launch.join != nil { setlinebuf(stdout) }
        #if DEMO
        if let folder = launch.shots {
            NSApp.setActivationPolicy(.accessory)
            Task {
                await Shots.takeAll(into: folder, launch: launch)
                NSApp.terminate(nil)
            }
            return
        }
        #endif
        // A run for a script never comes to the front, or it would get what somebody types on this Mac meanwhile.
        NSApp.setActivationPolicy(launch.selfie == nil && launch.probe == nil && launch.join == nil ? .regular : .prohibited)
        MainMenu.shared.install()
        Memory.watch()
        // A picture of the app shows it as it is while somebody is there.
        if launch.selfie == nil { Stillness.shared.start() }
        #if DEMO
        if launch.demo { return beginMadeUp() }
        #endif
        if let server = launch.client {
            // A server that was named on the command line is taken as it is, and nothing is kept.
            let folder = launch.socket.map { URL(fileURLWithPath: $0).deletingLastPathComponent() }
            begin(Session(home: .here, client: server.client, isLocal: server.isLocal, folder: folder, address: launch.browserAddress), home: .here)
        } else if let join = launch.join {
            self.join(join)
        } else if launch.serve || (!launch.setup && launch.kept.home != nil) {
            open(launch.serve ? .here : launch.kept.home ?? .here)
            // For trying it: what was chosen is opened, and then the user chooses again.
            if launch.press == "again" { press("again", after: 5) }
        } else {
            showSetup()
            if let press = launch.press { self.press(press) }
        }
    }

    /// Presses what the user would in the first window, so that this way through the app can be tried.
    private func press(_ words: String, after seconds: Double = 1) {
        let parts = words.split(separator: "|").map(String.init)
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            switch parts.first {
            case "again": changeHome(asks: false)
            case "here": setup?.startHere()
            case "join" where parts.count == 3:
                setup?.address = parts[1]
                setup?.code = parts[2]
                setup?.join()
            default: break
            }
        }
    }

    /// Opens what was chosen before. How things were then is shown at once, as if the app had never been away, and Starfen is
    /// started or reached behind that. Where nothing is known of it, the window has its sky until there is something to show.
    private func open(_ home: Home) {
        let launch = Launch.current, showsWindow = launch.probe == nil || launch.selfie != nil
        Task {
            let gate = Gate(isOpen: home != .here)
            if showsWindow, let past = await Recalled.past, past.isWhole, past.whose == Setup.whose(home, folder: launch.homeFolder),
               let ahead = try? Connector.ahead(home, launch, behind: gate) {
                Marks.reached("the last time was read")
                await begin(ahead, home: home, recalling: past)
                keepsPast = true
                return await follow(ahead, gate)
            }
            if showsWindow { showSetup(step: .coming(name: home.name)) }
            do {
                let session = try await Connector.open(home, launch: launch)
                begin(session, home: home)
                keepsPast = true
            } catch {
                let words = SetupProblem.from(error).words
                if launch.probe != nil {
                    print("no Starfen: \(words)")
                    NSApp.terminate(nil)
                    return
                }
                setup?.step = .choosing
                if home == .here { setup?.problemHere = words } else { setup?.problemElsewhere = words }
                setup?.look()
            }
        }
    }

    /// Starts or reaches the Starfen of a window that is there already. If it can't be had, the window says so.
    private func follow(_ ahead: Session, _ gate: Gate) async {
        guard let model, let source = source as? LiveSource else { return gate.open() }
        let launch = Launch.current
        // Most times it is there before anybody could read this.
        let words = Task {
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled, !source.hasLooked, model.problem == nil { model.coming = ahead.name.map { "Reaching \($0)…" } ?? "Starting Starfen…" }
        }
        var session = ahead
        if ahead.home == .here {
            do {
                session = try await Connector.started(launch)
                server = session.server
                model.runsItself = session.server != nil
                source.address = session.address
            } catch {
                model.startProblem = SetupProblem.from(error).words
                model.canStart = true
                words.cancel()
                model.coming = nil
                return gate.open()
            }
        }
        gate.open()
        // Where everything was cleared meanwhile, the two begin anew.
        guard await Connector.looked(session, launch).isNew else { return }
        model.isUnmet = true
        if !launch.kept.isLater { model.arrive() }
    }

    /// Keeps how things are, for the window to begin with the next time: when the user goes to another app, and when they quit.
    private func keepPast(atOnce: Bool) {
        guard keepsPast, let home, let source = source as? LiveSource, atOnce || Date().timeIntervalSince(keptPastAt) > 60,
              let whose = Setup.whose(home, folder: Launch.current.homeFolder), let past = source.recollection(of: whose) else { return }
        keptPastAt = Date()
        let kept = Launch.current.kept
        if atOnce { try? kept.keep(past: past) } else { Task.detached(priority: .utility) { try? kept.keep(past: past) } }
    }

    /// Without a window: asks a Starfen on another computer to let this Mac in, and says how it went.
    private func join(_ words: String) {
        let launch = Launch.current
        let parts = words.split(separator: "|", maxSplits: 1).map(String.init)
        Task {
            do {
                let claim = try await Connector.claim(address: parts.first ?? "", code: parts.count > 1 ? parts[1] : words, kept: launch.kept)
                print("check: \(claim.check)")
                let session = try await Connector.wait(for: claim, launch)
                print("joined: \(session.name ?? "this Mac") at \(session.address)")
                begin(session, home: session.home)
            } catch {
                print("not joined: \(SetupProblem.from(error).words)")
                NSApp.terminate(nil)
            }
        }
    }

    /// The question where Starfen is, in the window the app will have.
    private func showSetup(step: SetupModel.Step = .choosing) {
        let launch = Launch.current
        let setup = SetupModel(launch: launch) { [weak self] session, home in
            self?.begin(session, home: home)
            self?.keepsPast = true
        }
        setup.step = step
        // It has the sky already that the window is going to have.
        if !launch.skyWasAsked { setup.sky = launch.kept.appearance.isNight(macIsDark: Self.macIsDark) ? .night : .day }
        self.setup = setup
        let window = mainWindow ?? makeWindow()
        mainWindow = window
        wear(setup.sky)
        let content = NSHostingView(rootView: SetupView().environment(setup).ignoresSafeArea())
        content.sizingOptions = []
        window.contentView = content
        bringForward(window)
        Marks.reached("the first window")
        // With steps to take, the picture is of where they lead, and they begin once a Starfen is shown.
        if let folder = launch.selfie, launch.probe == nil { takeSelfie(into: folder, after: launch.after) }
    }

    /// Shows a Starfen as it was when the app was last open.
    private func begin(_ session: Session, home: Home, recalling past: Recollection) async {
        let (model, source) = made(of: session)
        await source.recall(past, on: model)
        Marks.reached("it is as it was")
        source.start(on: model)
        show(model, source, home: home)
    }

    /// Shows the Starfen of a session.
    private func begin(_ session: Session, home: Home) {
        let (model, source) = made(of: session)
        source.start(on: model)
        model.isUnmet = session.isNew
        if session.isNew, !Launch.current.kept.isLater { model.arrive() }
        show(model, source, home: home)
    }

    #if DEMO
    /// Shows the made-up day, which is nobody's Starfen.
    private func beginMadeUp() {
        let launch = Launch.current
        guard let demo = try? DemoWorld.load() else {
            let alert = NSAlert()
            alert.messageText = "Starfen can’t find its demo."
            alert.informativeText = "The scenarios that the demo is made of are missing from the app."
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        let model = Demo.model(demo, sky: launch.sky)
        model.isMadeUp = true
        if launch.arrives {
            (model.world.personal.emoji, model.world.personal.name, model.world.personal.thinking) = ("", "Starfen", demo.noThinking)
            // Whoever is new has no computer for it yet either.
            model.world.computer = nil
            model.arrive()
        }
        let source = DemoSource(demo: demo)
        model.source = source
        source.start(on: model)
        if launch.arrives { model.perform(.lookAround) }
        show(model, source, home: nil)
    }
    #endif

    /// The model and the source of a session, before anything is asked for or shown.
    private func made(of session: Session) -> (AppModel, LiveSource) {
        let kept = Launch.current.kept
        let model = AppModel(world: LiveSource.emptyWorld(named: session.isLocal ? nil : session.name, isHere: session.isLocal), sky: Launch.current.sky)
        let source = LiveSource(client: session.client, isLocal: session.isLocal)
        source.machineName = session.name
        source.starfenHome = session.folder
        source.address = session.address
        if case .elsewhere = session.home { source.hasKey = true }
        source.whenAway = { [weak self] in self?.serverWentAway() }
        model.isHere = session.isLocal
        model.runsItself = session.server != nil
        model.serverName = session.name
        model.source = source
        model.keepsLater = { try? kept.keepLater($0) }
        server = session.server
        keeps = session.keeps
        return (model, source)
    }

    /// Puts a model into the window. What there is of Starfen around the window comes after its first picture.
    private func show(_ model: AppModel, _ source: Source, home: Home?) {
        let launch = Launch.current
        setup = nil
        self.home = home
        self.source = source
        self.model = model
        followLook(of: model)
        MarkLink.look = { [weak model] in model?.look(linked: $0, place: $1) }
        model.isResting = !NSApp.isActive && !launch.lively
        #if DEMO
        // For trying the pages about updates. What it says is made up, and it changes nothing.
        if launch.newVersion, let demo = try? DemoWorld.load() { model.updates.takes(UpdateRehearsal(release: demo.release)) }
        #endif
        if let tab = launch.tab.flatMap(Tab.init(rawValue:)) { model.tab = tab }
        if let view = launch.view {
            if let fen = FenView(rawValue: view) { model.fenView = fen }
            if let work = WorkView(rawValue: view) { model.board.turn(to: work) }
            if let part = WorkTab(rawValue: view) { model.workTab = part }
            if view == "terminal" { model.showsTerminal = true }
        }
        // Whoever opens the app can say something at once.
        if model.tab == .fen, model.fenView == .today, model.arrival == nil { model.focus = AppModel.fenBox }
        #if DEMO
        if let steps = launch.probe, launch.selfie == nil {
            Task {
                await Probe.run(steps, model: model)
                NSApp.terminate(nil)
            }
            return
        }
        #endif

        lights = LightsKeeper(model: model)
        showMain()
        CATransaction.flush()
        Marks.reached("the first picture")
        Task { surround(model) }
    }

    /// Puts Starfen around its window: the Island, the menu bar, the keys. And in a run that is a try, what was asked for.
    private func surround(_ model: AppModel) {
        let launch = Launch.current
        let island = IslandHost(model: model)
        island.show()
        self.island = island
        let edges = Edges(model: model, tells: launch.selfie == nil)
        if !model.isMadeUp {
            // What the Mac does for Starfen is as the system and the user have it, not as a made-up day says.
            model.world.machine.startsAtLogin = edges.habits.startsAtLogin
            model.world.machine.staysAwake = edges.habits.staysAwake
        }
        edges.start()
        self.edges = edges
        // Whoever opens the slider for the first time shouldn't have to wait for its pictures.
        Task {
            try? await Task.sleep(for: .seconds(2))
            FlightPainter.warmUp()
        }
        if launch.selfie == nil {
            NSApp.activate()
            // ⌥Space from anywhere: a tap asks in writing, holding it talks. The menu has the key as well.
            let listener = Listener(model: model)
            listener.onTap = { AskPanelHost.shared.toggle(model: model) }
            HotKey.shared.onPress = { listener.pressed() }
            HotKey.shared.onRelease = { listener.released() }
            HotKey.shared.register()
            self.listener = listener
        }
        if let overlay = launch.overlay.flatMap(Overlay.init(rawValue:)) {
            // Once the server has answered, so that what lies over the window has something to show.
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                model.overlay = overlay
            }
        }
        if let pick = launch.pick {
            // The work comes with the first looks at the server.
            Task {
                for _ in 0..<60 {
                    if let work = model.world.works.first(where: { $0.title.localizedCaseInsensitiveContains(pick) }) {
                        model.open(work.id)
                        break
                    }
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
        }
        #if DEMO
        if let folder = launch.selfie, let steps = launch.probe {
            // Steps and a picture: they are taken in the window, and the picture shows where they led.
            return takeSelfie(into: folder, after: launch.after) { await Probe.run(steps, model: model, shown: true) }
        }
        #endif
        if let folder = launch.selfie { takeSelfie(into: folder, after: launch.after) }
    }

    /// A picture of the app's own windows after a while, and then the app quits.
    private func takeSelfie(into folder: String, after seconds: Double, first steps: (() async -> Void)? = nil) {
        guard !takesSelfie else { return }
        takesSelfie = true
        // On whatever space is shown, so that nothing is left unpainted, and under everything, the desktop's picture too:
        // whoever is at the Mac sees nothing of it.
        mainWindow?.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        mainWindow?.level = Shots.under
        mainWindow?.ignoresMouseEvents = Launch.current.over
        mainWindow?.orderFrontRegardless()
        if let film = Launch.current.film?.split(separator: "|"), film.count == 2, let rate = Double(film[1]), let window = mainWindow {
            Shots.film(window: UInt32(window.windowNumber), into: String(film[0]), seconds: seconds, every: 1 / max(1, rate))
        }
        Task {
            await steps?()
            try? await Task.sleep(for: .seconds(seconds))
            Shots.selfie(into: folder)
            NSApp.terminate(nil)
        }
    }

    /// A window that may be larger than the screen, for a picture of more than fits on it.
    private final class Tall: NSWindow {
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    }

    private func makeWindow() -> NSWindow {
        let asked = Launch.current.size
        let window = (asked == nil ? NSWindow.self : Tall.self).init(
            contentRect: NSRect(x: 0, y: 0, width: 1010, height: 700),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = "Starfen"
        window.isReleasedWhenClosed = false
        window.delegate = self
        // Narrower than the design, names and paths are cut short. Lower than this, the Machine panel's foot would be cut.
        window.contentMinSize = NSSize(width: 1010, height: 664)
        // An empty toolbar makes the bar as tall as the design's, and centers the three lights in it.
        let toolbar = NSToolbar(identifier: "main")
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        // A run that only takes its own picture is under everything from the start, and takes nobody's place in front.
        if Launch.current.selfie != nil { window.level = Shots.under }
        if let asked {
            // A size that was asked for is for this once, and isn't kept as the user's own.
            window.setContentSize(asked)
            if let screen = NSScreen.main { window.setFrameTopLeftPoint(NSPoint(x: screen.visibleFrame.minX + 20, y: screen.visibleFrame.maxY - 10)) }
            return window
        }
        // Where the user left the window is kept. A run with a folder of its own, for a try, keeps nothing of theirs.
        var wasKept = false
        if Launch.current.state == nil {
            wasKept = window.setFrameUsingName("StarfenMain")
            window.setFrameAutosaveName("StarfenMain")
        }
        if window.frame.width < 1010 || window.frame.height < 664 { window.setContentSize(NSSize(width: 1010, height: 700)) }
        // A window that was never placed begins in the middle. One that was stays where it was left.
        if !wasKept { window.center() }
        return window
    }

    /// Brings the app before whatever app is in front. Opening it anew does that, while `activate()` is no more than a wish then.
    func comeToFront() {
        guard Launch.current.probe == nil else { return print("comes to the front") }
        showMain()
        let bundle = Bundle.main.bundleURL, configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        if bundle.pathExtension == "app" { NSWorkspace.shared.openApplication(at: bundle, configuration: configuration) }
    }

    /// Brings the window forward, and makes it if it was closed.
    func showMain() {
        // A run that only takes steps has no window, and puts none before the user.
        if Launch.current.probe != nil, Launch.current.selfie == nil { return }
        guard let model else {
            // Nothing was chosen yet: the question is what there is to show.
            if setup != nil, let mainWindow { bringForward(mainWindow) }
            return
        }
        let window = mainWindow ?? makeWindow()
        mainWindow = window
        if shown !== model {
            // What is shown never asks for more room than the window has: a panel that is taller is cut, and nothing is moved.
            let root = RootView().environment(model).ignoresSafeArea()
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
            let content = NSHostingView(rootView: root)
            // The window keeps the size the user gave it, whatever lies over it would like to have.
            content.sizingOptions = []
            // The first question gives way softly. The sky behind both is the same.
            if window.isVisible {
                let fade = CATransition()
                fade.duration = 0.4
                fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                fade.fillMode = .backwards
                window.contentView?.superview?.layer?.add(fade, forKey: kCATransition)
            }
            window.contentView = content
            shown = model
        }
        wear(model.sky)
        let isFullScreen = window.styleMask.contains(.fullScreen)
        if model.isFullScreen != isFullScreen { model.isFullScreen = isFullScreen }
        lights?.keep(window, fills: isFullScreen)
        island?.letGoOfKeys()
        bringForward(window)
    }

    /// Puts the window in front, and gives it the keys. A run that takes pictures leaves them with whoever types on this Mac.
    private func bringForward(_ window: NSWindow) {
        guard Launch.current.selfie == nil else { return window.orderFront(nil) }
        // Each command of the menu comes by here, and most of the time the window is in front already.
        if !window.isKeyWindow || !window.isVisible { window.makeKeyAndOrderFront(nil) }
        if !NSApp.isActive { NSApp.activate() }
    }

    /// Gives the model the look that the user set, and keeps it told of what the Mac itself is set to:
    /// light or dark, less glass, less motion.
    private func followLook(of model: AppModel) {
        let launch = Launch.current
        readMac(into: model)
        // A made-up day keeps nothing where the user's own Starfen keeps its things.
        if !launch.demo || launch.state != nil {
            let kept = launch.kept
            var look = kept.appearance
            // A sky that was asked for at launch is worn, and the user's own choice stays as it was kept.
            if launch.skyWasAsked {
                look.mode = launch.sky == .night ? .night : .day
            } else {
                model.keepsAppearance = { try? kept.keep($0) }
            }
            model.appearance = look
            if let files = kept.filesLook(FileDesk.Look.self) { model.desk.look = files }
            model.desk.keeps = { try? kept.keep(filesLook: $0) }
            if let desk = kept.desk { model.board.wear(desk) }
            model.board.keeps = { try? kept.keep($0) }
        }
        lookWatch = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            Task { @MainActor in
                guard let self, let model = self.model else { return }
                self.readMac(into: model)
            }
        }
        if let easeWatch { NSWorkspace.shared.notificationCenter.removeObserver(easeWatch) }
        easeWatch = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, let model = self.model else { return }
                self.readMac(into: model)
            }
        }
    }

    private static var macIsDark: Bool { NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) != .aqua }

    private func readMac(into model: AppModel) {
        let isDark = Self.macIsDark
        if model.macIsDark != isDark { model.macIsDark = isDark }
        let workspace = NSWorkspace.shared
        if model.reducesTransparency != workspace.accessibilityDisplayShouldReduceTransparency {
            model.reducesTransparency = workspace.accessibilityDisplayShouldReduceTransparency
        }
        if model.reducesMotion != workspace.accessibilityDisplayShouldReduceMotion {
            model.reducesMotion = workspace.accessibilityDisplayShouldReduceMotion
        }
    }

    /// The window wears the sky. What the system draws on it, such as its bar in full screen, is dark at night too,
    /// whatever the Mac itself is set to.
    func wear(_ sky: Sky) {
        // Everything in the window is looked through for each of these, also if it is the same.
        guard let mainWindow, mainWindow.appearance?.name != sky.appearance else { return }
        mainWindow.appearance = NSAppearance(named: sky.appearance)
        mainWindow.backgroundColor = NSColor(Theme(sky: sky).windowBackground)
    }

    // MARK: Where Starfen runs

    /// Forgets where Starfen is, and starts the app again, so that it asks.
    func changeHome(asks: Bool = true) {
        if asks {
            let alert = NSAlert()
            alert.messageText = "Choose again where Starfen runs?"
            if server != nil {
                alert.informativeText = "This Mac runs Starfen. It stops, and so does the work of its agents, until you choose it again."
            } else if case .elsewhere(_, _, let name) = Launch.current.kept.home {
                // The key is kept nowhere else, so choosing again gives it up.
                alert.informativeText = "This Mac gives up its key for \(name), and needs a new code to join it again. Nothing on \(name) changes."
            } else {
                alert.informativeText = "The app closes what it shows now, and asks again. Starfen goes on running, and nothing is deleted."
            }
            alert.addButton(withTitle: "Choose Again")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        let launch = Launch.current
        try? launch.kept.keep(nil)
        try? launch.kept.keep(past: nil)
        (asked, keepsPast) = (true, false)
        server?.stop()
        server = nil
        // The same app again, from the start. A build without a bundle just quits, and asks the next time.
        let bundle = Bundle.main.bundleURL
        guard bundle.pathExtension == "app" else { return NSApp.terminate(nil) }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.arguments = launch.again
        Task {
            _ = try? await NSWorkspace.shared.openApplication(at: bundle, configuration: configuration)
            NSApp.terminate(nil)
        }
    }

    /// Starfen doesn't answer on this Mac. A server of this app's own that stopped by itself is started again,
    /// a few times at most. One that somebody else ran is the user's to start.
    private func serverWentAway() {
        guard keeps, starting == nil, let model else { return }
        guard let server else {
            model.canStart = true
            return
        }
        // It still runs, and only doesn't answer: that may pass.
        guard !server.isRunning else { return }
        server.stop()
        self.server = nil
        model.runsItself = false
        if revival.mayStart(at: Date()) {
            startServer()
        } else {
            model.startProblem = "It stopped \(revival.most) times in a few minutes."
            model.canStart = true
        }
    }

    /// Runs Starfen on this Mac from this app, as when it was chosen. What the window shows finds it by itself.
    func startServer() {
        guard keeps, starting == nil, let model else { return }
        model.isStarting = true
        model.startProblem = nil
        starting = Task {
            defer {
                starting = nil
                model.isStarting = false
            }
            do {
                let session = try await Connector.here(Launch.current)
                server = session.server
                model.runsItself = session.server != nil
                (source as? LiveSource)?.address = session.address
                model.canStart = false
            } catch {
                model.startProblem = SetupProblem.from(error).words
                model.canStart = true
            }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // A Starfen that this app runs stops with it. Whoever quits while agents work is told so.
        let launch = Launch.current
        guard server != nil, !asked, launch.probe == nil, launch.selfie == nil, let count = model?.world.runHere.count, count > 0 else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = count == 1 ? "An agent is still working." : "\(count) agents are still working."
        alert.informativeText = "This Mac runs Starfen, so quitting stops them. What they did so far is kept."
        alert.addButton(withTitle: "Keep Running")
        alert.addButton(withTitle: "Quit Anyway")
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        keepPast(atOnce: true)
        // Every server that this app started stops with it, also one that was only just starting.
        // It puts its agents away first, and gets a while for that before it is made to stop.
        ServerProcess.stopAll(patience: 8, forGood: true)
        // What was brought from another computer to look at doesn't stay behind.
        Fetched.shared.clear()
        Inlays.shared.clear()
        #if DEMO
        Demo.clear()
        #endif
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // While the user is in another app, what moves all the time in the window waits. The Island goes on.
    func applicationDidBecomeActive(_ notification: Notification) {
        model?.isResting = false
        // Whoever comes back may have signed in to an agent meanwhile, or brought a new one.
        if let page = model?.arrival?.page, page == .agents || page == .sources { model?.perform(.lookAround) }
    }

    func applicationDidResignActive(_ notification: Notification) {
        model?.isResting = !Launch.current.lively
        keepPast(atOnce: false)
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        edges?.dock.menu()
    }

    /// Files dropped on the Dock icon go along with a sentence, as files dropped on the Island do.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let model else { return }
        let files = urls.filter(\.isFileURL)
        guard !files.isEmpty else { return }
        AskPanelHost.shared.show(model: model, files: files)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMain()
        return true
    }
}

extension AppDelegate: NSWindowDelegate {
    func windowDidBecomeKey(_ notification: Notification) { island?.letGoOfKeys() }

    /// In full screen the system keeps a toolbar in sight: a strip of its own over the bar that the window draws.
    /// Here it goes away with the menu bar, and comes back with it when the pointer reaches the top.
    func window(_ window: NSWindow, willUseFullScreenPresentationOptions proposedOptions: NSApplication.PresentationOptions = []) -> NSApplication.PresentationOptions {
        proposedOptions.union([.fullScreen, .autoHideMenuBar, .autoHideToolbar])
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === mainWindow else { return }
        model?.isSeen = window.occlusionState.contains(.visible) || Launch.current.lively
    }

    // The three lights go away with the bar, so what stood beside them moves to the edge.
    func windowWillEnterFullScreen(_ notification: Notification) {
        if (notification.object as? NSWindow) === mainWindow { model?.isFullScreen = true }
    }

    /// Only now is the system's bar where it stays, and can be put away for the lights that the window draws.
    func windowDidEnterFullScreen(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === mainWindow { lights?.keep(window, fills: true) }
    }

    func windowWillExitFullScreen(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === mainWindow else { return }
        lights?.keep(window, fills: false)
        model?.isFullScreen = false
    }
}
