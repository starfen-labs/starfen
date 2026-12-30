import AppKit
import IOSurface
import StarfenKit
import SwiftUI

// MARK: The line to the screen

/// The newest picture of a screen, handed from where it is made to where it is shown. Those in between are dropped.
/// It counts as looked at from when it is put here until whoever shows it is done with it, so that nobody writes to it.
nonisolated final class PictureBox: @unchecked Sendable {
    private let lock = NSLock()
    private var newest: IOSurface?
    private var isAsked = false
    private let show: @MainActor (IOSurface) -> Void

    init(show: @escaping @MainActor (IOSurface) -> Void) {
        self.show = show
    }

    func put(_ picture: IOSurface) {
        picture.incrementUseCount()
        lock.lock()
        let dropped = newest
        newest = picture
        let asks = !isAsked
        isAsked = true
        lock.unlock()
        dropped?.decrementUseCount()
        if asks { Task { @MainActor in self.hand() } }
    }

    @MainActor private func hand() {
        lock.lock()
        let picture = newest
        newest = nil
        isAsked = false
        lock.unlock()
        if let picture { show(picture) }
    }
}

/// Reads a screen off the main thread: what the server sends becomes pictures, and what the user does is sent in its order.
actor ScreenWorker {
    enum Told: Sendable {
        case ready(width: Int, height: Int)
        case cursor(RemoteScreen.Cursor?)
        case copied(String)
        /// A picture now and then, for whoever shows the screen small somewhere else.
        case still(CGImage)
        /// It is over. `isBroken` says that what the screen sent made no sense, which a plainer line may get around.
        case ended(String?, isBroken: Bool)
    }

    /// Something to send: bytes as they are, or text for the other side's clipboard with bytes right after it.
    enum Sent: Sendable {
        case bytes(Data)
        case copied(String, then: Data)
    }

    private var screen: RemoteScreen
    private let line: WireLine
    private let box: PictureBox
    private var plates = Plates()
    private var stillAt = Date.distantPast
    private let tell: @Sendable (Told) -> Void

    init(line: WireLine, options: RemoteScreen.Options, box: PictureBox, tell: @escaping @Sendable (Told) -> Void) {
        screen = RemoteScreen(options: options)
        self.line = line
        self.box = box
        self.tell = tell
    }

    /// Goes on until the line ends, or until whoever runs it is cancelled.
    func run(_ sent: AsyncStream<Sent>) async {
        let sending = Task { for await one in sent { self.send(one) } }
        defer {
            sending.cancel()
            line.close()
        }
        do {
            for try await bytes in line.messages {
                let events = try screen.take(bytes)
                let answer = screen.drain()
                if !answer.isEmpty { line.send(answer) }
                var changed: RemoteScreen.Area?
                for event in events {
                    switch event {
                    case .ready, .resized: tell(.ready(width: screen.width, height: screen.height))
                    case .changed(let area): changed = changed?.joined(with: area) ?? area
                    case .cursor: tell(.cursor(screen.cursor))
                    case .copied(let text): tell(.copied(text))
                    case .bell: break
                    }
                }
                if let changed { await show(changed) }
            }
            tell(.ended(nil, isBroken: false))
        } catch is CancellationError {
            tell(.ended(nil, isBroken: false))
        } catch let problem as RemoteScreen.Problem {
            if case .broken = problem { tell(.ended(problem.description, isBroken: true)) } else { tell(.ended(problem.description, isBroken: false)) }
        } catch WireError.refused(_, _, let message) {
            tell(.ended(message, isBroken: false))
        } catch {
            tell(.ended("The screen went away.", isBroken: false))
        }
    }

    /// Hands on the screen as it is now. While all of its pictures are looked at, one of them is waited for.
    private func show(_ changed: RemoteScreen.Area) async {
        plates.mark(changed, of: screen)
        while !Task.isCancelled {
            if let picture = plates.next(of: screen) {
                box.put(picture)
                break
            }
            try? await Task.sleep(for: .milliseconds(4))
        }
        // Not more often than this: making it costs, and whoever shows it small doesn't need more.
        guard Date().timeIntervalSince(stillAt) > 2, let still = ScreenWorker.picture(of: screen) else { return }
        stillAt = Date()
        tell(.still(still))
    }

    private func send(_ one: Sent) {
        // Before the screen is known, the server takes nothing of this yet.
        guard screen.isOpen else { return }
        switch one {
        case .bytes(let bytes):
            line.send(bytes)
        case .copied(let text, let then):
            let copied = screen.copy(text)
            if !copied.isEmpty { line.send(copied) }
            if !then.isEmpty { line.send(then) }
        }
    }

    /// The screen as a picture of its own. Its pixels are copied, so that the next change doesn't show in it.
    static func picture(of screen: RemoteScreen) -> CGImage? {
        let (width, height) = (screen.width, screen.height)
        guard width > 0, height > 0, screen.pixels.count == width * height * 4 else { return nil }
        let bytes = screen.pixels.withUnsafeBufferPointer { Data(buffer: $0) }
        guard let provider = CGDataProvider(data: bytes as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let order = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue)
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
            bitmapInfo: order, provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }
}

/// The screen of a computer, live: its picture as it changes, and the mouse and the keys that go to it.
@Observable final class ScreenSession {
    @ObservationIgnored private let _$observationRegistrar = Registrar()
    /// Whether its picture is there. Until then, and after it ended, there is nothing to show or to press.
    private(set) var isLive = false
    /// How large it is, in its own pixels.
    private(set) var size = CGSize.zero
    /// Why it ended, in a few words, if it did by itself.
    private(set) var problem: String?
    /// Whether it ended over something the screen sent that made no sense. The next line then asks for less.
    private(set) var isBroken = false
    @ObservationIgnored private(set) var picture: IOSurface?
    /// The one that was shown before. The window server may still be at it for a moment.
    @ObservationIgnored private var before: IOSurface?
    @ObservationIgnored private(set) var cursor: RemoteScreen.Cursor?
    /// Whoever shows it is told of each new picture and pointer. What is copied there is told too.
    @ObservationIgnored var onPicture: ((IOSurface) -> Void)?
    @ObservationIgnored var onCursor: (() -> Void)?
    @ObservationIgnored var onCopied: ((String) -> Void)?
    /// A picture now and then, for whoever shows the screen small somewhere else.
    @ObservationIgnored var onStill: ((NSImage) -> Void)?
    @ObservationIgnored private var run: Task<Void, Never>?
    @ObservationIgnored private var sent: AsyncStream<ScreenWorker.Sent>.Continuation?
    /// Counts the lines that were opened: what an earlier one still tells is not of this one.
    @ObservationIgnored private var round = 0

    /// Opens the screen over a line, in place of the one before. A plain one asks for the picture as it is, and
    /// for nothing besides it: slower, and nothing in it can be misread.
    func start(_ line: WireLine, plain: Bool = false) {
        stop()
        round += 1
        let round = round
        problem = nil
        isBroken = false
        let options = plain ? RemoteScreen.Options(compresses: false, ownsCursor: false, sharesClipboard: false) : RemoteScreen.Options()
        let box = PictureBox { [weak self] picture in
            guard let self, self.round == round else { return }
            self.show(picture)
        }
        let (stream, continuation) = AsyncStream<ScreenWorker.Sent>.makeStream(bufferingPolicy: .bufferingNewest(512))
        sent = continuation
        let worker = ScreenWorker(line: line, options: options, box: box) { [weak self] told in
            Task { @MainActor in
                guard let self, self.round == round else { return }
                self.take(told)
            }
        }
        run = Task.detached { await worker.run(stream) }
    }

    func stop() {
        round += 1
        sent?.finish()
        sent = nil
        run?.cancel()
        run = nil
        isLive = false
    }

    private func show(_ picture: IOSurface) {
        before?.decrementUseCount()
        before = self.picture
        self.picture = picture
        if !isLive { isLive = true }
        onPicture?(picture)
    }

    private func take(_ told: ScreenWorker.Told) {
        switch told {
        case .ready(let width, let height):
            size = CGSize(width: width, height: height)
        case .cursor(let cursor):
            self.cursor = cursor
            onCursor?()
        case .copied(let text):
            onCopied?(text)
        case .still(let picture):
            onStill?(NSImage(cgImage: picture, size: NSSize(width: picture.width, height: picture.height)))
        case .ended(let why, let isBroken):
            isLive = false
            self.isBroken = isBroken
            cursor = nil
            problem = why ?? "The screen went away."
            sent?.finish()
            sent = nil
        }
    }

    // MARK: What the user does

    /// The mouse is at this pixel, with these buttons held: 1 left, 2 middle, 4 right, and 8 to 64 for the wheel.
    func pointer(x: Int, y: Int, buttons: UInt8) {
        sent?.yield(.bytes(RemoteScreen.pointer(x: x, y: y, buttons: buttons)))
    }

    func key(_ keysym: UInt32, isDown: Bool) {
        sent?.yield(.bytes(RemoteScreen.key(keysym, isDown: isDown)))
    }

    /// Writes text there as keys that are pressed and let go, one for each letter or sign, in any language.
    func type(_ text: String) {
        var bytes = Data()
        for scalar in text.unicodeScalars {
            guard let keysym = Keysym.of(scalar) else { continue }
            bytes.append(RemoteScreen.key(keysym, isDown: true))
            bytes.append(RemoteScreen.key(keysym, isDown: false))
        }
        if !bytes.isEmpty { sent?.yield(.bytes(bytes)) }
    }

    /// Puts text where the other computer pastes from, and presses these keys right after it.
    func copy(_ text: String, then keys: [(UInt32, Bool)] = []) {
        var bytes = Data()
        for (keysym, isDown) in keys { bytes.append(RemoteScreen.key(keysym, isDown: isDown)) }
        sent?.yield(.copied(text, then: bytes))
    }
}

// MARK: The view

/// Shows a live screen and gives it the mouse and the keys, while it is the user's turn.
struct LiveScreenView: NSViewRepresentable {
    let session: ScreenSession
    var isUserTurn: Bool
    /// The user clicked on it while it was the agent's turn.
    var wantsTurn: () -> Void

    func makeNSView(context: Context) -> ScreenPane { ScreenPane() }

    func updateNSView(_ pane: ScreenPane, context: Context) {
        pane.wantsTurn = wantsTurn
        pane.session = session
        pane.isUserTurn = isUserTurn
    }

    static func dismantleNSView(_ pane: ScreenPane, coordinator: ()) {
        pane.session = nil
    }
}

/// The view under a live screen: a layer with its picture, and everything of the mouse and the keyboard.
final class ScreenPane: NSView, @preconcurrency NSTextInputClient {
    var wantsTurn: (() -> Void)?

    var session: ScreenSession? {
        didSet {
            guard session !== oldValue else { return }
            oldValue?.onPicture = nil
            oldValue?.onCursor = nil
            oldValue?.onCopied = nil
            session?.onPicture = { [weak self] in self?.show($0) }
            session?.onCursor = { [weak self] in self?.remakeCursor() }
            session?.onCopied = { [weak self] in self?.copied($0) }
            if let picture = session?.picture { show(picture) }
            remakeCursor()
        }
    }

    var isUserTurn = false {
        didSet {
            guard isUserTurn != oldValue else { return }
            forget()
            // Whoever takes over can type at once. Whoever gives it back keeps nothing of the keyboard here.
            if isUserTurn {
                window?.makeFirstResponder(self)
            } else if window?.firstResponder === self {
                window?.makeFirstResponder(nil)
            }
            window?.invalidateCursorRects(for: self)
        }
    }

    private let screen = CALayer()
    private let writing = CATextLayer()
    private var pictureSize = CGSize.zero
    private var pointer: NSCursor?
    /// The buttons that are held, as the screen counts them, and where the mouse was last.
    private var buttons: UInt8 = 0
    private var spot = CGPoint.zero
    /// A click that asked for the turn is not a click on the screen, nor is the rest of it.
    private var swallows = false
    /// The keys that are down there, by their number here: what goes up is what went down.
    private var held: [UInt16: UInt32] = [:]
    private var modifiers: [UInt16: UInt32] = [:]
    private var scrolled = CGPoint.zero
    /// The key that the input method is asked about now, and what it is in the middle of writing.
    private var typing: NSEvent?
    private var marked = ""
    /// Where what is copied goes and comes from: the Mac's clipboard, unless a test gives it one of its own.
    var pasteboard = NSPasteboard.general {
        didSet { clipboard = pasteboard.changeCount }
    }
    /// The clipboard as it was when it last went there or came from there.
    private var clipboard = NSPasteboard.general.changeCount
    private var watches: [NSObjectProtocol] = []

    /// How far the fingers go for one step of a wheel.
    private static let step: CGFloat = 30
    /// What Command does with these stays with the Mac: the turn, the sheet with this screen, the app and its windows.
    private static let keptByTheMac: Set<String> = ["t", "j", "q", "h", "m", ",", "`"]
    /// Where the system keeps each side of a key that is held with others.
    private static let sides: [UInt16: UInt] = [56: 0x02, 60: 0x04, 59: 0x01, 62: 0x2000, 58: 0x20, 61: 0x40, 55: 0x08, 54: 0x10]

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        screen.contentsGravity = .resizeAspect
        screen.minificationFilter = .trilinear
        screen.magnificationFilter = .linear
        screen.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
        layer?.addSublayer(screen)
        writing.fontSize = 14
        writing.alignmentMode = .center
        writing.foregroundColor = .white
        writing.backgroundColor = CGColor(gray: 0.04, alpha: 0.86)
        writing.cornerRadius = 7
        writing.isHidden = true
        writing.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "hidden": NSNull()]
        layer?.addSublayer(writing)
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    /// A click that only brings the window to the front does nothing on the screen.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }

    override func layout() {
        super.layout()
        screen.frame = bounds
        screen.contentsScale = window?.backingScaleFactor ?? 2
        writing.contentsScale = window?.backingScaleFactor ?? 2
        remakeCursor()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        watches.forEach(NotificationCenter.default.removeObserver)
        watches = []
        guard let window else { return }
        // Whatever is held is let go when the window isn't the one that is typed in anymore.
        watches.append(NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.letGo() }
        })
        if isUserTurn { window.makeFirstResponder(self) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func resignFirstResponder() -> Bool {
        letGo()
        return super.resignFirstResponder()
    }

    // MARK: The picture and the pointer

    private func show(_ picture: IOSurface) {
        screen.contents = picture
        let size = CGSize(width: picture.width, height: picture.height)
        if size != pictureSize {
            pictureSize = size
            remakeCursor()
        }
    }

    /// Where the picture lies in the view: as large as fits, with its own shape.
    private var fitted: CGRect {
        guard pictureSize.width > 0, pictureSize.height > 0, bounds.width > 0, bounds.height > 0 else { return bounds }
        let scale = min(bounds.width / pictureSize.width, bounds.height / pictureSize.height)
        let size = CGSize(width: pictureSize.width * scale, height: pictureSize.height * scale)
        return CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width, height: size.height)
    }

    /// The pixel of the screen under a place in the window.
    private func pixel(_ event: NSEvent) -> (x: Int, y: Int) {
        spot = convert(event.locationInWindow, from: nil)
        let fitted = fitted
        guard fitted.width > 0, fitted.height > 0 else { return (0, 0) }
        let x = (spot.x - fitted.minX) / fitted.width * pictureSize.width
        let y = (spot.y - fitted.minY) / fitted.height * pictureSize.height
        return (min(max(0, Int(x)), max(0, Int(pictureSize.width) - 1)), min(max(0, Int(y)), max(0, Int(pictureSize.height) - 1)))
    }

    /// The pointer as the other computer draws it, as large as its screen is shown here.
    private func remakeCursor() {
        pointer = nil
        if let cursor = session?.cursor, cursor.width > 0, cursor.height > 0, pictureSize.width > 0,
           let provider = CGDataProvider(data: Data(cursor.pixels) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) {
            let order = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
            let image = CGImage(
                width: cursor.width, height: cursor.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: cursor.width * 4, space: space,
                bitmapInfo: order, provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
            )
            let scale = fitted.width / pictureSize.width
            if let image, scale > 0 {
                let size = NSSize(width: max(1, CGFloat(cursor.width) * scale), height: max(1, CGFloat(cursor.height) * scale))
                pointer = NSCursor(image: NSImage(cgImage: image, size: size), hotSpot: NSPoint(x: CGFloat(cursor.hotX) * scale, y: CGFloat(cursor.hotY) * scale))
            }
        }
        window?.invalidateCursorRects(for: self)
    }

    override func resetCursorRects() {
        if isUserTurn, let pointer { addCursorRect(fitted, cursor: pointer) }
    }

    override func cursorUpdate(with event: NSEvent) {
        if isUserTurn, let pointer { pointer.set() } else { super.cursorUpdate(with: event) }
    }

    // MARK: The mouse

    private var takes: Bool { isUserTurn && session?.isLive == true }

    private func point(_ event: NSEvent) {
        let at = pixel(event)
        session?.pointer(x: at.x, y: at.y, buttons: buttons)
    }

    private func press(_ button: UInt8, _ event: NSEvent) {
        guard session?.isLive == true else { return }
        guard isUserTurn else {
            // The first click takes the computer over, and is no click there.
            swallows = true
            wantsTurn?()
            return
        }
        if window?.firstResponder !== self { window?.makeFirstResponder(self) }
        buttons |= button
        point(event)
    }

    private func release(_ button: UInt8, _ event: NSEvent) {
        if swallows {
            swallows = false
            return
        }
        guard takes, buttons & button != 0 else { return }
        buttons &= ~button
        point(event)
    }

    private func move(_ event: NSEvent) {
        guard takes, !swallows else { return }
        point(event)
    }

    override func mouseDown(with event: NSEvent) { press(1, event) }
    override func mouseUp(with event: NSEvent) { release(1, event) }
    override func mouseDragged(with event: NSEvent) { move(event) }
    override func rightMouseDown(with event: NSEvent) { press(4, event) }
    override func rightMouseUp(with event: NSEvent) { release(4, event) }
    override func rightMouseDragged(with event: NSEvent) { move(event) }
    override func otherMouseDown(with event: NSEvent) { if event.buttonNumber == 2 { press(2, event) } }
    override func otherMouseUp(with event: NSEvent) { if event.buttonNumber == 2 { release(2, event) } }
    override func otherMouseDragged(with event: NSEvent) { move(event) }

    override func mouseMoved(with event: NSEvent) {
        move(event)
        if isUserTurn, let pointer, fitted.contains(convert(event.locationInWindow, from: nil)) { pointer.set() }
    }

    override func mouseExited(with event: NSEvent) {
        NSCursor.arrow.set()
    }

    /// A wheel there turns in steps. Here the fingers move by points, so those are counted up to steps.
    override func scrollWheel(with event: NSEvent) {
        guard takes else { return }
        if event.phase == .began { scrolled = .zero }
        let unit: CGFloat = event.hasPreciseScrollingDeltas ? 1 : ScreenPane.step
        scrolled.x += event.scrollingDeltaX * unit
        scrolled.y += event.scrollingDeltaY * unit
        let at = pixel(event)
        var steps = 0
        func turn(_ button: UInt8) {
            session?.pointer(x: at.x, y: at.y, buttons: buttons | button)
            session?.pointer(x: at.x, y: at.y, buttons: buttons)
            steps += 1
        }
        // Not more at once than a hand can mean: the rest of a fling is dropped.
        while abs(scrolled.y) >= ScreenPane.step, steps < 12 {
            turn(scrolled.y > 0 ? 8 : 16)
            scrolled.y -= scrolled.y > 0 ? ScreenPane.step : -ScreenPane.step
        }
        while abs(scrolled.x) >= ScreenPane.step, steps < 12 {
            turn(scrolled.x > 0 ? 32 : 64)
            scrolled.x -= scrolled.x > 0 ? ScreenPane.step : -ScreenPane.step
        }
        if steps >= 12 { scrolled = .zero }
    }

    // MARK: The keys

    /// What a key is called there. Letters and signs are taken as the keyboard writes them.
    private func keysym(_ event: NSEvent) -> UInt32? {
        if let named = Keysym.of(key: event.keyCode, command: .control) { return named }
        // With Command, Control or Option the key means itself, and not what those make of it here.
        let plain = event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        let written = (plain ? event.characters : event.charactersIgnoringModifiers) ?? ""
        return written.unicodeScalars.first.flatMap { Keysym.of($0) }
    }

    /// Sends a key as it goes down. `lets` is for a key whose way up the Mac never tells: with Command held.
    private func down(_ event: NSEvent, lets: Bool = false) {
        guard let keysym = keysym(event) else { return }
        // Pasting there takes what was copied here along, if that is something new.
        let isPaste = lets && event.charactersIgnoringModifiers?.lowercased() == "v"
        if isPaste, pasteboard.changeCount != clipboard, let text = pasteboard.string(forType: .string) {
            clipboard = pasteboard.changeCount
            session?.copy(text, then: [(keysym, true), (keysym, false)])
            return
        }
        session?.key(keysym, isDown: true)
        if lets {
            session?.key(keysym, isDown: false)
        } else {
            held[event.keyCode] = keysym
        }
    }

    /// Whether what is typed goes through an input method first, as for a language that isn't written key by key.
    private var composes: Bool {
        if !marked.isEmpty { return true }
        guard let source = inputContext?.selectedKeyboardInputSource else { return false }
        return !source.contains(".keylayout.")
    }

    override func keyDown(with event: NSEvent) {
        guard takes else { return }
        if event.modifierFlags.intersection([.command, .control]).isEmpty, composes {
            typing = event
            let took = inputContext?.handleEvent(event) ?? false
            typing = nil
            if took { return }
        }
        down(event, lets: event.modifierFlags.contains(.command))
    }

    override func keyUp(with event: NSEvent) {
        guard let keysym = held.removeValue(forKey: event.keyCode) else { return }
        session?.key(keysym, isDown: false)
    }

    override func flagsChanged(with event: NSEvent) {
        guard takes, window?.firstResponder === self else { return }
        guard let side = ScreenPane.sides[event.keyCode], let keysym = Keysym.of(key: event.keyCode, command: .control) else { return }
        let isDown = event.modifierFlags.rawValue & side != 0
        guard isDown != (modifiers[event.keyCode] != nil) else { return }
        modifiers[event.keyCode] = isDown ? keysym : nil
        session?.key(keysym, isDown: isDown)
    }

    /// With Command held, a key is a shortcut. It goes to the screen while that has the keyboard, but for a few.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard takes, window?.firstResponder === self, event.type == .keyDown, event.modifierFlags.contains(.command) else {
            return super.performKeyEquivalent(with: event)
        }
        let others = event.modifierFlags.intersection([.shift, .option, .control])
        if others.isEmpty, ScreenPane.keptByTheMac.contains(event.charactersIgnoringModifiers?.lowercased() ?? "") {
            return super.performKeyEquivalent(with: event)
        }
        down(event, lets: true)
        return true
    }

    /// Lets go of everything that is held there: keys, the keys held with others, and the mouse.
    private func letGo() {
        guard isUserTurn else { return forget() }
        for keysym in held.values { session?.key(keysym, isDown: false) }
        for keysym in modifiers.values { session?.key(keysym, isDown: false) }
        if buttons != 0, pictureSize.width > 0 {
            let fitted = fitted
            let x = Int((spot.x - fitted.minX) / max(1, fitted.width) * pictureSize.width)
            let y = Int((spot.y - fitted.minY) / max(1, fitted.height) * pictureSize.height)
            session?.pointer(x: max(0, x), y: max(0, y), buttons: 0)
        }
        forget()
    }

    /// When the turn ends, the server lets go of everything by itself: only what is known here is forgotten.
    private func forget() {
        held = [:]
        modifiers = [:]
        buttons = 0
        swallows = false
        scrolled = .zero
        mark("")
    }

    // MARK: Copying

    /// Something was copied there. In the user's turn it was the user, so it is theirs here too.
    private func copied(_ text: String) {
        guard isUserTurn, !text.isEmpty else { return }
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        clipboard = pasteboard.changeCount
    }

    // MARK: Writing through an input method

    /// Shows what is being written before it is written there, next to where the user last clicked.
    private func mark(_ text: String) {
        marked = text
        writing.isHidden = text.isEmpty
        guard !text.isEmpty else { return }
        let font = NSFont.systemFont(ofSize: 14)
        writing.font = font
        writing.string = text
        let size = (text as NSString).size(withAttributes: [.font: font])
        let (width, height) = (ceil(size.width) + 18, ceil(size.height) + 6)
        let x = min(max(4, spot.x), max(4, bounds.width - width - 4))
        let y = min(max(4, spot.y + 14), max(4, bounds.height - height - 4))
        writing.frame = CGRect(x: x, y: y, width: width, height: height)
    }

    func insertText(_ string: Any, replacementRange: NSRange) {
        let text = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
        mark("")
        session?.type(text)
    }

    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        mark((string as? NSAttributedString)?.string ?? (string as? String) ?? "")
    }

    func unmarkText() {
        mark("")
    }

    /// The input method doesn't want this key: it goes to the screen as the key it is.
    override func doCommand(by selector: Selector) {
        if let typing { down(typing) }
    }

    func hasMarkedText() -> Bool { !marked.isEmpty }
    func markedRange() -> NSRange { marked.isEmpty ? NSRange(location: NSNotFound, length: 0) : NSRange(location: 0, length: (marked as NSString).length) }
    func selectedRange() -> NSRange { NSRange(location: (marked as NSString).length, length: 0) }
    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }
    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }
    func characterIndex(for point: NSPoint) -> Int { 0 }

    /// Where the input method shows what it offers: under what is being written.
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        let place = writing.isHidden ? CGRect(x: spot.x, y: spot.y + 14, width: 1, height: 20) : writing.frame
        return window?.convertToScreen(convert(place, to: nil)) ?? .zero
    }
}
