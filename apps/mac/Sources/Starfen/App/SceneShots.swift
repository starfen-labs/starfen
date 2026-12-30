#if DEMO
import AppKit
import StarfenDemo
import StarfenKit
import SwiftUI

// Pictures of the scenes: the made-up day as the app shows it, so a change can be checked against the design.

/// What a picture is taken of: the made-up world, under one sky.
struct ShotContext {
    let demo: DemoWorld
    let sky: Sky

    var theme: Theme { Theme(sky: sky) }

    /// The look that the made-up agent drew of itself.
    var look: Look? { try? Look.read(["svg": .string(demo.scenario["agent.look"])], now: Date(timeIntervalSince1970: 0)).look }

    /// The app at a moment of the made-up morning, with whatever else the picture needs. It shows Work until that says otherwise.
    func model(_ moment: DemoMoment = .working, _ change: (AppModel) -> Void = { _ in }) -> AppModel {
        let model = Demo.model(demo, at: moment, sky: sky)
        model.tab = .work
        change(model)
        return model
    }

    /// One of the first pages, reached the way that a user does.
    func model(at page: Arrival.Page, _ change: (AppModel) -> Void = { _ in }) -> AppModel {
        model {
            $0.world.personal.emoji = ""
            $0.world.personal.thinking = demo.firstThinking
            $0.arrival = Demo.arrival(demo, at: page)
            change($0)
        }
    }

    /// The Files page, with a folder open, and a file of it shown beside the list.
    func model(files folder: String, _ file: String? = nil, _ change: (AppModel) -> Void = { _ in }) -> AppModel {
        model {
            $0.tab = .files
            if let file { $0.desk.find("\(folder)/\(demo.scenario["files.\(file)"])") } else { $0.desk.open(at: folder) }
            change($0)
        }
    }
}

/// One picture: a name, a size in points, and what is in it.
struct Scene {
    let name: String
    let size: CGSize
    /// How long to wait before the picture, for what loads slowly.
    var wait: Duration = .milliseconds(900)
    let view: (ShotContext) -> AnyView

    init(_ name: String, _ width: CGFloat, _ height: CGFloat, wait: Duration = .milliseconds(900), @ViewBuilder view: @escaping (ShotContext) -> some View) {
        self.name = name
        self.size = CGSize(width: width, height: height)
        self.wait = wait
        self.view = { AnyView(view($0)) }
    }
}

extension Shots {
    static func takeAll(into folder: String, launch: Launch) async {
        guard let demo = try? DemoWorld.load() else {
            print("FAILED: the scenarios can't be read")
            return
        }
        let context = ShotContext(demo: demo, sky: launch.sky)
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        for scene in Scenes.all where launch.only.isEmpty || launch.only.contains(where: { scene.name.hasPrefix($0) }) {
            let name = launch.sky == .day ? "d-\(scene.name)" : scene.name
            let taken = await take(scene, context: context, to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
            print(taken ? "shot \(name)" : "FAILED \(name)")
        }
    }

    /// Shows the scene in a window without a frame, waits until it has drawn, and saves a picture.
    static func take(_ scene: Scene, context: ShotContext, to file: URL) async -> Bool {
        let window = NSWindow(contentRect: NSRect(origin: CGPoint(x: 40, y: 40), size: scene.size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        // Under everything, the desktop's picture too: whoever is at the Mac sees nothing of it.
        window.level = Shots.under
        let root = scene.view(context)
            .frame(width: scene.size.width, height: scene.size.height)
            .wears(Dress(sky: context.sky))
            .environment(\.stillSky, true)
            .environment(\.isPicture, true)
            .environment(\.chrome, .drawn)
            .preferredColorScheme(context.sky.scheme)
        window.contentView = NSHostingView(rootView: root)
        window.orderFrontRegardless()
        try? await Task.sleep(for: scene.wait)
        defer { window.orderOut(nil) }
        guard let image = OwnWindow.picture(of: window) else { return false }
        guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return false }
        return (try? data.write(to: file)) != nil
    }
}
#endif
