#if DEMO
import AppKit
import StarfenDemo
import StarfenKit

/// Makes the app's model out of the made-up world.
enum Demo {
    /// Where the demo's files and pictures are: inside the app, or in the repository.
    static var folder: URL? { Bundled.file("demo/files")?.deletingLastPathComponent() }

    /// The folder that this run of the demo has its files in, once it has one.
    private static var made: URL?

    /// The files of the made-up day as real ones, in a folder of their own: what is done to them there is done to nobody else's.
    static func files(of demo: DemoWorld) -> URL? {
        if let made { return made }
        guard let folder = folder?.appendingPathComponent("files") else { return nil }
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("Starfen-demo-\(UUID().uuidString)")
        do {
            for file in demo.laidOut {
                let place = root.appendingPathComponent(file.path)
                try manager.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
                try manager.copyItem(at: folder.appendingPathComponent(file.name), to: place)
                try manager.setAttributes([.modificationDate: file.changed], ofItemAtPath: place.path)
            }
            for link in demo.links { try manager.createSymbolicLink(at: root.appendingPathComponent(link.from), withDestinationURL: root.appendingPathComponent(link.to)) }
            // A folder was changed when the last thing in it was.
            let folders = Dictionary(grouping: demo.laidOut) { FilePath.folder($0.path) }
            for (path, files) in folders { try manager.setAttributes([.modificationDate: files.map(\.changed).max() ?? demo.now], ofItemAtPath: root.path + path) }
        } catch {
            print("the demo's files: \(error.localizedDescription)")
            return nil
        }
        made = root
        return root
    }

    /// The demo's files go with it.
    static func clear() {
        if let made { try? FileManager.default.removeItem(at: made) }
        made = nil
    }

    /// The first pages of the made-up owner, at one of them.
    static func arrival(_ demo: DemoWorld, at page: Arrival.Page) -> Arrival {
        var arrival = Arrival(owner: demo.scenario["owner.name"])
        arrival.see(demo.introduction)
        while arrival.page.rawValue < min(page.rawValue, Arrival.Page.reading.rawValue) { arrival.goOn() }
        if page == .you || page == .computer { demo.portrait.forEach { arrival.hear($0) } }
        if page == .computer {
            arrival.asksComputer = true
            _ = arrival.meet()
        }
        return arrival
    }

    static func model(_ demo: DemoWorld, at moment: DemoMoment = .working, sky: Sky = .night) -> AppModel {
        let model = AppModel(world: demo.world(at: moment), sky: sky)
        model.isDemo = true
        model.selectedWork = DemoWorld.tripSite
        model.board.wear(WorkDesk(columns: WorkColumns([DemoWorld.tripSite, DemoWorld.resize]), folders: WorkFolders()))
        model.board.isWhole = true
        if let root = files(of: demo) {
            model.desk.keeper = FolderFiles(root: root)
            // Nothing of the demo comes into the user's own Trash.
            model.desk.bins = { file in
                let place = root.appendingPathComponent("Trash/\(UUID().uuidString)")
                try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
                let there = place.appendingPathComponent(file.lastPathComponent)
                try FileManager.default.moveItem(at: file, to: there)
                return there
            }
            Task { await model.desk.refresh() }
        }
        if let folder {
            for name in ["map", "computer"] {
                model.art[name] = NSImage(contentsOf: folder.appendingPathComponent("\(name).png"))
            }
        }
        return model
    }
}
#endif
