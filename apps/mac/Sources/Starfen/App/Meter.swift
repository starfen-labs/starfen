import AppKit
import QuartzCore

/// Tells how far the start of the app is, counted from the moment that the system made its process. Only a run that is a
/// try prints it.
enum Marks {
    private static let isOn = Launch.current.selfie != nil

    private static let began: Date = {
        var about = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
        var name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&name, 4, &about, &size, nil, 0) == 0 else { return Date() }
        let at = about.kp_proc.p_starttime
        return Date(timeIntervalSince1970: Double(at.tv_sec) + Double(at.tv_usec) / 1_000_000)
    }()

    static func reached(_ what: String) {
        if isOn { print("start: \(Int(Date().timeIntervalSince(began) * 1000)) ms \(what)") }
    }
}

/// Measures how smooth the app is while a probe uses it. What a hand feels as a stutter is a turn of the
/// main run loop that takes longer than a picture on the screen does.
final class Meter: NSObject {
    static let shared = Meter()

    private var name = ""
    /// How long each turn took, and when it began.
    private var turns: [(at: Double, long: Double)] = []
    private var wokeAt: CFTimeInterval?
    private var beganAt: CFTimeInterval = 0
    private var workedBefore = 0.0
    private var observers: [CFRunLoopObserver] = []
    /// When the app got to each picture of the screen: what is missing in between are the pictures that it was late for.
    private var pictures: [Double] = []
    private var link: CADisplayLink?

    func begin(_ name: String) {
        end()
        (self.name, turns, pictures) = (name, [], [])
        link = NSScreen.main?.displayLink(target: self, selector: #selector(see))
        link?.add(to: .main, forMode: .common)
        (beganAt, workedBefore) = (CACurrentMediaTime(), Self.worked)
        // It begins in the middle of a turn: what the next step does at once belongs to it.
        wokeAt = beganAt
        // First of all after the loop wakes, and last of all before it sleeps: what is drawn is in between.
        watch(.afterWaiting, order: .min) { $0.wokeAt = CACurrentMediaTime() }
        watch(.beforeWaiting, order: .max) { meter in
            guard let woke = meter.wokeAt else { return }
            meter.turns.append((woke - meter.beganAt, CACurrentMediaTime() - woke))
            meter.wokeAt = nil
        }
    }

    /// Tells what was measured since it began, if anything was.
    func end() {
        guard !observers.isEmpty else { return }
        observers.forEach { CFRunLoopRemoveObserver(CFRunLoopGetMain(), $0, .commonModes) }
        observers = []
        // While the display sleeps, a picture lasts no time at all, and nothing can be counted in those.
        let time = CACurrentMediaTime() - beganAt, every = link.flatMap { $0.duration > 0 ? $0.duration : nil } ?? 1 / 60.0
        link?.invalidate()
        link = nil
        if let wokeAt { turns.append((wokeAt - beganAt, CACurrentMediaTime() - wokeAt)) }
        let longest = turns.sorted { $0.long > $1.long }
        let over = { (limit: Double) in self.turns.count { $0.long * 1000 > limit } }
        let part = { (seconds: Double) in "\((seconds / time * 1000).rounded() / 10) %" }
        print("""
            meter \(name): \((time * 10).rounded() / 10) s · main thread \(part(turns.reduce(0) { $0 + $1.long })) · all threads \(part(Self.worked - workedBefore)) \
            · \(turns.count) turns, over 8 ms \(over(8)), over 16 ms \(over(16.7)), over 33 ms \(over(33.4)) \
            · longest \(longest.prefix(3).map { "\(Int(($0.long * 1000).rounded()))" }.joined(separator: ", ")) ms
            """)
        // What an eye sees of it: the pictures that didn't come in time, one after the other or at once.
        var late: [Int] = []
        for (one, next) in zip(pictures, pictures.dropFirst()) where next - one > every * 1.5 { late.append(Int(((next - one) / every).rounded()) - 1) }
        print("meter \(name): \(late.reduce(0, +)) of \(Int((time / every).rounded())) pictures late, at most \(late.max() ?? 0) at once")
        // Where the time went that anyone can feel: when each such turn began, and how long it was.
        let felt = turns.filter { $0.long > 0.012 }.prefix(14).map { "\(Int(($0.long * 1000).rounded())) at \((($0.at) * 100).rounded() / 100)" }
        if felt.count > 1 { print("meter \(name): \(felt.joined(separator: " · "))") }
    }

    @objc private func see(_ link: CADisplayLink) { pictures.append(CACurrentMediaTime()) }

    private func watch(_ moment: CFRunLoopActivity, order: CFIndex, _ then: @escaping (Meter) -> Void) {
        guard let observer = CFRunLoopObserverCreateWithHandler(nil, moment.rawValue, true, order, { [weak self] _, _ in
            MainActor.assumeIsolated { if let self { then(self) } }
        }) else { return }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        observers.append(observer)
    }

    /// How many seconds the processors spent on this app so far, on all of its threads.
    private static var worked: Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return [usage.ru_utime, usage.ru_stime].reduce(0) { $0 + Double($1.tv_sec) + Double($1.tv_usec) / 1_000_000 }
    }
}

/// Looks after each turn whether all is there that is in sight, while a probe uses the app: a talk must never be blank.
final class Blanks {
    static let shared = Blanks()

    private var observer: CFRunLoopObserver?
    private var found: [Int] = []
    private var turns = 0

    func begin(in window: NSWindow) {
        (found, turns) = ([], 0)
        guard observer == nil else { return }
        // After what was drawn in this turn went to the screen.
        observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, .max) { [weak self, weak window] _, _ in
            MainActor.assumeIsolated {
                guard let self, let window else { return }
                self.turns += 1
                let blanks = InSight.blanks(in: window)
                if blanks > 0 { self.found.append(blanks) }
            }
        }
        observer.map { CFRunLoopAddObserver(CFRunLoopGetMain(), $0, .commonModes) }
    }

    func end() {
        observer.map { CFRunLoopRemoveObserver(CFRunLoopGetMain(), $0, .commonModes) }
        observer = nil
        print("blanks: in \(found.count) of \(turns) turns\(found.max().map { ", \($0) parts at most" } ?? "")")
    }
}

/// Counts which layers are painted again while a probe uses the app, and how long that takes: a layer that is
/// painted for every picture on the screen is what makes the app heavy.
final class Painter {
    static let shared = Painter()

    private var painted: [ObjectIdentifier: (times: Int, seconds: Double, most: Double, path: String)] = [:]
    private var isOn = false

    func begin() {
        painted = [:]
        guard !isOn else { return }
        isOn = true
        // Those that the graphics chip paints have a way of their own.
        let own = NSClassFromString("RBLayer").flatMap { $0 as? CALayer.Type }
        watch(CALayer.self)
        if let own, own.instanceMethod(for: #selector(CALayer.display)) != CALayer.instanceMethod(for: #selector(CALayer.display)) { watch(own) }
    }

    private func watch(_ kind: CALayer.Type) {
        let name = #selector(CALayer.display)
        guard let method = class_getInstanceMethod(kind, name) else { return }
        typealias Display = @convention(c) (CALayer, Selector) -> Void
        let before = unsafeBitCast(method_getImplementation(method), to: Display.self)
        let block: @convention(block) (CALayer) -> Void = { layer in
            let began = CACurrentMediaTime()
            before(layer, name)
            let took = CACurrentMediaTime() - began
            // Some are painted from threads of their own, and hold nobody up.
            if Thread.isMainThread { MainActor.assumeIsolated { Painter.shared.saw(layer, took) } }
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }

    private func saw(_ layer: CALayer, _ seconds: Double) {
        var path: [String] = []
        var next: CALayer? = layer
        while let one = next, path.count < 14 {
            // Up to the page, by the names that say something.
            let name = one.delegate.map { "\(type(of: $0))" } ?? "\(type(of: one))"
            if path.isEmpty || !name.hasPrefix("Platform") { path.append("\(path.isEmpty ? "\(type(of: one))" : name) \(Int(one.bounds.width))×\(Int(one.bounds.height))") }
            next = one.superlayer
        }
        let so = painted[ObjectIdentifier(layer)] ?? (0, 0, 0, "")
        painted[ObjectIdentifier(layer)] = (so.times + 1, so.seconds + seconds, max(so.most, seconds), path.prefix(5).joined(separator: " < "))
    }

    /// Tells how the views are nested that show a window's content, down to a depth.
    static func tree(of layer: CALayer, depth: Int = 0, most: Int = 60) {
        let place = layer.frame
        print(String(repeating: "  ", count: depth) + "\(type(of: layer)) \(layer.delegate.map { "\(type(of: $0))" } ?? "–") \(Int(place.minX)),\(Int(place.minY)) \(Int(place.width))×\(Int(place.height)) · \(layer.sublayers?.count ?? 0)")
        for one in (layer.sublayers ?? []).suffix(most) { tree(of: one, depth: depth + 1, most: most) }
    }

    /// Tells what goes on moving in a window: each such layer has the system put the window together anew, picture after picture.
    static func moving(in layer: CALayer, named name: String, tellsAll: Bool = true) {
        var count = 0
        func look(at one: CALayer, _ path: [String], _ isHidden: Bool, _ isHeld: Bool, _ room: CGRect) {
            let here = path + ["\(one.delegate.map { "\(type(of: $0))" } ?? "\(type(of: one))") \(Int(one.bounds.width))×\(Int(one.bounds.height))"]
            let isHidden = isHidden || one.isHidden || one.opacity == 0, isHeld = isHeld || one.speed == 0
            for key in one.animationKeys() ?? [] {
                guard let move = one.animation(forKey: key), move.repeatCount > 1000 || move.repeatDuration > 1000 else { continue }
                let rate = move.preferredFrameRateRange, isSeen = !isHidden && !isHeld
                // One that is only scrolled away, or cut off, goes on for nobody.
                let isPast = isSeen && !one.convert(one.bounds, to: layer).intersects(room)
                count += isSeen ? 1 : 0
                guard tellsAll || isSeen else { continue }
                let what = "\((move as? CAPropertyAnimation)?.keyPath ?? key) in \((move.duration * 100).rounded() / 100) s at \(Int(rate.preferred ?? 0)) a second"
                print("moves in \(name)\(isHidden ? " out of sight" : "")\(isHeld ? " held" : "")\(isPast ? " UNSEEN" : ""): \(what) · \(here.suffix(4).reversed().joined(separator: " < "))")
            }
            let room = one.masksToBounds ? room.intersection(one.convert(one.bounds, to: layer)) : room
            for next in (one.sublayers ?? []) + (one.mask.map { [$0] } ?? []) { look(at: next, here, isHidden, isHeld, room) }
        }
        look(at: layer, [], false, false, layer.bounds)
        print("moves in \(name): \(count) without end, in sight")
    }

    /// Tells what the system has to put together on the side first, each time that a window is put together anew: whatever has
    /// a mask, a filter, or a shadow that has to find its shape. What is kept as a picture isn't among them.
    static func costs(in layer: CALayer, named name: String, most: Int = 24) {
        var found: [(why: String, path: String, points: Double)] = [], count = 0
        let window = layer.bounds
        func look(at one: CALayer, _ path: [String]) {
            guard !one.isHidden, one.opacity > 0 else { return }
            count += 1
            let here = path + ["\(one.delegate.map { "\(type(of: $0))" } ?? "\(type(of: one))") \(Int(one.bounds.width))×\(Int(one.bounds.height))"]
            var why: [String] = []
            if let mask = one.mask { why.append("mask \(type(of: mask)) \(Int(mask.bounds.width))×\(Int(mask.bounds.height))") }
            if one.shadowOpacity > 0, one.shadowPath == nil { why.append("shadow \(one.shadowRadius)") }
            if one.filters?.isEmpty == false || one.backgroundFilters?.isEmpty == false { why.append("filter") }
            if let blend = one.compositingFilter { why.append("blend \(blend)") }
            if one.opacity < 1, one.sublayers?.isEmpty == false { why.append("opacity \(one.opacity)") }
            if one.masksToBounds, one.cornerRadius > 0, one.sublayers?.isEmpty == false { why.append("corners") }
            if "\(type(of: one))".contains("Backdrop") { why.append("glass") }
            if one.shouldRasterize { why = ["kept"] }
            if !why.isEmpty {
                let seen = one.convert(one.bounds, to: layer).intersection(window)
                found.append((why.joined(separator: ", "), here.suffix(5).reversed().joined(separator: " < "), seen.isNull ? 0 : seen.width * seen.height))
            }
            guard !one.shouldRasterize else { return }
            for next in one.sublayers ?? [] { look(at: next, here) }
        }
        look(at: layer, [])
        let own = found.filter { $0.why != "kept" }
        print("costs in \(name): \(count) layers in sight, \(own.count) put together on the side, \(found.count - own.count) kept")
        for one in own.sorted(by: { $0.points > $1.points }).prefix(most) { print("costs \(Int(one.points / 1000)) thousand points, \(one.why): \(one.path)") }
    }

    /// Tells which layers hold the largest pictures, also in pages that are kept out of sight.
    static func stores(of layer: CALayer, most: Int = 16) {
        var found: [(path: String, bytes: Double, isHidden: Bool)] = []
        func look(at one: CALayer, _ path: [String], _ isHidden: Bool) {
            let here = path + ["\(type(of: one)) \(Int(one.bounds.width))×\(Int(one.bounds.height))"]
            let isHidden = isHidden || one.isHidden
            if one.contents != nil {
                found.append((here.suffix(5).reversed().joined(separator: " < "), one.bounds.width * one.bounds.height * one.contentsScale * one.contentsScale * 4, isHidden))
            }
            for next in (one.sublayers ?? []) + (one.mask.map { [$0] } ?? []) { look(at: next, here, isHidden) }
        }
        look(at: layer, [], false)
        let all = { (list: [(path: String, bytes: Double, isHidden: Bool)]) in "\(list.count), \(Int(list.reduce(0) { $0 + $1.bytes } / 1_000_000)) MB" }
        print("pictures in sight: \(all(found.filter { !$0.isHidden })) · out of sight: \(all(found.filter(\.isHidden)))")
        for one in found.sorted(by: { $0.bytes > $1.bytes }).prefix(most) {
            print("holds \((one.bytes / 100_000).rounded() / 10) MB\(one.isHidden ? " out of sight" : ""): \(one.path)")
        }
    }

    func end(most: Int = 25) {
        // One that is painted again and again waits each time until the system is done with how it was, where it is really seen.
        for one in painted.values.sorted(by: { ($0.times, $0.seconds) > ($1.times, $1.seconds) }).prefix(most) {
            print("painted \(one.times) times, \(Int(one.seconds * 1000)) ms, at most \(Int(one.most * 1000)): \(one.path)")
        }
        painted = [:]
    }
}
