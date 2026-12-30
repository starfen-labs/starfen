import AppKit
import Metal
import QuartzCore
import StarfenKit
import SwiftUI

/// What the slider for how hard an agent thinks looks out on: the light on its way through one world after another, and
/// what of them comes out of the window.
struct Flight: NSViewRepresentable {
    let scene: FlightPainter.Scene

    func makeNSView(context: Context) -> FlightView { FlightView(frame: .zero) }
    func updateNSView(_ view: FlightView, context: Context) { view.painter.show(scene) }
    static func dismantleNSView(_ view: FlightView, coordinator: ()) { view.painter.stop() }
}

/// The view that the flight is painted in. It is only to look at: the slider under it gets the clicks.
final class FlightView: NSView {
    let painter = FlightPainter { NotificationCenter.default.post(name: .skySwells, object: nil) }
    /// Whether its window is behind others, as far as the system told.
    private var isBehind = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not from a file") }

    override func makeBackingLayer() -> CALayer { painter.layer }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        painter.fit(bounds.size, scale: window?.backingScaleFactor ?? 2)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self)
        if let window {
            NotificationCenter.default.addObserver(self, selector: #selector(windowMoved), name: NSWindow.didChangeOcclusionStateNotification, object: window)
            needsLayout = true
        }
        isBehind = false
        look()
    }

    @objc private func windowMoved() {
        isBehind = window?.occlusionState.contains(.visible) == false
        look()
    }

    /// Another screen can have finer dots, or coarser ones.
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsLayout = true
    }

    // A page that isn't in front is hidden, and stays as it was.
    override func viewDidHide() { super.viewDidHide(); look() }
    override func viewDidUnhide() { super.viewDidUnhide(); look() }

    /// Where nobody can see it, there is nobody to paint for.
    private func look() { painter.see(window != nil && !isBehind && !isHiddenOrHasHiddenAncestor) }
}

/// Paints the flight on the graphics chip, a picture for each one of the screen, from a thread of its own. Some time after
/// the last change it comes to rest, and costs nothing until somebody touches it again.
nonisolated final class FlightPainter: NSObject, CAMetalDisplayLinkDelegate, @unchecked Sendable {
    struct Scene: Equatable, Sendable {
        /// How far the flight is at each level.
        var stages: [Double] = []
        /// Where the light should be, from 0 at the first level to 1 at the last.
        var goal = 0.0
        var isHeld = false
        var isNight = true
        /// Whether the pointer is on it. As long as it is, nothing comes to rest.
        var isOver = false
        /// Whether nothing moves by itself: for a picture, or for whoever wants that.
        var isStill = false
    }

    /// The room that the picture has around the window, for what comes out of that.
    static let room = NSEdgeInsets(top: 100, left: 90, bottom: 80, right: 90)

    /// Where the first and the last level are across a window of this size.
    static func ends(_ window: CGSize) -> (from: CGFloat, to: CGFloat) { (24 * window.height / 116, window.width - 66 * window.height / 116) }

    private struct Frame {
        var edges = SIMD4<Float>.zero, window = SIMD4<Float>.zero, place = SIMD4<Float>.zero, moment = SIMD4<Float>.zero
        var way = SIMD4<Float>.zero, clock = SIMD4<Float>.zero
        var stops = (SIMD4<Float>.zero, SIMD4<Float>.zero, SIMD4<Float>.zero, SIMD4<Float>.zero, SIMD4<Float>.zero, SIMD4<Float>.zero, SIMD4<Float>.zero)
    }

    let layer = CAMetalLayer()
    private let arrives: @MainActor @Sendable () -> Void

    // All of this is only touched on the painters' thread.
    private var scene = Scene()
    private var flight = EffortFlight(at: 0)
    private var scale = 2.0
    private var isSeen = false
    private var link: CAMetalDisplayLink?
    private var lastAt: Double?
    private var restsAt = 0.0
    /// How fast what always moves does so: 1, or 0 at rest.
    private var pace = 1.0
    /// How far everything has turned by now, and the seconds that stars twinkle by.
    private var turned = FlightPainter.stillTurn, seconds = 21.0

    private static let stillTurn = 20.0
    /// How long it goes on after the last change.
    private static let patience = 12.0

    /// `arrives` is called each time that the light comes to the end.
    init(arrives: @escaping @MainActor @Sendable () -> Void) {
        self.arrives = arrives
        super.init()
        layer.device = Self.device
        layer.pixelFormat = .bgra8Unorm
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer.isOpaque = false
        layer.framebufferOnly = true
        layer.contentsGravity = .resize
        layer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
    }

    func show(_ scene: Scene) {
        PaintThread.shared.run { [self] in
            guard scene != self.scene else { return }
            // Other levels, or the first ones: the light is there at once.
            if scene.stages != self.scene.stages || scene.isStill {
                flight = EffortFlight(at: scene.goal)
                if scene.isStill { (turned, seconds) = (Self.stillTurn, 21) }
            }
            self.scene = scene
            goOn()
        }
    }

    func fit(_ size: CGSize, scale: CGFloat) {
        guard size.width >= 1, size.height >= 1 else { return }
        let pixels = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        PaintThread.shared.run { [self] in
            guard pixels != layer.drawableSize else { return }
            self.scale = scale
            layer.drawableSize = pixels
            goOn()
        }
    }

    func see(_ isSeen: Bool) {
        PaintThread.shared.run { [self] in
            guard isSeen != self.isSeen else { return }
            self.isSeen = isSeen
            goOn()
        }
    }

    func stop() {
        PaintThread.shared.run { [self] in
            isSeen = false
            link?.invalidate()
            link = nil
        }
    }

    /// Gets all that paints ready, so that the first one doesn't have to wait for that.
    static func warmUp() { PaintThread.shared.run { _ = pipeline } }

    // MARK: On the painters' thread

    /// Paints from now on, or once if nothing moves.
    private func goOn() {
        guard !scene.stages.isEmpty, layer.drawableSize.width > 1 else { return }
        restsAt = CACurrentMediaTime() + Self.patience
        if scene.isStill {
            link?.isPaused = true
            if let drawable = layer.nextDrawable() { paint(on: drawable) }
            return
        }
        if link == nil, isSeen {
            let made = CAMetalDisplayLink(metalLayer: layer)
            made.delegate = self
            made.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            made.add(to: .current, forMode: .default)
            link = made
        }
        if link?.isPaused == isSeen { lastAt = nil }
        link?.isPaused = !isSeen
    }

    func metalDisplayLink(_ link: CAMetalDisplayLink, needsUpdate update: CAMetalDisplayLink.Update) {
        let at = update.targetPresentationTimestamp, passed = lastAt.map { min(0.05, max(0, at - $0)) } ?? 1 / 60
        lastAt = at
        if flight.fly(to: scene.goal, isHeld: scene.isHeld, for: passed) { DispatchQueue.main.async { [arrives] in arrives() } }
        let isAwake = scene.isOver || scene.isHeld || at < restsAt
        pace += ((isAwake ? 1 : 0) - pace) * (1 - exp(-passed * (isAwake ? 6 : 1.8)))
        let far = min(1, max(0, stage / 4))
        turned += passed * pace * (0.7 + 1.2 * far)
        seconds += passed * pace
        paint(on: update.drawable)
        if !isAwake, pace < 0.01, flight.isThere(scene.goal) {
            (pace, lastAt) = (0, nil)
            link.isPaused = true
        }
    }

    private var stage: Double { EffortFlight.stage(at: flight.place, among: scene.stages) }

    private func paint(on drawable: any CAMetalDrawable) {
        guard let pipeline = Self.pipeline, let buffer = Self.queue?.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        var frame = frame(in: CGSize(width: Double(drawable.texture.width) / scale, height: Double(drawable.texture.height) / scale))
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&frame, length: MemoryLayout<Frame>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }

    private func frame(in size: CGSize) -> Frame {
        let room = Self.room, stages = Array(scene.stages.prefix(7))
        let window = CGRect(x: room.left, y: room.top, width: max(1, size.width - room.left - room.right), height: max(1, size.height - room.top - room.bottom))
        let ends = Self.ends(window.size)
        func across(_ place: Double) -> Double { window.minX + ends.from + (ends.to - ends.from) * place }
        /// Where the flight has come as far as this. All levels are as far from each other, however much is between them.
        func place(of stage: Double) -> Double {
            guard let next = stages.firstIndex(where: { $0 > stage }), next > 0 else { return stages.first.map { $0 > stage } == true ? 0 : 1 }
            let share = (stage - stages[next - 1]) / (stages[next] - stages[next - 1])
            return (Double(next - 1) + share) / Double(stages.count - 1)
        }
        func four(_ a: Double, _ b: Double, _ c: Double = 0, _ d: Double = 0) -> SIMD4<Float> { SIMD4(Float(a), Float(b), Float(c), Float(d)) }
        var frame = Frame()
        frame.edges = four(size.width, size.height, 34, 34)
        frame.window = four(window.minX, window.minY, window.maxX, window.maxY)
        frame.place = four(19, scale, across(flight.place), stage)
        frame.moment = four(min(3, max(-3, flight.speed)), scene.isNight ? 1 : 0, flight.arrived, turned)
        let climbs = across(place(of: 0))
        frame.way = four(across(0), across(1), climbs, max(climbs + 1, across(place(of: 1))))
        frame.clock = four(seconds, Double(stages.count))
        withUnsafeMutableBytes(of: &frame.stops) { all in
            let stops = all.bindMemory(to: SIMD4<Float>.self)
            for (index, stage) in stages.enumerated() { stops[index] = four(across(stages.count > 1 ? Double(index) / Double(stages.count - 1) : 1), stage) }
        }
        return frame
    }

    // MARK: What all of them paint with

    private static let device = MTLCreateSystemDefaultDevice()
    private static let queue = device?.makeCommandQueue()
    /// Nil on a computer without a graphics chip. The slider works there too, and only has less to look at.
    private static let pipeline: (any MTLRenderPipelineState)? = {
        guard let device, let source = Bundled.data("shaders/flight.metal").flatMap({ String(data: $0, encoding: .utf8) }),
              let library = try? device.makeLibrary(source: source, options: nil) else { return nil }
        let plan = MTLRenderPipelineDescriptor()
        plan.vertexFunction = library.makeFunction(name: "whole")
        plan.fragmentFunction = library.makeFunction(name: "flight")
        plan.colorAttachments[0].pixelFormat = .bgra8Unorm
        return try? device.makeRenderPipelineState(descriptor: plan)
    }()
}

/// A thread that keeps in step with the screen, whatever the app itself is busy with.
nonisolated private final class PaintThread: Thread, @unchecked Sendable {
    static let shared = PaintThread()
    private let isReady: DispatchSemaphore
    private var loop: CFRunLoop?

    override private init() {
        isReady = DispatchSemaphore(value: 0)
        super.init()
        name = "starfen.flight"
        qualityOfService = .userInteractive
        start()
        isReady.wait()
    }

    override func main() {
        loop = CFRunLoopGetCurrent()
        // Without anything in it, the loop would be over at once.
        RunLoop.current.add(NSMachPort(), forMode: .default)
        isReady.signal()
        while true { autoreleasepool { _ = RunLoop.current.run(mode: .default, before: .distantFuture) } }
    }

    func run(_ work: @escaping @Sendable () -> Void) {
        CFRunLoopPerformBlock(loop, CFRunLoopMode.defaultMode.rawValue, work)
        CFRunLoopWakeUp(loop)
    }
}
