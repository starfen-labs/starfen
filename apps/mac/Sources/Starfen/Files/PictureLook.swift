import AppKit
import ImageIO
import StarfenKit
import SwiftUI

/// A picture as it is looked at: large enough for the screen, and not larger, whatever the camera made.
struct PictureFile: Sendable {
    var image: CGImage
    /// How many points of light it really has.
    var size: CGSize
    var url: URL
    /// Whether it is several pictures that follow each other.
    var moves = false

    /// The longer side, for a pane or a window. Whoever looks closer gets the whole of it.
    nonisolated static let most = 2600

    /// Its size, as it stands at the beginning of its file: that is read at once, however large the picture is.
    nonisolated static func size(of url: URL) -> CGSize? { CGImageSourceCreateWithURL(url as CFURL, nil).flatMap(size) }

    private nonisolated static func size(in source: CGImageSource) -> CGSize? {
        guard CGImageSourceGetCount(source) > 0, let about = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = about[kCGImagePropertyPixelWidth] as? Int, let height = about[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0
        else { return nil }
        // A photo may lie on its side in the file, and says so.
        let isTurned = (about[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        return isTurned ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }

    nonisolated static func read(_ url: URL, most: Int = PictureFile.most) async -> PictureFile? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let size = size(in: source) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(most, Int(max(size.width, size.height))), kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let isGIF = (CGImageSourceGetType(source) as String?) == "com.compuserve.gif"
        return PictureFile(image: image, size: size, url: url, moves: isGIF && CGImageSourceGetCount(source) > 1)
    }

    /// One that is written as lines and shapes, drawn as large as it is looked at.
    static func drawn(_ url: URL) -> PictureFile? {
        guard let drawing = NSImage(contentsOf: url), drawing.size.width > 0, drawing.size.height > 0 else { return nil }
        let share = CGFloat(1800) / max(drawing.size.width, drawing.size.height)
        let size = CGSize(width: drawing.size.width * share, height: drawing.size.height * share)
        var room = CGRect(origin: .zero, size: size)
        return drawing.cgImage(forProposedRect: &room, context: nil, hints: nil).map { PictureFile(image: $0, size: size, url: url) }
    }
}

/// A picture without anything around it, as large as there is room. Two fingers bring it closer, and so does a double click.
struct PictureLook: NSViewRepresentable {
    /// The picture, or its small copy until it is read.
    let image: CGImage
    var file: PictureFile?
    /// How large it really is, if that is known before it is read: then it only gets sharp, and stays where it is.
    var size: CGSize?
    var margin: CGFloat = 14
    /// Lets the file itself be dragged out of here.
    var drags: URL?

    func makeNSView(context: Context) -> PictureScroll { PictureScroll() }

    func updateNSView(_ view: PictureScroll, context: Context) {
        (view.margin, view.drags) = (margin, drags)
        view.show(image, file, size ?? file?.size)
    }
}

final class PictureScroll: NSScrollView, NSDraggingSource {
    var margin: CGFloat = 14 { didSet { if margin != oldValue { fit() } } }
    var drags: URL?

    private let canvas = Canvas()
    private var file: PictureFile?
    private var own: CGSize?
    /// Whether all of it was read, for a closer look.
    private var isWhole = false
    /// Where the picture was when this was laid out last.
    private var was: CGRect?
    private var pressed: NSEvent?

    /// Holds what is in it in the middle while there is more room than it takes.
    private final class Middle: NSClipView {
        override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
            var bounds = super.constrainBoundsRect(proposed)
            guard let page = documentView else { return bounds }
            if bounds.width > page.frame.width { bounds.origin.x = (page.frame.width - bounds.width) / 2 }
            if bounds.height > page.frame.height { bounds.origin.y = (page.frame.height - bounds.height) / 2 }
            return bounds
        }
    }

    /// The picture with its shadow, and one that moves over it.
    private final class Canvas: NSView {
        let picture = CALayer()
        var moving: NSImageView?

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            layer?.masksToBounds = false
            picture.contentsGravity = .resize
            picture.cornerCurve = .continuous
            picture.masksToBounds = true
            picture.minificationFilter = .trilinear
            layer?.addSublayer(picture)
            layer?.shadowColor = .black
            layer?.shadowOpacity = 0.32
            layer?.shadowRadius = 14
            layer?.shadowOffset = CGSize(width: 0, height: -5)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not from a file") }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            picture.frame = bounds
            picture.cornerRadius = min(10, min(bounds.width, bounds.height) / 6)
            // What is clear in a picture has no edge that a shadow could fall from.
            layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: picture.cornerRadius, cornerHeight: picture.cornerRadius, transform: nil)
            moving?.frame = bounds
            CATransaction.commit()
        }
    }

    init() {
        super.init(frame: .zero)
        contentView = Middle()
        drawsBackground = false
        contentView.drawsBackground = false
        (hasVerticalScroller, hasHorizontalScroller) = (false, false)
        automaticallyAdjustsContentInsets = false
        allowsMagnification = true
        (minMagnification, maxMagnification) = (1, 10)
        documentView = canvas
        NotificationCenter.default.addObserver(self, selector: #selector(closer), name: NSScrollView.didEndLiveMagnifyNotification, object: self)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not from a file") }

    func show(_ image: CGImage, _ file: PictureFile?, _ own: CGSize?) {
        let isOther = file?.url != self.file?.url
        (self.file, self.own) = (file, own)
        guard (canvas.picture.contents as! CGImage?) !== image, !isWhole || isOther else { return }
        isWhole = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        canvas.picture.contents = image
        let isClear = ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        canvas.layer?.shadowOpacity = isClear ? 0 : 0.32
        CATransaction.commit()
        canvas.moving?.removeFromSuperview()
        canvas.moving = nil
        if let file, file.moves, let moving = NSImage(contentsOf: file.url) {
            let view = NSImageView(image: moving)
            (view.animates, view.imageScaling) = (true, .scaleAxesIndependently)
            view.wantsLayer = true
            view.layer?.cornerRadius = 10
            view.layer?.masksToBounds = true
            canvas.addSubview(view)
            canvas.moving = view
        }
        if magnification != 1, isOther { magnification = 1 }
        fit()
    }

    override func layout() {
        super.layout()
        fit()
        let now = place
        if let was, Shift.isOn, magnification == 1, abs(was.width - now.width) > 0.5, let layer = canvas.layer {
            // It gets larger or smaller on its way, as the glass around it does. It begins as it is seen, on another way too.
            let going = layer.animation(forKey: "grows") == nil ? nil : layer.presentation()?.transform
            let seen = going?.m11 ?? 1, corner = layer.anchorPoint
            let aside = going.map { $0.m41 - was.width * (0.5 - corner.x) * (1 - seen) } ?? 0
            let share = was.width * seen / now.width
            let away = CATransform3DMakeTranslation(was.midX + aside - now.midX + now.width * (0.5 - corner.x) * (1 - share), now.height * (0.5 - corner.y) * (1 - share), 0)
            let grows = CASpringAnimation(perceptualDuration: Motion.folds.response, bounce: 0)
            (grows.keyPath, grows.fromValue, grows.duration) = ("transform", CATransform3DScale(away, share, share, 1), grows.settlingDuration)
            grows.fillMode = .backwards
            layer.add(grows, forKey: "grows")
        }
        was = now
    }

    /// As large as there is room, but not so large that a small picture is only squares.
    private func fit() {
        guard let image = canvas.picture.contents as! CGImage?, bounds.width > margin * 2 + 8, bounds.height > margin * 2 + 8 else { return }
        // A small copy of a picture that isn't read yet says nothing of how large that is: most fill their room.
        let most = self.own.map { max(1, 120 / max($0.width, $0.height)) } ?? .infinity
        let own = self.own ?? CGSize(width: image.width, height: image.height)
        let share = min((bounds.width - margin * 2) / own.width, (bounds.height - margin * 2) / own.height, most)
        let size = CGSize(width: max(1, (own.width * share).rounded()), height: max(1, (own.height * share).rounded()))
        guard canvas.frame.size != size else { return }
        canvas.setFrameSize(size)
        canvas.needsLayout = true
        contentView.scroll(to: contentView.constrainBoundsRect(contentView.bounds).origin)
    }

    /// Where the picture is, in this view: what grows out of a talk goes there.
    var place: CGRect { convert(canvas.bounds, from: canvas) }

    // MARK: Closer

    @objc private func closer() {
        guard magnification > 1.15, !isWhole, let file, !file.moves, max(file.size.width, file.size.height) > CGFloat(PictureFile.most) else { return }
        isWhole = true
        Task {
            guard let whole = await Task.detached(operation: { await PictureFile.read(file.url, most: 9000) }).value, self.file?.url == file.url else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            canvas.picture.contents = whole.image
            CATransaction.commit()
        }
    }

    override func mouseDown(with event: NSEvent) {
        pressed = event
        guard event.clickCount == 2 else { return }
        let point = canvas.convert(event.locationInWindow, from: nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.28
            context.allowsImplicitAnimation = true
            if magnification > 1.05 { animator().magnification = 1 } else { animator().setMagnification(2.5, centeredAt: point) }
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.closer() }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let pressed, let drags, let image = canvas.picture.contents as! CGImage? else { return }
        guard hypot(event.locationInWindow.x - pressed.locationInWindow.x, event.locationInWindow.y - pressed.locationInWindow.y) > 4 else { return }
        self.pressed = nil
        // Closer, the hand moves the picture. As a whole it takes it along.
        let item = NSDraggingItem(pasteboardWriter: drags as NSURL)
        let share = min(1, 160 / max(canvas.bounds.width, canvas.bounds.height))
        let size = CGSize(width: canvas.bounds.width * share, height: canvas.bounds.height * share)
        let at = convert(event.locationInWindow, from: nil)
        item.setDraggingFrame(CGRect(x: at.x - size.width / 2, y: at.y - size.height / 2, width: size.width, height: size.height), contents: NSImage(cgImage: image, size: size))
        beginDraggingSession(with: [item], event: pressed, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }

    /// While all of it is in sight there is nowhere to go, and what it lies in may move.
    override func scrollWheel(with event: NSEvent) {
        if magnification > 1.01 { super.scrollWheel(with: event) } else { nextResponder?.scrollWheel(with: event) }
    }
}

/// The light of a picture's own colors, wide and soft behind it: a few points of it, spread over the whole pane.
struct PictureLight: NSViewRepresentable {
    let image: CGImage?
    var strength: Float = 0.5
    @Environment(\.isPicture) private var isPicture

    func makeNSView(context: Context) -> LightView { LightView(frame: .zero) }

    func updateNSView(_ view: LightView, context: Context) { view.show(image, strength, isStill: isPicture) }

    final class LightView: LayersView {
        private let light = CALayer()
        private let veil = CAGradientLayer()
        private weak var shown: CGImage?

        override func build() {
            light.magnificationFilter = .linear
            light.contentsGravity = .resize
            light.opacity = 0
            veil.type = .radial
            (veil.startPoint, veil.endPoint) = (CGPoint(x: 0.5, y: 0.5), CGPoint(x: 1, y: 1))
            veil.colors = [CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 0.72), CGColor(gray: 0, alpha: 0)]
            veil.locations = [0, 0.45, 1]
            light.mask = veil
            layer?.addSublayer(light)
            layer?.masksToBounds = true
        }

        override func place() {
            light.frame = bounds.insetBy(dx: -bounds.width * 0.12, dy: -bounds.height * 0.08)
            veil.frame = light.bounds
        }

        func show(_ image: CGImage?, _ strength: Float, isStill: Bool) {
            guard image !== shown || light.opacity != (image == nil ? 0 : strength) else { return }
            shown = image
            CATransaction.begin()
            CATransaction.setDisableActions(isStill)
            CATransaction.setAnimationDuration(0.45)
            if let image { light.contents = Self.few(image) }
            light.opacity = image == nil ? 0 : strength
            CATransaction.commit()
        }

        /// The picture in so few points that only its colors are left, a little richer than they are.
        private static func few(_ image: CGImage) -> CGImage? {
            let side = 7
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return nil }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            guard let points = context.data?.bindMemory(to: UInt8.self, capacity: side * side * 4) else { return nil }
            for at in stride(from: 0, to: side * side * 4, by: 4) {
                let (red, green, blue) = (Float(points[at]), Float(points[at + 1]), Float(points[at + 2]))
                let gray = (red + green + blue) / 3
                for (index, value) in [red, green, blue].enumerated() { points[at + index] = UInt8(max(0, min(255, gray + (value - gray) * 1.5))) }
            }
            return context.makeImage()
        }
    }
}
