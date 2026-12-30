import AppKit
import StarfenKit
import SwiftUI

/// Lets night turn into day as a faint sunrise. What the window shows stays in front as a picture, all of it changes under
/// that, and the horizon takes the picture away. It can't fade between two looks: the system's glass only shows the one it has.
struct SkyTurn: NSViewRepresentable {
    @Environment(AppModel.self) private var model

    func makeNSView(context: Context) -> Place { Place() }

    func updateNSView(_ view: Place, context: Context) {
        model.skyTurns = { [weak view, weak model] sky, turn in
            if let model, model.isSeen { view?.pass(to: sky, isCalm: model.reducesMotion) }
            turn()
        }
    }

    final class Place: NSView {
        private static let duration = 0.75
        /// What is on its way over the window. The next one takes its place, and has in it how far this one had come.
        private weak var last: CALayer?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        /// Begins at once: nothing of the horizon is in the window yet while all that is under it changes.
        func pass(to sky: Sky, isCalm: Bool) {
            // Over the whole window, with its three lights. Those would change before everything else.
            guard let window, let whole = window.contentView?.superview?.layer, let image = OwnWindow.picture(of: window) else { return }
            let all = CALayer(), old = CALayer()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            CATransaction.setCompletionBlock { all.removeFromSuperlayer() }
            all.frame = whole.bounds
            all.zPosition = 1000
            all.masksToBounds = true
            old.frame = all.bounds
            old.contents = image
            old.contentsScale = window.backingScaleFactor
            all.addSublayer(old)
            if isCalm { fade(old) } else { rise(over: old, to: sky, in: all) }
            whole.addSublayer(all)
            last?.removeFromSuperlayer()
            last = all
            CATransaction.commit()
            CATransaction.flush()
        }

        /// By day the circle grows, and what is new is in it. At dusk it goes down again, with what is old in it.
        private func rise(over old: CALayer, to sky: Sky, in all: CALayer) {
            let horizon = Horizon(size: all.bounds.size), isDay = sky == .day
            let (from, to) = isDay ? (horizon.down, horizon.up) : (horizon.up, horizon.down)
            func disc(_ colors: [CGColor], _ stops: (Double) -> [Double]) -> CAGradientLayer {
                let disc = CAGradientLayer()
                disc.type = .radial
                disc.frame = CGRect(origin: horizon.center, size: .zero).insetBy(dx: -horizon.up, dy: -horizon.up)
                (disc.startPoint, disc.endPoint) = (CGPoint(x: 0.5, y: 0.5), CGPoint(x: 1, y: 1))
                disc.colors = colors
                disc.locations = stops(to).map { $0 as NSNumber }
                let grows = CABasicAnimation(keyPath: "locations")
                grows.fromValue = stops(from).map { $0 as NSNumber }
                grows.duration = Self.duration
                grows.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0.1, 0.4, 1)
                disc.add(grows, forKey: "grows")
                return disc
            }
            let seen = CGColor(gray: 0, alpha: 1), gone = CGColor(gray: 0, alpha: 0)
            old.mask = disc(isDay ? [gone, seen] : [seen, gone], horizon.stops)
            // A little warm light goes along the edge, strongest half way.
            let warm = CGColor(red: 1, green: 0.957, blue: 0.886, alpha: 0.3), none = CGColor(red: 1, green: 0.957, blue: 0.886, alpha: 0)
            let light = disc([none, warm, none], horizon.glow)
            let glows = CAKeyframeAnimation(keyPath: "opacity")
            glows.values = [0, 0.7, 1, 0.7, 0]
            glows.duration = Self.duration
            light.opacity = 0
            light.add(glows, forKey: "glows")
            all.addSublayer(light)
        }

        /// For whoever wants little to move. It waits until what is under it has changed.
        private func fade(_ old: CALayer) {
            let fades = CAKeyframeAnimation(keyPath: "opacity")
            fades.values = [1, 1, 0]
            fades.keyTimes = [0, 0.45, 1]
            fades.duration = 0.45
            old.opacity = 0
            old.add(fades, forKey: "fades")
        }
    }
}
