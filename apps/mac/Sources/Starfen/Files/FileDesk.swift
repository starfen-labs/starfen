import AppKit
import StarfenKit
import SwiftUI

/// Something to look at: a file of the computer that runs Starfen, or one that came with a message.
struct Showpiece: Identifiable, Equatable {
    var entry: FileEntry
    /// Where the server has it, such as /shared/trip/map.html. Empty for what came with a message.
    var address = ""
    var attachment: Attachment?

    var id: String { attachment?.id ?? address }
    /// What is another one as soon as the file is: a copy or a picture is of one state of it.
    var mark: String { "\(id)\n\(entry.version)" }
}

/// What the user does with files: which folder is open, what is picked in it, and what happens to that. The list and the
/// preview look here. The source only says where the files are.
@Observable final class FileDesk {
    @ObservationIgnored private let _$observationRegistrar = Registrar()
    /// How the list looks. It is kept between two launches.
    struct Look: Codable, Equatable {
        var order = FileOrder()
        /// What was given to agents is looked for by when that was.
        var givenOrder = FileOrder(.changed)
        var isGrid = false
        var showsHidden = false
        /// How much of the page the preview takes.
        var share = 0.46
    }

    /// A folder: the place that it is in, and the way there. What was given to agents is one too.
    struct Spot: Equatable {
        static let given = "made"
        var place: String
        var crumbs: [String]
        var path: String { (["/" + place] + crumbs.dropFirst()).joined(separator: "/") }
    }

    /// A word at the foot of the page about what was just done, which can be taken back for a while.
    struct Note: Equatable {
        var id = UUID()
        var text: String
        var isProblem = false
        var canUndo = false
    }

    /// Where a folder that is opened lies from the one before: its files come in from there.
    enum Way { case deeper, up, aside }

    private struct Seen {
        var entries: [FileEntry], rights: FileRights
        let at = Date()
    }

    @ObservationIgnored weak var model: AppModel?
    /// Where the files are. The source says it, and says it anew when that changes.
    @ObservationIgnored var keeper: (any FileKeeper)?
    /// Keeps the look between two launches.
    @ObservationIgnored var keeps: ((Look) -> Void)?
    /// Takes a file of this Mac out of its folder so that it can come back, and says where it is then. A test has its own way.
    @ObservationIgnored var bins: @Sendable (URL) throws -> URL = { file in
        var there: NSURL?
        try FileManager.default.trashItem(at: file, resultingItemURL: &there)
        return (there as URL?) ?? file
    }

    var look = Look() {
        didSet {
            guard look != oldValue else { return }
            if (look.order, look.givenOrder, look.showsHidden) != (oldValue.order, oldValue.givenOrder, oldValue.showsHidden) { arrange() }
            // It is kept once the hand rests: an edge that is pulled tells many values on its way.
            keeping?.cancel()
            keeping = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(300))
                if !Task.isCancelled, let self { self.keeps?(self.look) }
            }
        }
    }
    @ObservationIgnored private var keeping: Task<Void, Never>?
    /// The files in the order that they are shown in, and the heads over them.
    private(set) var rows: [FileEntry] = []
    private(set) var groups: [FileGroup] = []
    /// Counts the folders that were opened, and says where the last one lies from the one before.
    private(set) var turn = 0
    @ObservationIgnored private(set) var way = Way.aside
    var picks = FilePicks() { didSet { if picks != oldValue { fillPane() } } }
    /// Whether what is picked shows itself beside the list.
    var isPaneOpen = false { didSet { if isPaneOpen != oldValue { fillPane() } } }
    /// What stands beside the list: the one file that is picked, or all of them, the last one first.
    private(set) var beside: [Showpiece] = []
    /// The one whose name is being written.
    var renaming: String?
    private(set) var note: Note?
    /// What takes a while, in a few words.
    private(set) var busy: String?
    /// The files of another computer that are on their way here.
    private(set) var bringing: Set<String> = []

    /// Folders as they were seen last. They show at once, and are read again behind that.
    @ObservationIgnored private var seen: [String: Seen] = [:]
    /// Those that are being read for the first time.
    @ObservationIgnored private var reads: [String: Task<Seen, any Error>] = [:]
    /// Files of another computer that were brought here, by their state.
    @ObservationIgnored private var copies: [String: URL] = [:]
    @ObservationIgnored private var carriers: [String: Task<URL, Error>] = [:]
    /// What was taken away and isn't gone yet: it is out of the list at once.
    @ObservationIgnored private var leaving: Set<String> = []
    @ObservationIgnored private var back: (() async throws -> Void)?
    @ObservationIgnored private var settles: (() async throws -> Void)?
    @ObservationIgnored private var fading: Task<Void, Never>?
    /// The files that a hand drags out of the list right now.
    @ObservationIgnored var dragged: [String] = []
    @ObservationIgnored private var asked = 0
    @ObservationIgnored private var isRefreshing = false

    var spot: Spot { Spot(place: model?.world.files.place ?? "shared", crumbs: model?.world.files.crumbs ?? []) }
    var isGiven: Bool { spot.place == Spot.given }
    /// What is wrong with the shared folder itself, since it was looked at last.
    private(set) var trouble: SharedLack?
    /// Why the shared folder can't be shown. A Starfen that is new has none: the user says which one it is.
    var sharedLack: SharedLack? { model?.world.machine.shared == nil ? .unset : trouble }
    /// The same while that is the place that is open.
    var lack: SharedLack? { spot.place == "shared" ? sharedLack : nil }
    var rights: FileRights { model?.world.files.rights ?? [] }
    var order: FileOrder {
        get { isGiven ? look.givenOrder : look.order }
        set { if isGiven { look.givenOrder = newValue } else { look.order = newValue } }
    }

    // MARK: What is picked

    var lead: FileEntry? { picks.lead.flatMap { id in rows.first { $0.id == id } } }
    var picked: [FileEntry] { rows.filter { picks.contains($0.id) } }

    /// Puts what is picked beside the list. It comes and goes in one move with the list, which makes room for it.
    private func fillPane() {
        let picked = isPaneOpen ? picked : []
        let pieces = (picked.filter { $0.id == picks.lead } + picked.filter { $0.id != picks.lead }).map(piece(of:))
        guard pieces != beside else { return }
        if pieces.isEmpty == beside.isEmpty { beside = pieces } else { withAnimation(Motion.fold) { beside = pieces } }
    }

    func piece(of entry: FileEntry) -> Showpiece { Showpiece(entry: entry, address: address(of: entry)) }

    func address(of entry: FileEntry) -> String { model?.world.files.address(of: entry) ?? entry.address }

    /// Shows a file beside the list.
    func show(_ id: String) {
        picks.only(id)
        isPaneOpen = true
    }

    func closePane() { isPaneOpen = false }

    // MARK: Which folder is open

    func open(place: String) {
        guard let model else { return }
        let title = model.world.files.places.first { $0.id == place }?.title ?? place
        let inside = place == "host" ? model.world.machine.home.split(separator: "/").map(String.init) : []
        go(to: Spot(place: place, crumbs: [title] + inside), .aside)
    }

    /// Opens a folder by its address: /shared/trip.
    func open(at address: String) { if let spot = spot(at: address) { go(to: spot, .aside) } }

    private func spot(at address: String) -> Spot? {
        let parts = address.split(separator: "/").map(String.init)
        guard let model, let place = parts.first else { return nil }
        return Spot(place: place, crumbs: [model.world.files.places.first { $0.id == place }?.title ?? place] + parts.dropFirst())
    }

    /// Opens a folder of the open one. If it has to be read first, whoever wants to know when it's there can wait for that.
    @discardableResult func open(folder name: String) -> Task<Void, Never>? { go(to: Spot(place: spot.place, crumbs: spot.crumbs + [name]), .deeper) }

    /// Begins to read a folder as it is pressed. Most times it is there by the time that it is let go of.
    func readAhead(folder name: String) {
        let spot = Spot(place: spot.place, crumbs: spot.crumbs + [name])
        if seen[spot.path] == nil, let keeper { _ = reading(spot, from: keeper) }
    }

    /// Goes up to one of the folders that this one is in, and picks the one that leads back.
    func open(crumb index: Int) {
        let crumbs = spot.crumbs
        guard index >= 0, index < crumbs.count - 1 else { return }
        go(to: Spot(place: spot.place, crumbs: Array(crumbs.prefix(index + 1))), .up, picking: crumbs[index + 1])
    }

    func up() { open(crumb: spot.crumbs.count - 2) }

    /// Opens the folder that a file is in, and shows the file: /shared/trip/map.html.
    func find(_ address: String) {
        guard let spot = spot(at: FilePath.folder(address)) else { return }
        go(to: spot, .aside, picking: FilePath.name(address), showing: true)
    }

    @discardableResult private func go(to spot: Spot, _ way: Way, picking name: String? = nil, showing: Bool = false) -> Task<Void, Never>? {
        guard model != nil, let keeper else { return nil }
        asked += 1
        let mine = asked
        settle()
        // A folder that was seen before is there at once. What changed in it since comes a moment later.
        if let known = seen[spot.path] {
            show(spot, known, way, picking: name, showing: showing)
            if Date().timeIntervalSince(known.at) > 1 { Task { await refresh() } }
            return nil
        }
        return Task {
            // Whoever waits any longer is to see that their click did something.
            let waits = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, !Task.isCancelled, mine == self.asked else { return }
                self.show(spot, nil, way)
            }
            defer { waits.cancel() }
            do {
                let found = try await self.reading(spot, from: keeper).value
                guard mine == self.asked else { return }
                if spot.path == "/shared" { self.trouble = nil }
                self.show(spot, found, self.spot == spot ? .aside : way, picking: name, showing: showing)
            } catch {
                guard mine == self.asked else { return }
                if spot.path == "/shared", let lack = SharedLack(error) { return self.lose(spot, to: lack, way) }
                // What was open stays open. A folder that shows already, as one that is being read, has nothing in it then.
                if self.spot == spot { self.show(spot, Seen(entries: [], rights: []), .aside) }
                self.fails(error)
            }
        }
    }

    /// One look into a folder, for all who ask for it at the same time.
    private func reading(_ spot: Spot, from keeper: any FileKeeper) -> Task<Seen, any Error> {
        if let going = reads[spot.path] { return going }
        let new = Task {
            defer { if !Task.isCancelled { reads[spot.path] = nil } }
            let found = try await read(spot, from: keeper)
            try Task.checkCancellation()
            keep(found, of: spot)
            return found
        }
        reads[spot.path] = new
        return new
    }

    private func read(_ spot: Spot, from keeper: any FileKeeper) async throws -> Seen {
        let clock = model?.clock ?? Clock(now: Date())
        if spot.place == Spot.given { return Seen(entries: FileEntry.distinct(try await keeper.given(clock: clock)), rights: [.add, .remove]) }
        async let entries = keeper.entries(in: spot.path, clock: clock)
        async let rights = keeper.rights(in: spot.path)
        return Seen(entries: try await entries, rights: (try? await rights) ?? [])
    }

    private func keep(_ found: Seen, of spot: Spot) {
        if seen.count > 60 { seen.removeAll() }
        seen[spot.path] = found
    }

    /// Puts a folder in front. Nil is one that is still being read for the first time.
    private func show(_ spot: Spot, _ found: Seen?, _ way: Way, picking name: String? = nil, showing: Bool = false) {
        guard let model else { return }
        let isOther = spot != self.spot
        var files = model.world.files
        (files.place, files.crumbs) = (spot.place, spot.crumbs)
        (files.entries, files.rights, files.isReading) = (found?.entries ?? [], found?.rights ?? [], found == nil)
        files.workingHere = worker(in: spot)
        if files != model.world.files { model.world.files = files }
        renaming = nil
        if isOther {
            self.way = way
            turn += 1
        }
        arrange(anew: isOther, picking: { $0.name == name }, showing: showing)
    }

    /// The agent that is at work in a folder right now.
    private func worker(in spot: Spot) -> String? {
        guard let model, spot.place != Spot.given else { return nil }
        let machine = model.world.machine
        /// One name for a folder, whatever way leads to it.
        func real(_ path: String) -> String {
            if let url = keeper?.url(of: path) { return url.resolvingSymlinksInPath().path }
            guard FilePath.isWithin(path, "/shared"), let shared = machine.shared else { return path }
            return "/host" + Live.full(shared, home: machine.home) + path.dropFirst(7)
        }
        let here = real(spot.path)
        return model.world.works.first { $0.state.isWorking && real("/host" + Live.full($0.folder, home: machine.home)) == here }?.agent
    }

    /// Lists the open folder again, so that what agents make shows without a click. What is picked stays picked.
    func refresh() async {
        guard let model, let keeper, lack != .unset, !isRefreshing, !model.world.files.crumbs.isEmpty else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        // A second click on the same place changes nothing about what is in it.
        let spot = spot
        let found: Seen
        do { found = try await read(spot, from: keeper) } catch {
            if spot == self.spot { gave(spot, error) }
            return
        }
        guard spot == self.spot else { return }
        keep(found, of: spot)
        if spot.path == "/shared", trouble != nil { withAnimation(Motion.quick) { trouble = nil } }
        var files = model.world.files
        (files.entries, files.rights, files.isReading, files.workingHere) = (found.entries, found.rights, false, worker(in: spot))
        guard files != model.world.files else { return }
        model.world.files = files
        arrange()
    }

    /// The open folder could be read before, and can't be now. One that is gone gives way to the one that it was in.
    private func gave(_ spot: Spot, _ error: any Error) {
        guard let lack = SharedLack(error) else { return }
        if spot.path == "/shared" {
            if trouble != lack { withAnimation(Motion.quick) { lose(spot, to: lack, .aside) } }
        } else if case .gone = lack, spot.crumbs.count > 1 {
            seen[spot.path] = nil
            tell("“\(spot.crumbs.last ?? "")” isn’t there anymore.", isProblem: true)
            go(to: Spot(place: spot.place, crumbs: Array(spot.crumbs.dropLast())), .up)
        }
    }

    /// The shared folder itself can't be shown, and neither can what was seen in it.
    private func lose(_ spot: Spot, to lack: SharedLack, _ way: Way) {
        seen = seen.filter { !FilePath.isWithin($0.key, "/shared") }
        trouble = lack
        show(spot, Seen(entries: [], rights: []), way)
    }

    /// Looks whether the shared folder is there, whatever is open right now.
    func checkShared() async {
        guard let model, let keeper, model.world.machine.shared != nil else { return }
        do {
            _ = try await keeper.entries(in: "/shared", clock: model.clock)
            trouble = nil
        } catch { trouble = SharedLack(error) ?? trouble }
    }

    /// Puts what is in the folder in order, without what is on its way out. What was picked stays so, unless the folder
    /// is another one or something else is to be picked.
    private func arrange(anew: Bool = false, picking wanted: (FileEntry) -> Bool = { _ in false }, showing: Bool = false) {
        guard let model else { return }
        let files = model.world.files
        let order = order
        let shown = files.entries.filter { (look.showsHidden || !$0.isHidden) && !leaving.contains(files.address(of: $0)) }
        let rows = order.sorted(shown)
        if rows != self.rows { self.rows = rows }
        let groups = order.groups(of: rows, clock: model.clock)
        if groups != self.groups { self.groups = groups }
        var picks = anew ? FilePicks() : picks
        picks.keep(rows.map(\.id))
        let entry = rows.first(where: wanted)
        if let entry { picks.only(entry.id) }
        let opens = anew || entry != nil ? showing && entry.map { $0.kind != .folder } ?? false : isPaneOpen && !picks.isEmpty
        // What closes does so first, and what opens does so last: the pane goes from one state to the next at once.
        if !opens { isPaneOpen = false }
        if picks != self.picks { self.picks = picks }
        if opens { isPaneOpen = true }
        fillPane()
    }

    // MARK: What is done to files

    /// Puts copies of files there, each under a name that is free: what is there stays.
    func add(_ files: [URL], to folder: String? = nil) {
        guard !files.isEmpty, let model, let keeper else { return }
        if isGiven, folder == nil { return give(files) }
        let target = folder ?? spot.path
        // A file that is dropped where it is already stays the only one.
        let files = files.filter { keeper.url(of: target + "/" + $0.lastPathComponent)?.standardizedFileURL != $0.standardizedFileURL }
        guard !files.isEmpty else { return }
        Task {
            var made: [String] = []
            do {
                var taken = Set(try await keeper.entries(in: target, clock: model.clock).map(\.name))
                for (index, file) in files.enumerated() {
                    busy = files.count == 1 ? "Adding “\(file.lastPathComponent)”…" : "Adding \(index + 1) of \(files.count)…"
                    var name = ""
                    repeat {
                        name = FileNames.free(file.lastPathComponent, among: taken, isFolder: file.hasDirectoryPath)
                        taken.insert(name)
                    } while !(try await keeper.add(file, at: target + "/" + name))
                    made.append(name)
                }
            } catch {
                fails(error)
            }
            busy = nil
            await refresh()
            guard !made.isEmpty else { return }
            if target == spot.path { pick(names: made) }
            let what = FileDesk.words(for: made, "file")
            tell(target == spot.path ? "Added \(what)" : "Added \(what) to \(FileDesk.title(of: target, in: model))") {
                for name in made { try await self.away(target + "/" + name, keeper) }
            }
        }
    }

    /// Lets the user choose files of this Mac to put there.
    func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = !isGiven
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        add(panel.urls)
    }

    private func give(_ files: [URL]) {
        guard let keeper else { return }
        Task {
            do {
                for file in files {
                    guard !file.hasDirectoryPath else {
                        tell("“\(file.lastPathComponent)” is a folder. Give the files in it.", isProblem: true)
                        continue
                    }
                    busy = "Giving “\(file.lastPathComponent)”…"
                    try await keeper.give(file)
                }
            } catch {
                fails(error)
            }
            busy = nil
            await refresh()
        }
    }

    /// Puts files in the shared folder, wherever the user is right now, and shows them there.
    func share(_ files: [URL]) {
        guard let model, !files.isEmpty else { return }
        (model.overlay, model.tab) = (nil, .files)
        guard sharedLack == nil else { return open(place: "shared") }
        if spot.path != "/shared" { open(place: "shared") }
        add(files, to: "/shared")
    }

    private func pick(names: [String]) {
        let ids = rows.filter { names.contains($0.name) }.map(\.id)
        guard let first = ids.first else { return }
        picks.only(first)
        if let last = ids.last, last != first { ids.dropFirst().forEach { picks.turn($0, in: rows.map(\.id)) } }
    }

    /// Makes a folder and lets the user write its name.
    func makeFolder(holding ids: [String] = []) {
        guard let model, let keeper, rights.contains(.change) else { return }
        let folder = spot.path
        Task {
            do {
                var name = ""
                repeat { name = FileNames.free("New folder", among: model.world.files.entries.map(\.name) + [name].filter { !$0.isEmpty }, isFolder: true) }
                while !(try await keeper.makeFolder(folder + "/" + name))
                if !ids.isEmpty { try await carry(ids, to: folder + "/" + name, keeper) }
                await refresh()
                guard spot.path == folder, let made = rows.first(where: { $0.name == name }) else { return }
                isPaneOpen = false
                picks.only(made.id)
                renaming = made.id
            } catch {
                fails(error)
            }
        }
    }

    /// Calls a file something else. The name that it had is a press away.
    func rename(_ entry: FileEntry, to typed: String) {
        renaming = nil
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let keeper, name != entry.name, !name.isEmpty else { return }
        if let problem = FileNames.problem(name) { return tell(problem, isProblem: true) }
        let (from, to) = (address(of: entry), FilePath.folder(address(of: entry)) + "/" + name)
        // It has its new name at once, and gets the old one back if that didn't work.
        swap(entry.id, named: name)
        Task {
            do {
                guard try await keeper.move(from, to: to) else {
                    swap(name, named: entry.name)
                    return tell("“\(name)” is there already.", isProblem: true)
                }
                await refresh()
                tell("Renamed to “\(name)”") { _ = try await keeper.move(to, to: from) }
            } catch {
                swap(name, named: entry.name)
                fails(error)
            }
        }
    }

    private func swap(_ id: String, named name: String) {
        guard let model, let index = model.world.files.entries.firstIndex(where: { $0.id == id }) else { return }
        var picks = picks
        var entry = model.world.files.entries[index]
        entry.name = name
        entry.kind = FileEntry.kind(of: name, isFolder: entry.kind == .folder)
        model.world.files.entries[index] = entry
        picks.rename(id, to: entry.id)
        self.picks = picks
        arrange()
    }

    /// Puts files of the open folder into another one.
    func move(_ ids: [String], to folder: String) {
        guard let model, let keeper, !ids.isEmpty else { return }
        Task {
            do {
                let moved = try await carry(ids, to: folder, keeper)
                await refresh()
                guard !moved.isEmpty else { return }
                let what = FileDesk.words(for: moved.map { FilePath.name($0.from) }, "file")
                tell("Moved \(what) to \(FileDesk.title(of: folder, in: model))") {
                    for one in moved.reversed() { _ = try await keeper.move(one.to, to: one.from) }
                }
            } catch {
                await refresh()
                fails(error)
            }
        }
    }

    @discardableResult
    private func carry(_ ids: [String], to folder: String, _ keeper: any FileKeeper) async throws -> [(from: String, to: String)] {
        var moved: [(from: String, to: String)] = []
        var taken = Set(try await keeper.entries(in: folder, clock: model?.clock ?? Clock(now: Date())).map(\.name))
        for entry in rows.filter({ ids.contains($0.id) }) {
            let from = address(of: entry)
            // Nothing goes into itself, and what is there already stays.
            guard !FilePath.isWithin(folder, from), FilePath.folder(from) != folder else { continue }
            var name = ""
            repeat {
                name = FileNames.free(entry.name, among: taken, isFolder: entry.kind == .folder)
                taken.insert(name)
            } while !(try await keeper.move(from, to: folder + "/" + name))
            moved.append((from, folder + "/" + name))
        }
        return moved
    }

    /// What taking them away is called: on this Mac they go to the Trash, and anywhere else they are gone.
    func removes(_ pieces: [Showpiece]) -> String { !isGiven && pieces.allSatisfy(isHere) ? "Move to Trash" : "Delete" }

    /// Takes files away. On this Mac they go to the Trash. Of another computer they are gone once nobody took it back.
    func remove(_ entries: [FileEntry]) {
        guard let keeper, !entries.isEmpty, rights.contains(.remove) else { return }
        settle()
        let addresses = entries.map { (entry: $0, address: address(of: $0)) }
        let what = FileDesk.words(for: entries.map(\.name), "file")
        // The next one is picked, and shows itself if this one did: whoever tidies up goes from one to the next.
        let going = Set(entries.map(\.id))
        let next = rows.lastIndex { going.contains($0.id) }.flatMap { last in rows.dropFirst(last + 1).first?.id ?? rows.last { !going.contains($0.id) }?.id }
        leaving.formUnion(addresses.map(\.address))
        if picks.all.isSubset(of: going) { arrange(picking: { $0.id == next }, showing: isPaneOpen) } else { arrange() }
        let isBinned = !isGiven && addresses.allSatisfy { keeper.url(of: $0.address) != nil }
        guard isBinned else {
            return tell("Deleted \(what)", undo: { self.leaving.subtract(addresses.map(\.address)) }, settle: {
                defer { self.leaving.subtract(addresses.map(\.address)) }
                for one in addresses { if one.entry.given.isEmpty { try await keeper.remove(one.address) } else { try await keeper.takeBack(one.entry.given) } }
            })
        }
        Task {
            var gone: [(from: URL, to: URL)] = []
            let bins = bins
            do {
                for one in addresses {
                    guard let url = keeper.url(of: one.address) else { continue }
                    gone.append((url, try await Task.detached { try bins(url) }.value))
                }
            } catch {
                fails(error)
            }
            leaving.subtract(addresses.map(\.address))
            await refresh()
            guard !gone.isEmpty else { return }
            tell("Moved \(what) to the Trash") {
                for one in gone { try FileManager.default.moveItem(at: one.to, to: one.from) }
            }
        }
    }

    /// Takes away what was only just put there.
    private func away(_ path: String, _ keeper: any FileKeeper) async throws {
        guard let url = keeper.url(of: path) else { return try await keeper.remove(path) }
        _ = try bins(url)
    }

    /// Makes a link for a browser and copies it.
    func copyLink(to piece: Showpiece) {
        guard let model, let keeper, !piece.address.isEmpty else { return }
        Task {
            do {
                let link = try await keeper.link(to: piece.address)
                model.pasteboard.clearContents()
                model.pasteboard.setString(link, forType: .string)
                tell(piece.entry.kind == .folder ? "Link copied. It opens this folder until Starfen stops." : "Link copied. It opens this file and what is beside it until Starfen stops.")
            } catch {
                fails(error)
            }
        }
    }

    // MARK: Files as they are on this Mac

    /// Where a file is on this Mac: its own place, or that of the copy that was brought. Nil if it has to be brought first.
    func url(of piece: Showpiece) -> URL? {
        if let file = piece.attachment?.file, let inlay = Inlays.shared.url(of: file) { return inlay }
        if !piece.address.isEmpty, let own = keeper?.url(of: piece.address) { return own }
        return copies[piece.mark]
    }

    /// A file on this Mac, brought here first if it is on another computer or only in the server's keeping.
    func bring(_ piece: Showpiece) async throws -> URL {
        if let here = url(of: piece) { return here }
        if let carrier = carriers[piece.mark] { return try await carrier.value }
        guard let keeper, piece.entry.kind != .folder else { throw CocoaError(.fileReadUnknown) }
        guard piece.entry.bytes <= FileEntry.mostToBring else {
            throw WireError.refused(status: 413, code: "too_large", message: "“\(piece.entry.name)” is too big to bring here. Copy a link, and open it in a browser.")
        }
        let source = model?.source
        let carrier = Task { () -> URL in
            let data: Data
            if let file = piece.attachment?.file {
                guard let source else { throw CocoaError(.fileReadUnknown) }
                data = try await source.kept(file)
            } else {
                data = try await keeper.data(of: piece.address)
            }
            return try Fetched.shared.keep(data, as: piece.entry.name)
        }
        carriers[piece.mark] = carrier
        bringing.insert(piece.id)
        defer {
            carriers[piece.mark] = nil
            bringing.remove(piece.id)
        }
        let here = try await carrier.value
        copies[piece.mark] = here
        return here
    }

    /// Does something with files as they are on this Mac.
    func with(_ pieces: [Showpiece], do use: @escaping ([URL]) -> Void) {
        let here = pieces.compactMap(url(of:))
        if here.count == pieces.count { return use(here) }
        Task {
            do {
                var files: [URL] = []
                for piece in pieces { files.append(try await bring(piece)) }
                use(files)
            } catch {
                fails(error)
            }
        }
    }

    func openInApp(_ pieces: [Showpiece]) {
        with(pieces) { files in
            for file in files where !NSWorkspace.shared.open(file) { self.tell("No app opens “\(file.lastPathComponent)”.", isProblem: true) }
        }
    }

    /// Whether files are where they are on this Mac, so that the Finder can show them.
    func isHere(_ piece: Showpiece) -> Bool { !piece.address.isEmpty && keeper?.url(of: piece.address) != nil }

    func showInFinder(_ pieces: [Showpiece]) {
        let files = pieces.compactMap { keeper?.url(of: $0.address) }
        if !files.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(files) }
    }

    func give(_ pieces: [Showpiece], to place: DropPlace) {
        guard let model else { return }
        with(pieces) { model.hand($0, to: place) }
    }

    func isOnThisMac(_ path: String) -> Bool { keeper?.url(of: "/host" + path) != nil }

    /// The same for several at once. What isn't there anymore is left out, and of another computer's there are only the names.
    func pieces(at paths: [String]) -> [Showpiece] {
        let clock = model?.clock ?? Clock(now: Date())
        return paths.compactMap { path in
            let address = "/host" + path
            guard let url = keeper?.url(of: address) else { return Showpiece(entry: FileEntry(path: path), address: address) }
            return Live.entry(at: url, as: address, clock: clock).map { Showpiece(entry: $0, address: address) }
        }
    }

    /// What there is to say of a file by its whole path on the computer that runs Starfen. Nil if it isn't there anymore,
    /// which is another thing than that nobody could be asked.
    func piece(at path: String) async throws -> Showpiece? {
        guard let keeper else { return nil }
        let address = "/host" + path
        let clock = model?.clock ?? Clock(now: Date())
        if let url = keeper.url(of: address) {
            let entry = await Task.detached { Live.entry(at: url, as: address, clock: clock) }.value
            return entry.map { Showpiece(entry: $0, address: address) }
        }
        do {
            let beside = try await keeper.entries(in: FilePath.folder(address), clock: clock)
            return beside.first { $0.name == FilePath.name(address) }.map { Showpiece(entry: $0, address: address) }
        } catch where !WireError.isUnanswered(error) {
            return nil
        }
    }

    /// What is in a folder, for a look into it.
    func inside(_ piece: Showpiece) async -> [Inside] {
        guard let keeper, let found = try? await keeper.entries(in: piece.address, clock: model?.clock ?? Clock(now: Date())) else { return [] }
        return look.order.sorted(found.filter { !$0.isHidden }).map { Inside(path: $0.name, bytes: $0.bytes, isFolder: $0.kind == .folder) }
    }

    // MARK: Words about it

    private func fails(_ error: Error) {
        tell(LiveSource.words(for: error, isLocal: model?.isHere ?? true), isProblem: true)
    }

    func tell(_ text: String, isProblem: Bool = false, undo: (() async throws -> Void)? = nil, settle settles: (() async throws -> Void)? = nil) {
        settle()
        (back, self.settles) = (undo, settles)
        let note = Note(text: text, isProblem: isProblem, canUndo: undo != nil)
        withAnimation(Motion.arrive) { self.note = note }
        fading = Task { [weak self] in
            try? await Task.sleep(for: .seconds(undo == nil ? 4 : 7))
            guard !Task.isCancelled, let self, self.note?.id == note.id else { return }
            self.settle()
        }
    }

    /// Whether what was done last can be taken back.
    var canTakeBack: Bool { note?.canUndo ?? false }

    func takeBack() {
        guard let back else { return }
        fading?.cancel()
        (self.back, settles) = (nil, nil)
        withAnimation(Motion.quick) { note = nil }
        let before = Set(rows.map(\.id))
        Task {
            do { try await back() } catch { fails(error) }
            arrange()
            await refresh()
            // What came back is picked, so that nobody has to look for it.
            pick(names: rows.filter { !before.contains($0.id) }.map(\.name))
        }
    }

    /// The word goes, and with it the way back.
    private func settle() {
        fading?.cancel()
        let settles = settles
        (back, self.settles) = (nil, nil)
        if note != nil { withAnimation(Motion.quick) { note = nil } }
        guard let settles else { return }
        Task {
            do { try await settles() } catch { fails(error) }
            await refresh()
        }
    }

    private static func words(for names: [String], _ kind: String) -> String {
        names.count == 1 ? "“\(names[0])”" : "\(names.count) \(kind)s"
    }

    /// What a folder is called where it is shown.
    private static func title(of folder: String, in model: AppModel) -> String {
        let parts = folder.split(separator: "/").map(String.init)
        guard parts.count == 1, let place = parts.first else { return "“\(parts.last ?? "")”" }
        return model.world.files.places.first { $0.id == place }?.title ?? place
    }

    /// What was brought here goes when the app quits, or when another computer's files are looked at.
    func forget() {
        // A look that still goes on is one into what was there before.
        reads.values.forEach { $0.cancel() }
        (seen, reads, copies, trouble) = ([:], [:], [:], nil)
        Fetched.shared.clear()
    }
}
