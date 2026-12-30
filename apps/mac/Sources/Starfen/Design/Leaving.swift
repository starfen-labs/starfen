import Accelerate
import AppKit
import QuartzCore

/// What was in sight of a talk that is begun afresh, as it goes: light spreads out from the box, and turns the words to mist.
/// It is a picture of what was there, moved by layers alone, so that the list itself is free for what comes next.
final class Leaving {
    /// How long it takes until nothing is left of it, and when what comes next comes into sight.
    static let (seconds, gives) = (1.0, 0.46)
    /// The same for whoever wants nothing to move: it only fades.
    private static let still = 0.3

    private let layer = CALayer()
    /// What was there, once as it was and once as mist. Both drift up as they go.
    private let page = CALayer()
    private let light = CALayer()
    private let isStill: Bool
    private let size: CGSize

    /// Takes a picture of a part of a list. Nil if there is nothing to take one of.
    init?(of list: CALayer, in room: CGRect, scale: CGFloat, lights: [CGColor], isStill: Bool) {
        guard let picture = Self.picture(of: list, in: room, scale: scale), let soft = Self.soft(picture) else { return nil }
        self.isStill = isStill
        size = room.size
        layer.zPosition = 1
        layer.masksToBounds = true
        let bounds = CGRect(origin: .zero, size: size)
        layer.frame = bounds
        let words = CALayer()
        words.contents = picture
        page.addSublayer(words)
        if !isStill {
            let mist = CALayer()
            mist.contents = soft
            page.insertSublayer(mist, at: 0)
            let (full, none) = (CGColor.white, CGColor.white.copy(alpha: 0) ?? .clear)
            // From the middle of the light to its edge: behind it everything is gone, and in its edge the words turn soft.
            words.mask = ring([none, none, full], [0, 0.6, 1])
            mist.mask = ring([none, none, full, full, none], [0, 0.36, 0.72, 0.86, 1])
            let (one, other) = (lights.first ?? full, lights.last ?? full)
            // Many small steps from one color to the other: a few large ones would be seen as rings.
            let steps = 24
            let colors = (0...steps).map { step -> CGColor in
                let share = CGFloat(step) / CGFloat(steps)
                let strength = pow(sin(.pi * max(0, (share - 0.3) / 0.7)), 2)
                let color = Self.mix(one, other, smooth((share - 0.5) / 0.4))
                return color.copy(alpha: color.alpha * strength) ?? color
            }
            light.addSublayer(ring(colors, (0...steps).map { NSNumber(value: Double($0) / Double(steps)) }))
            // Nothing cuts the light off where the list ends: it is gone before that.
            light.mask = Self.edge(bounds)
            layer.addSublayer(light)
        }
        layer.insertSublayer(page, at: 0)
        for part in [page, light] + (page.sublayers ?? []) { part.frame = bounds }
    }

    func show(in place: CALayer, room: CGRect) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.frame.origin = room.origin
        place.addSublayer(layer)
        if isStill {
            fade(page, after: 0, for: Self.still)
        } else {
            fade(light, after: 0.42, for: Self.seconds - 0.46)
            fade(page, after: 0.5, for: Self.seconds - 0.5)
            let drift = CABasicAnimation(keyPath: "transform.translation.y")
            drift.toValue = -22
            drift.duration = Self.seconds
            drift.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.7, 1)
            page.add(drift, forKey: "drift")
        }
        CATransaction.commit()
        DispatchQueue.main.asyncAfter(deadline: .now() + (isStill ? Self.still : Self.seconds)) { [layer] in layer.removeFromSuperlayer() }
    }

    /// When what comes next comes into sight.
    var gives: Double { isStill ? 0.12 : Self.gives }

    /// A ring that grows from the middle of the lower edge until it is past every corner.
    private func ring(_ colors: [CGColor], _ places: [NSNumber]) -> CAGradientLayer {
        let light = CAGradientLayer()
        light.frame = CGRect(origin: .zero, size: size)
        let far = hypot(size.width / 2, size.height) / 0.6 + 60
        light.type = .radial
        light.colors = colors
        light.locations = places
        light.startPoint = CGPoint(x: 0.5, y: 1.02)
        light.endPoint = CGPoint(x: 0.5 + far / size.width, y: 1.02 + far / size.height)
        let grows = CABasicAnimation(keyPath: "endPoint")
        grows.fromValue = CGPoint(x: 0.5 + 40 / size.width, y: 1.02 + 40 / size.height)
        grows.duration = Self.seconds
        grows.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0, 0.5, 1)
        grows.fillMode = .backwards
        light.add(grows, forKey: "grows")
        return light
    }

    private func fade(_ part: CALayer, after: Double, for seconds: Double) {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.beginTime = CACurrentMediaTime() + after
        fade.duration = seconds
        fade.fillMode = .both
        fade.isRemovedOnCompletion = false
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        part.add(fade, forKey: "fade")
    }

    /// Full in the middle, and nothing at the upper edge and at both sides.
    private static func edge(_ bounds: CGRect) -> CALayer {
        let (full, none) = (CGColor.white, CGColor.white.copy(alpha: 0) ?? .clear)
        let down = CAGradientLayer()
        down.frame = bounds
        down.colors = [none, full]
        down.locations = [0, NSNumber(value: Double(min(0.6, 190 / max(1, bounds.height))))]
        let across = CAGradientLayer()
        across.frame = bounds
        across.colors = [none, full, full, none]
        across.locations = [0, 0.16, 0.84, 1]
        across.startPoint = CGPoint(x: 0, y: 0.5)
        across.endPoint = CGPoint(x: 1, y: 0.5)
        down.mask = across
        return down
    }

    private static func mix(_ one: CGColor, _ other: CGColor, _ share: CGFloat) -> CGColor {
        guard let a = one.components, let b = other.components, a.count == b.count, let space = one.colorSpace else { return one }
        return CGColor(colorSpace: space, components: zip(a, b).map { $0 + ($1 - $0) * share }) ?? one
    }

    /// What a layer shows in a part of it.
    static func picture(of layer: CALayer, in room: CGRect, scale: CGFloat) -> CGImage? {
        guard room.width > 1, room.height > 1, let context = CGContext(
            data: nil, width: Int(room.width * scale), height: Int(room.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        // The list counts from its top, and a picture from its lower edge.
        context.translateBy(x: 0, y: room.height * scale)
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -room.minX, y: -room.minY)
        // Only what is in sight is drawn: a long talk has a hundred times as much.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let away = (layer.sublayers ?? []).filter { !$0.isHidden && !$0.frame.insetBy(dx: -40, dy: -40).intersects(room) }
        away.forEach { $0.isHidden = true }
        layer.render(in: context)
        away.forEach { $0.isHidden = false }
        CATransaction.commit()
        return context.makeImage()
    }

    /// The same, as it is seen through mist. It is small: nothing in it is sharp.
    private static func soft(_ picture: CGImage) -> CGImage? {
        let (width, height) = (picture.width / 4, picture.height / 4)
        guard width > 0, height > 0, let space = picture.colorSpace,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: picture.bitmapInfo.rawValue),
              let blurred = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: picture.bitmapInfo.rawValue) else { return nil }
        context.interpolationQuality = .medium
        context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
        var from = vImage_Buffer(data: context.data, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: context.bytesPerRow)
        var to = vImage_Buffer(data: blurred.data, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: blurred.bytesPerRow)
        var ground: [UInt8] = [0, 0, 0, 0]
        guard vImageTentConvolve_ARGB8888(&from, &to, nil, 0, 0, 13, 13, &ground, vImage_Flags(kvImageBackgroundColorFill)) == kvImageNoError else { return nil }
        return blurred.makeImage()
    }
}

/// From 0 to 1, without a corner at either end.
private func smooth(_ share: CGFloat) -> CGFloat {
    let share = min(1, max(0, share))
    return share * share * (3 - 2 * share)
}
