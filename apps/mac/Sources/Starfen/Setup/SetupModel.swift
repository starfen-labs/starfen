import AppKit
import StarfenKit

/// The first question the app asks: where Starfen is. This Mac runs it, or it joins one that runs already.
@Observable final class SetupModel {
    @ObservationIgnored private let _$observationRegistrar = Registrar()
    enum Step: Equatable {
        case choosing
        /// What was chosen before is started or reached, and there is nothing to ask. A name if it is on another computer.
        case coming(name: String?)
        /// This Mac's own Starfen is being opened, or started.
        case starting
        /// The code is on its way to the other computer.
        case asking
        /// The other computer shows this number too. Its owner allows this Mac there.
        case checking(number: String)
    }

    var step: Step = .choosing
    /// A Starfen has its socket on this Mac, so one seems to run here already.
    var runsHere = false
    /// A `starfen` to start was found on this Mac.
    var hasServer = true
    var problemHere: String?
    var problemElsewhere: String?
    var address = ""
    var code = ""
    var sky: Sky

    private(set) var launch: Launch
    private let kept: Kept
    private let done: (Session, Home) -> Void
    private var task: Task<Void, Never>?

    /// `done` gets the session to show.
    init(launch: Launch, done: @escaping (Session, Home) -> Void) {
        self.launch = launch
        kept = launch.kept
        sky = launch.sky
        self.done = done
        look()
    }

    var isBusy: Bool { step != .choosing }

    /// What can be told without asking anybody: whether a socket is there, and whether there is a server to start.
    func look() {
        runsHere = FileManager.default.fileExists(atPath: Setup.socket(home: launch.homeFolder))
        hasServer = launch.serverBinary != nil
    }

    /// Whether what was typed is enough to ask with.
    var canJoin: Bool {
        Setup.address(address) != nil && Setup.code(code.isEmpty ? address : code) != nil
    }

    /// A link that the other computer shows has both in it: the address, and the code.
    func addressChanged() {
        guard address.contains("#pair="), let found = Setup.code(address), let whole = Setup.address(address) else { return }
        code = found
        address = whole
    }

    func startHere() {
        guard !isBusy else { return }
        step = .starting
        problemHere = nil
        let launch = launch
        task = Task {
            do {
                let session = try await Connector.here(launch)
                finish(session, .here)
            } catch {
                problemHere = SetupProblem.from(error).words
                step = .choosing
                look()
            }
        }
    }

    /// The user shows where the server is, when it wasn't found.
    func findServer() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.message = "Choose the starfen program that this Mac is to run."
        panel.prompt = "Use it"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        launch.server = url.path
        // Kept, so that the next launch finds it too.
        try? kept.keepServer(url.path)
        look()
        if hasServer { startHere() }
    }

    func join() {
        guard !isBusy, canJoin else { return }
        step = .asking
        problemElsewhere = nil
        let launch = launch, address = address, code = code.isEmpty ? address : code
        task = Task {
            do {
                let claim = try await Connector.claim(address: address, code: code, kept: launch.kept)
                step = .checking(number: claim.check)
                let session = try await Connector.wait(for: claim, launch)
                finish(session, session.home)
            } catch is CancellationError {
                step = .choosing
            } catch {
                problemElsewhere = SetupProblem.from(error).words
                step = .choosing
            }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        step = .choosing
    }

    private func finish(_ session: Session, _ home: Home) {
        // What was chosen is kept, so the app opens there the next time.
        try? kept.keep(home)
        done(session, home)
    }
}
