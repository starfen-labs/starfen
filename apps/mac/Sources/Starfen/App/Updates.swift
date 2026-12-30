import AppKit
import StarfenKit

/// Where new versions come from, and how one gets here and in. There is none yet, so the app only tells its version.
protocol UpdateSource {
    /// The newest version, or nil if that is the one that runs.
    func newest(than current: String) async throws -> Release?
    /// Fetches it, and tells how much of it is here, from 0 to 1.
    func fetch(_ release: Release, told: @escaping (Double) -> Void) async throws
    /// Puts it in. A real one ends with the app running anew.
    func putIn(_ release: Release) async throws
}

#if DEMO
/// For trying the pages: a new version is said to be out, and takes its time. Nothing is fetched, and nothing is put in.
struct UpdateRehearsal: UpdateSource {
    let release: Release

    func newest(than current: String) async throws -> Release? {
        try await Task.sleep(for: .milliseconds(900))
        return current == release.version ? nil : release
    }

    func fetch(_ release: Release, told: @escaping (Double) -> Void) async throws {
        for step in 1...40 {
            try await Task.sleep(for: .milliseconds(90))
            told(Double(step) / 40)
        }
    }

    func putIn(_ release: Release) async throws {
        try await Task.sleep(for: .milliseconds(2400))
    }
}
#endif

/// One whose work stops when Starfen does: what it is at, and who it is.
struct AtWork: Identifiable, Equatable {
    let id: String
    let title: String
    let who: String
}

/// The update of the app itself: what is known of a new version, and what the user does about it.
@Observable final class Updates {
    @ObservationIgnored private let _$observationRegistrar = Registrar()
    @ObservationIgnored weak var model: AppModel?
    private(set) var update = Update(current: SettingsView.version)
    /// Whether the card under the drop is open.
    var isOpen = false
    @ObservationIgnored private var source: (any UpdateSource)?
    @ObservationIgnored private var fetching: Task<Void, Never>?
    @ObservationIgnored private var putting: Task<Void, Never>?
    @ObservationIgnored private var watching: Task<Void, Never>?

    /// Whose work a restart stops: the agents that run here, and the Personal Agent while it is at something.
    var atWork: [AtWork] {
        guard let model, model.isHere else { return [] }
        var all = model.world.runHere.map { AtWork(id: $0.id, title: $0.title, who: model.agentName(for: $0)) }
        if model.isTalking { all.insert(AtWork(id: AppModel.talk, title: model.world.personal.name, who: "Personal Agent"), at: 0) }
        return all
    }

    private var now: Date { model?.clock.now ?? Date() }

    /// Asks there from now on, and at once.
    func takes(_ source: any UpdateSource) {
        self.source = source
        update.canLook = true
        look()
    }

    /// For a picture: how it stands, with nothing going on behind it.
    func wears(_ update: Update, isOpen: Bool = false) {
        (self.update, self.isOpen) = (update, isOpen)
    }

    func does(_ act: Update.Act) {
        switch act {
        case .look: return look()
        case .load: update.loads()
        case .cancel: update.cancels()
        case .hide: isOpen = false
        case .restart: update.restarts(atWork: atWork.count)
        case .restartNow: update.restartsNow()
        case .seen:
            update.sees()
            isOpen = false
        case .whatsNew:
            // The card is in the window, behind whatever lies over it.
            update.tellsAgain()
            model?.overlay = nil
            isOpen = true
        case .changes: if let page = update.release?.changes { NSWorkspace.shared.open(page) }
        case .site: if let page = update.release?.site { NSWorkspace.shared.open(page) }
        }
        runs()
    }

    func sets(automatic: Bool) {
        update.sets(automatic: automatic, atWork: atWork.count)
        runs()
    }

    private func look() {
        guard let source, update.stage == .none else { return }
        update.looks()
        let current = update.current
        Task { [weak self] in
            do {
                let newest = try await source.newest(than: current)
                if let self { update.found(newest, at: now) }
            } catch {
                self?.update.gotNothing()
            }
            self?.runs()
        }
    }

    /// Sees to what the stage asks for: fetching it, waiting for the agents, putting it in.
    private func runs() {
        if case .loading = update.stage {
            if fetching == nil { fetching = fetches() }
        } else {
            fetching?.cancel()
            fetching = nil
        }
        if update.stage == .waits {
            if watching == nil { watching = watches() }
        } else {
            watching?.cancel()
            watching = nil
        }
        if update.stage == .restarting, putting == nil { putting = puts() }
        if update.stage == .none { isOpen = false }
    }

    private func fetches() -> Task<Void, Never>? {
        guard let source, let release = update.release else { return nil }
        return Task { [weak self] in
            var came = true
            do { try await source.fetch(release) { self?.update.loaded($0) } } catch { came = false }
            guard let self, !Task.isCancelled else { return }
            fetching = nil
            if came { update.arrived(atWork: atWork.count) } else { update.broke() }
            runs()
        }
    }

    /// Looks every second whether the agents are done. Only while it waits for them.
    private func watches() -> Task<Void, Never> {
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                update.works(atWork.count)
                if update.stage != .waits {
                    watching = nil
                    return runs()
                }
            }
        }
    }

    private func puts() -> Task<Void, Never>? {
        guard let source, let release = update.release else { return nil }
        return Task { [weak self] in
            var came = true
            do { try await source.putIn(release) } catch { came = false }
            guard let self else { return }
            putting = nil
            if came { update.isIn(at: now) } else { update.stays() }
            runs()
        }
    }
}
