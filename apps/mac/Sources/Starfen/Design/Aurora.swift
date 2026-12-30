import AppKit
import Metal
import QuartzCore
import SwiftUI
import os

/// Which lights a sky has: each band is two colors, how far down it hangs, and how strong it is.
enum AuroraPalette: String, Sendable {
    case sky, work, fen, files, ask, all

    typealias Band = (low: Light, high: Light, y: Double, strength: Double)

    /// By day the light is pale, and what tells one place from another is its color alone: each keeps to its own.
    func bands(_ sky: Sky) -> [Band] {
        switch (self, sky) {
        case (.sky, _): [(.green, .glacier, 0.50, 1.0), (.violet, .pink, 0.34, 0.75), (.glacier, .violet, 0.66, 0.6)]
        case (.work, .night): [(.green, .glacier, 0.30, 0.9), (.glacier, .green, 0.52, 0.5), (.violet, .glacier, 0.16, 0.35)]
        case (.work, .day): [(.green, .green, 0.32, 1.0), (.green, .glacier, 0.54, 0.75), (.glacier, .green, 0.16, 0.5)]
        case (.fen, .night): [(.violet, .pink, 0.30, 0.95), (.pink, .violet, 0.52, 0.5), (.glacier, .violet, 0.16, 0.4)]
        case (.fen, .day): [(.violet, .pink, 0.32, 1.0), (.pink, .violet, 0.54, 0.75), (.pink, .pink, 0.16, 0.5)]
        case (.files, .night): [(.glacier, .violet, 0.30, 0.9), (.green, .glacier, 0.54, 0.45), (.violet, .glacier, 0.16, 0.4)]
        case (.files, .day): [(.glacier, .glacier, 0.32, 1.0), (.glacier, .violet, 0.54, 0.7), (.glacier, .glacier, 0.16, 0.6)]
        case (.ask, _): [(.ember, .pink, 0.30, 0.8), (.violet, .ember, 0.5, 0.4)]
        case (.all, _): [(.green, .glacier, 0.62, 0.9), (.violet, .pink, 0.40, 0.8), (.glacier, .violet, 0.22, 0.6), (.pink, .violet, 0.8, 0.45)]
        }
    }
}

/// The aurora: curtains of light behind everything. It is the light source of the interface.
struct Aurora: View {
    var palette: AuroraPalette = .sky
    /// A fixed moment, for pictures that should come out the same each time.
    var frozenAt: Double?

    @Environment(\.theme) private var theme
    @AuroraHere private var strength
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.stillSky) private var stillSky
    @Environment(\.isPicture) private var isPicture
    @Environment(\.isResting) private var isResting

    var body: some View {
        AuroraLight(
            bands: palette.bands(theme.sky).map(AuroraPainter.Band.init), strength: strength,
            stillAt: frozenAt ?? (reduceMotion || stillSky ? Self.stillMoment : nil), isPicture: isPicture, isPaused: isResting
        )
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The moment that a sky shows which holds still from the beginning.
    static let stillMoment = 21.0
}

private struct AuroraLight: NSViewRepresentable {
    let bands: [AuroraPainter.Band]
    let strength: Double
    let stillAt: Double?
    let isPicture: Bool
    let isPaused: Bool

    func makeNSView(context: Context) -> AuroraView { AuroraView() }

    func updateNSView(_ view: AuroraView, context: Context) {
        view.painter.show(bands, strength: strength, stillAt: stillAt, isPicture: isPicture, isPaused: isPaused)
    }

    static func dismantleNSView(_ view: AuroraView, coordinator: ()) { view.painter.stop() }
}

/// Lets every sky come to rest where it is. For each of its pictures the system puts the whole window together anew, and that
/// is wasted once nobody has touched the Mac for a while, and too much while it saves power.
enum SkyRest {
    static var isAlone = false { didSet { tell(oldValue || savesPower) } }
    static var savesPower = ProcessInfo.processInfo.isLowPowerModeEnabled {
        didSet {
            tell(isAlone || oldValue)
            if savesPower != oldValue { NotificationCenter.default.post(name: .lightsPace, object: nil) }
        }
    }
    static var isOn: Bool { isAlone || savesPower }

    private static func tell(_ was: Bool) {
        if isOn != was { NotificationCenter.default.post(name: .skyRests, object: nil) }
    }
}

/// The view that the aurora is painted in. It does nothing itself: the painter works beside the app.
private final class AuroraView: NSView {
    let painter = AuroraPainter()

    init() {
        super.init(frame: .zero)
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
        guard let window else { return painter.see(false) }
        NotificationCenter.default.addObserver(self, selector: #selector(seen), name: NSWindow.didChangeOcclusionStateNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(swells), name: .skySwells, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(rests), name: .skyRests, object: nil)
        needsLayout = true
        painter.rest(SkyRest.isOn, atOnce: true)
        painter.see(true)
    }

    @objc private func swells() { painter.swell() }
    @objc private func rests() { painter.rest(SkyRest.isOn) }

    /// Behind other windows there is nobody to paint for.
    @objc private func seen() { painter.see(window?.occlusionState.contains(.visible) ?? false) }
}

/// Paints the sky on the graphics chip, from a thread of its own: it goes on evenly whatever the app is busy
/// with, and costs the app nothing.
nonisolated final class AuroraPainter: @unchecked Sendable {
    /// One band of light, as the shader takes it.
    struct Band: Equatable {
        var low: SIMD4<Float>
        var high: SIMD4<Float>
        /// How far down it hangs, and how strong it is.
        var place: SIMD4<Float>

        static let none = Band(low: .zero, high: .zero, place: .zero)

        /// Part of the way to another one.
        func toward(_ other: Band, _ share: Float) -> Band {
            // Light that comes or goes keeps its color and its place, and only its strength changes.
            let from = place.y == 0 ? Band(low: other.low, high: other.high, place: SIMD4(other.place.x, 0, 0, 0)) : self
            let to = other.place.y == 0 ? Band(low: low, high: high, place: SIMD4(place.x, 0, 0, 0)) : other
            return Band(low: from.low + (to.low - from.low) * share, high: from.high + (to.high - from.high) * share, place: from.place + (to.place - from.place) * share)
        }
    }

    private struct Uniforms {
        var bands: (Band, Band, Band, Band)
        var size: SIMD2<Float>
        var time: Float
        var strength: Float
    }

    let layer = CAMetalLayer()
    private let queue = DispatchQueue(label: "starfen.sky", qos: .userInitiated)

    // All of this is only touched on the queue.
    private var from: [Band] = []
    private var to: [Band] = []
    private var changedAt = -Double.infinity
    private var swelledAt = -Double.infinity
    private var strength = 0.0
    /// How strong it is on the screen. It goes after what is set, so fast that a hand on the slider doesn't feel it.
    private var lit = 0.0
    private var size = CGSize.zero
    private var time = latest.withLock { $0 }
    private var lastAt: Double?
    private var isStill = false
    private var isPaused = false
    private var rests = false
    /// How much of its usual pace the drift has: it comes to rest softly, and goes on so.
    private var drift = 1.0
    private var isSeen = false
    private var timer: DispatchSourceTimer?
    private var pace = 0.0

    /// Where the sky is that was painted last. One that comes over it goes on from there, so that nobody sees them change places.
    private static let latest = OSAllocatedUnfairLock(initialState: Date().timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600))

    /// How often it is painted while it drifts, and while it turns from one place's light to another's.
    private static let drifts = 20.0, turns = 60.0
    /// How long that turn takes.
    private static let turn = 0.9

    init() {
        layer.device = Self.kit?.queue.device
        layer.pixelFormat = .rgba16Float
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer.isOpaque = false
        layer.framebufferOnly = true
        layer.contentsGravity = .resize
        layer.magnificationFilter = .linear
        // A picture that isn't taken by the screen must not hold up the ones after it.
        layer.allowsNextDrawableTimeout = true
        layer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
    }

    /// One that is to hold still shows that moment if it only begins, and otherwise comes to rest where it is. Its colors
    /// still turn softly into those of another place, unless a picture is taken.
    func show(_ bands: [Band], strength: Double, stillAt: Double?, isPicture: Bool, isPaused: Bool) {
        queue.async { [self] in
            let bands = (bands + [.none, .none, .none, .none]).prefix(4).map { $0 }
            if to.isEmpty, let stillAt { (time, drift) = (stillAt, 0) }
            if to.isEmpty || isPicture {
                (from, to, lit) = (bands, bands, strength)
            } else if to != bands {
                from = now()
                to = bands
                changedAt = CACurrentMediaTime()
            }
            (self.strength, self.isStill, self.isPaused) = (strength, stillAt != nil, isPaused)
            goOn(paints: true)
        }
    }

    /// Light has no edges to keep sharp, so it is painted small and stretched over whatever it has.
    func fit(_ size: CGSize, scale: CGFloat) {
        guard size.width >= 1, size.height >= 1 else { return }
        let small = CGSize(width: max(64, (size.width * scale / 4).rounded()), height: max(48, (size.height * scale / 4).rounded()))
        queue.async { [self] in
            guard small != self.size else { return }
            self.size = small
            layer.drawableSize = small
            goOn(paints: true)
        }
    }

    func see(_ isSeen: Bool) {
        queue.async { [self] in
            self.isSeen = isSeen
            goOn(paints: isSeen)
        }
    }

    func stop() { see(false) }

    func rest(_ rests: Bool, atOnce: Bool = false) {
        queue.async { [self] in
            self.rests = rests
            if atOnce { drift = rests || isStill ? 0 : 1 }
            goOn(paints: false)
        }
    }

    /// All of it lights up at once, and settles again.
    func swell() {
        queue.async { [self] in
            guard isSeen, !isPaused, !isStill else { return }
            swelledAt = CACurrentMediaTime()
            goOn(paints: true)
        }
    }

    // MARK: On the queue

    /// How much it is lit up beyond its usual light, from 1 down to 0.
    private var swollen: Double {
        let share = exp(-1.5 * (CACurrentMediaTime() - swelledAt))
        return share > 0.01 ? share : 0
    }

    /// The lights at this moment, on their way from one place's to another's.
    private func now() -> [Band] {
        let share = Float(min(1, max(0, (CACurrentMediaTime() - changedAt) / Self.turn)))
        let eased = share * share * (3 - 2 * share)
        return zip(from, to).map { $0.toward($1, eased) }
    }

    private func goOn(paints: Bool) {
        if paints { paint() }
        let isTurning = CACurrentMediaTime() - changedAt < Self.turn || swollen > 0 || lit != strength
        let isAtRest = isPaused || (rests || isStill) && drift == 0
        let pace = !isSeen ? 0 : isTurning ? Self.turns : isAtRest ? 0 : Self.drifts
        guard pace != self.pace else { return }
        self.pace = pace
        timer?.cancel()
        timer = nil
        lastAt = nil
        guard pace > 0 else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1 / pace, repeating: 1 / pace, leeway: .milliseconds(2))
        timer.setEventHandler { [weak self] in
            self?.tick()
            self?.goOn(paints: true)
        }
        self.timer = timer
        timer.resume()
    }

    /// The sky's own time stands still while nobody looks, and goes on from there afterwards.
    private func tick() {
        let at = CACurrentMediaTime()
        let passed = min(0.2, at - (lastAt ?? at))
        lit += (strength - lit) * (1 - exp(-passed / 0.09))
        if abs(strength - lit) < 0.002 { lit = strength }
        if passed > 0, !isPaused {
            drift = min(1, max(0, drift + (rests || isStill ? -passed / 3 : passed / 1.5)))
            time += passed * (drift * drift * (3 - 2 * drift) + 5 * swollen)
            Self.latest.withLock { [time] in $0 = time }
        }
        lastAt = at
    }

    private func paint() {
        guard isSeen || isStill, size.width > 0, to.count == 4, let kit = Self.kit else { return }
        // Without a pool of its own the screen's pictures would pile up here.
        autoreleasepool {
            guard let drawable = layer.nextDrawable(), let buffer = kit.queue.makeCommandBuffer() else { return }
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = drawable.texture
            pass.colorAttachments[0].loadAction = .dontCare
            pass.colorAttachments[0].storeAction = .store
            guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
            let bands = now()
            var uniforms = Uniforms(
                bands: (bands[0], bands[1], bands[2], bands[3]), size: SIMD2(300, Float(max(60, 300 * size.height / size.width))),
                time: Float(time), strength: Float(lit * (1 + 1.15 * swollen))
            )
            encoder.setRenderPipelineState(kit.pipeline)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
            buffer.present(drawable)
            buffer.commit()
        }
    }

    /// What all skies are painted with. Without a graphics chip there is no aurora, and the sky is plain.
    private static let kit: (queue: any MTLCommandQueue, pipeline: any MTLRenderPipelineState)? = {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: shader, options: nil) else { return nil }
        let plan = MTLRenderPipelineDescriptor()
        plan.vertexFunction = library.makeFunction(name: "whole")
        plan.fragmentFunction = library.makeFunction(name: "aurora")
        plan.colorAttachments[0].pixelFormat = .rgba16Float
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: plan) else { return nil }
        return (queue, pipeline)
    }()

    /// The curtains, as the design draws them in a room 300 wide. Each is a row of rays that hang from a line
    /// that waves: thin light above, the bright hem below. All of it is a little soft, and deeper in color.
    private static let shader = """
        #include <metal_stdlib>
        using namespace metal;

        struct Band { float4 low, high, place; };
        struct Sky { Band bands[4]; float2 size; float time, strength; };
        struct Corner { float4 position [[position]]; float2 at; };

        vertex Corner whole(uint id [[vertex_id]]) {
            float2 at = float2(id & 1, id >> 1) * 2;
            return { float4(at.x * 2 - 1, 1 - at.y * 2, 0, 1), at };
        }

        // One ray from top to bottom, by how far down it is.
        static float4 ray(float t, float3 low, float3 high) {
            if (t <= 0 || t >= 1) return 0;
            if (t < 0.45) return float4(high, 1) * (0.28 * t / 0.45);
            if (t < 0.8) { float s = (t - 0.45) / 0.35; return float4(mix(high, low, s), 1) * mix(0.28, 0.8, s); }
            if (t < 0.9) return float4(low, 1) * mix(0.8, 1.0, (t - 0.8) / 0.1);
            return float4(low, 1) * (1 - (t - 0.9) / 0.1);
        }

        fragment float4 aurora(Corner in [[stage_in]], constant Sky &sky [[buffer(0)]]) {
            float2 at = in.at * sky.size;
            float time = sky.time, high = sky.size.y;
            float4 light = 0;
            for (int i = 0; i < 4; i++) {
                constant Band &band = sky.bands[i];
                if (band.place.y <= 0) continue;
                float wave = 1.4 + i * 0.9, phase = i * 2.1 + 1.3;
                float u = at.x / 300;
                float top = high * (band.place.x + 0.13 * sin(u * wave * 3.1 + time * 0.23 + phase) + 0.06 * sin(u * 9.2 - time * 0.31 + phase * 2));
                float shine = 0.5 + 0.5 * sin(u * 46 + time * 0.9 + phase) * sin(u * 17 - time * 0.4 + phase);
                float tall = high * (0.34 + 0.2 * sin(u * 5.3 + time * 0.17 + phase * 1.7));
                float4 sum = 0;
                for (int k = -3; k <= 3; k++) {
                    float weight = exp(-0.5 * k * k / 2.25) / 3.7397;
                    sum += weight * ray((at.y + k - top + tall) / (tall * 1.12), band.low.rgb, band.high.rgb);
                }
                light += sum * band.place.y * (0.34 + 0.66 * shine * shine) * 1.1;
            }
            light = min(light, 1);
            float gray = dot(light.rgb, float3(0.2126, 0.7152, 0.0722));
            light.rgb = clamp(mix(float3(gray), light.rgb, 1.45), 0, light.a);
            return light * sky.strength;
        }
        """
}

extension AuroraPainter.Band {
    init(_ band: AuroraPalette.Band) {
        func color(_ light: Light) -> SIMD4<Float> {
            let (red, green, blue) = light.parts
            return SIMD4(Float(red), Float(green), Float(blue), 1)
        }
        self.init(low: color(band.low), high: color(band.high), place: SIMD4(Float(band.y), Float(band.strength), 0, 0))
    }
}

/// The sky behind a whole window: the aurora over all of it, as the light of the place. Towards the
/// bottom the sky's own color comes over it, so that what is read there stays calm.
struct SkyBackdrop: View {
    var palette: AuroraPalette = .work
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack {
            theme.windowBackground
            Aurora(palette: palette)
            LinearGradient(
                stops: [
                    .init(color: theme.base.opacity(0), location: 0),
                    .init(color: theme.base.opacity(0.35), location: 0.46),
                    .init(color: theme.base.opacity(0.72), location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            )
        }
        .allowsHitTesting(false)
    }
}

/// Stars: only at night.
struct Stars: View {
    @Environment(\.theme) private var theme

    var body: some View {
        Canvas { context, size in
            var seed: UInt64 = 7
            func next() -> Double {
                seed = (seed * 16807) % 2_147_483_647
                return Double(seed) / 2_147_483_647
            }
            let tints = [Color.white, Color(hex: 0xCFE9FF), Color(hex: 0xE6DCFF)]
            // The same 150 stars on every 560 points, as in the design.
            var stars: [(CGFloat, Double, Double, Double)] = []
            for _ in 0..<150 {
                let radius = next() * 1.1 + 0.25
                let alpha = next() * 0.7 + 0.15
                stars.append((radius, alpha, next() * 560, next() * 560))
            }
            var top = 0.0
            while top < size.height {
                var left = 0.0
                while left < size.width {
                    for (index, star) in stars.enumerated() {
                        let spot = CGRect(x: left + star.2 - star.0, y: top + star.3 - star.0, width: star.0 * 2, height: star.0 * 2)
                        context.fill(Path(ellipseIn: spot), with: .color(tints[index % 3].opacity(star.1)))
                    }
                    left += 560
                }
                top += 560
            }
        }
        .opacity(theme.sky == .night ? 0.8 : 0)
        .allowsHitTesting(false)
    }
}

extension Notification.Name {
    /// Something great just happened in the window: its sky lights up for a moment.
    static let skySwells = Notification.Name("starfen.skySwells")
    static let skyRests = Notification.Name("starfen.skyRests")
}

private struct StillSkyKey: EnvironmentKey {
    static let defaultValue = false
}

private struct IsPictureKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Whether the sky holds still, and the lights with it, because the user wants that. All else moves as ever.
    var stillSky: Bool {
        get { self[StillSkyKey.self] }
        set { self[StillSkyKey.self] = newValue }
    }

    /// Whether a picture is taken. Then nothing is on its way anywhere: all of it is there at once.
    var isPicture: Bool {
        get { self[IsPictureKey.self] }
        set { self[IsPictureKey.self] = newValue }
    }
}
