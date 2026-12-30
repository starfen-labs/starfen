import AVFoundation
import AVKit
import PDFKit
import QuickLookUI
import StarfenKit
import SwiftUI

// MARK: What plays

/// A film that this Mac can play.
struct VideoFile {
    let player: AVPlayer
    let size: CGSize
    let seconds: Double

    static func read(_ url: URL) async -> VideoFile? {
        let asset = AVURLAsset(url: url)
        guard (try? await asset.load(.isPlayable)) == true, let track = try? await asset.loadTracks(withMediaType: .video).first,
              let (size, turn) = try? await track.load(.naturalSize, .preferredTransform)
        else { return nil }
        let shown = CGRect(origin: .zero, size: size).applying(turn)
        let seconds = (try? await asset.load(.duration).seconds) ?? 0
        return VideoFile(player: AVPlayer(playerItem: AVPlayerItem(asset: asset)), size: CGSize(width: abs(shown.width), height: abs(shown.height)), seconds: seconds)
    }
}

/// The system's own player, as large as the film's shape has room. A click anywhere on it begins it.
struct VideoLook: View {
    let video: VideoFile
    /// Hears once the film's first picture is there.
    let painted: () -> Void
    @State private var hasBegun = false

    var body: some View {
        Player(player: video.player, painted: painted)
            .aspectRatio(max(0.3, video.size.width / max(1, video.size.height)), contentMode: .fit)
            .overlay {
                if !hasBegun {
                    Button {
                        withAnimation(.easeOut(duration: 0.2)) { hasBegun = true }
                        video.player.play()
                    } label: {
                        Image(systemName: "play.fill").font(.system(size: 24, weight: .semibold)).foregroundStyle(.white).offset(x: 2)
                            .frame(width: 66, height: 66)
                            .background(Circle().fill(.black.opacity(0.42)))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle(scale: 0.96))
                    .accessibilityLabel("Play")
                    .transition(.opacity)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .shadow(color: .black.opacity(0.32), radius: 14, y: 5)
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private struct Player: NSViewRepresentable {
        let player: AVPlayer
        let painted: () -> Void

        func makeNSView(context: Context) -> AVPlayerView {
            let view = AVPlayerView()
            view.controlsStyle = .inline
            view.videoGravity = .resizeAspect
            view.allowsPictureInPicturePlayback = true
            view.player = player
            view.tells(painted) { $0.isReadyForDisplay }
            return view
        }

        func updateNSView(_ view: AVPlayerView, context: Context) { if view.player !== player { view.player = player } }

        static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
            view.player?.pause()
            view.player = nil
        }
    }
}

/// A sound that this Mac can play, and how loud it is from its beginning to its end.
nonisolated struct SoundFile: Equatable, Sendable {
    let url: URL
    let seconds: Double
    /// From 0 to 1, each for as much of the time.
    let bars: [Float]

    static let count = 90
    /// How much of each part is looked at: the first moments of it say enough of an hour.
    private static let mostInPart = 24_000

    static func read(_ url: URL) async -> SoundFile? {
        guard let file = try? AVAudioFile(forReading: url), file.length > 0 else { return nil }
        let part = max(1, file.length / AVAudioFramePosition(count))
        let frames = AVAudioFrameCount(min(part, AVAudioFramePosition(mostInPart)))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames) else { return nil }
        var bars: [Float] = []
        for index in 0..<count {
            file.framePosition = min(file.length - 1, AVAudioFramePosition(index) * part)
            guard (try? file.read(into: buffer, frameCount: frames)) != nil, let values = buffer.floatChannelData?[0], buffer.frameLength > 0 else {
                bars.append(0)
                continue
            }
            var sum: Float = 0
            for at in 0..<Int(buffer.frameLength) { sum += values[at] * values[at] }
            bars.append((sum / Float(buffer.frameLength)).squareRoot())
        }
        let loudest = max(0.0001, bars.max() ?? 0)
        return SoundFile(url: url, seconds: Double(file.length) / file.processingFormat.sampleRate, bars: bars.map { ($0 / loudest).squareRoot() })
    }

    /// 0:07, 3:41, 1:02:09.
    static func time(_ seconds: Double) -> String {
        let all = Int(max(0, seconds.isFinite ? seconds : 0).rounded())
        let (hours, minutes, rest) = (all / 3600, all / 60 % 60, all % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }
}

/// A sound as it is loud and soft. A click on it goes there, and what was heard is lit.
struct SoundLook: View {
    let sound: SoundFile
    @Environment(\.theme) private var theme
    @State private var player = SoundPlayer()

    var body: some View {
        VStack(spacing: 26) {
            SoundBars(sound: sound, player: player)
                .frame(maxWidth: 460)
                .frame(height: 120)
            HStack(spacing: 14) {
                Text(SoundFile.time(player.at)).frame(width: 60, alignment: .trailing)
                Button {
                    player.turn()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 20, weight: .semibold)).foregroundStyle(theme.text)
                        .turns(player.isPlaying, alignment: .center)
                        .animation(Motion.quick, value: player.isPlaying)
                        .frame(width: 54, height: 54)
                        .glass(.control, radius: 27, shadow: false)
                }
                .buttonStyle(PressStyle(scale: 0.92))
                .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                Text(SoundFile.time(sound.seconds)).frame(width: 60, alignment: .leading)
            }
            .font(.ui(12.5).monospacedDigit()).foregroundStyle(theme.text2)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: sound, initial: true) { player.take(sound) }
        .onDisappear { player.stop() }
    }
}

/// Plays one sound, and says how far it is.
@Observable final class SoundPlayer {
    @ObservationIgnored private let _$observationRegistrar = Registrar()
    private(set) var at = 0.0
    private(set) var isPlaying = false
    /// Counts the times that it began, stopped or went elsewhere.
    private(set) var turns = 0
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var watch: Task<Void, Never>?
    private(set) var seconds = 0.0

    func take(_ sound: SoundFile) {
        stop()
        (player, at, seconds) = (try? AVAudioPlayer(contentsOf: sound.url), 0, sound.seconds)
    }

    func turn() {
        guard let player else { return }
        if player.isPlaying { player.pause() } else {
            if player.currentTime >= seconds - 0.05 { player.currentTime = 0 }
            player.play()
        }
        follow()
    }

    func go(to share: Double) {
        guard let player else { return }
        player.currentTime = max(0, min(seconds - 0.01, seconds * share))
        follow()
    }

    func stop() {
        player?.stop()
        follow()
    }

    private func follow() {
        guard let player else { return }
        (isPlaying, at) = (player.isPlaying, player.currentTime)
        turns += 1
        watch?.cancel()
        guard isPlaying else { return }
        watch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, !Task.isCancelled, let player = self.player else { return }
                if !player.isPlaying {
                    (self.isPlaying, self.at) = (false, 0)
                    self.turns += 1
                    return
                }
                self.at = player.currentTime
            }
        }
    }
}

/// The bars of a sound. Layers move the light over them while it plays, so that the app has nothing to do for that.
private struct SoundBars: NSViewRepresentable {
    let sound: SoundFile
    let player: SoundPlayer
    @Environment(\.theme) private var theme

    func makeNSView(context: Context) -> BarsView { BarsView() }

    func updateNSView(_ view: BarsView, context: Context) {
        view.go = { player.go(to: $0) }
        view.show(sound.bars, ink: NSColor(theme.ink.opacity(0.24)), light: [Light.violet.layerColor(), Light.glacier.layerColor()])
        view.play(player.isPlaying, at: player.at, of: sound.seconds, turn: player.turns)
    }

    final class BarsView: NSView {
        var go: ((Double) -> Void)?
        private let base = CAShapeLayer()
        private let lit = CAGradientLayer()
        private let shape = CAShapeLayer()
        private let heard = CALayer()
        private let window2 = CALayer()
        private var bars: [Float] = []
        private var turn = -1
        private var share = 0.0

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            // The lit bars are the same ones in another color, seen as far as it was heard.
            heard.backgroundColor = .black
            heard.anchorPoint = .zero
            window2.addSublayer(lit)
            window2.mask = heard
            lit.mask = shape
            (lit.startPoint, lit.endPoint) = (CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5))
            layer?.addSublayer(base)
            layer?.addSublayer(window2)
            setAccessibilityRole(.slider)
            setAccessibilityLabel("How far it is")
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not from a file") }

        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { seek(event) }
        override func mouseDragged(with event: NSEvent) { seek(event) }

        private func seek(_ event: NSEvent) {
            guard bounds.width > 0 else { return }
            go?(Double(max(0, min(1, convert(event.locationInWindow, from: nil).x / bounds.width))))
        }

        func show(_ bars: [Float], ink: NSColor, light: [CGColor]) {
            (base.fillColor, lit.colors) = (ink.cgColor, light)
            guard bars != self.bars else { return }
            self.bars = bars
            needsLayout = true
        }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let path = CGMutablePath()
            let step = bounds.width / CGFloat(max(1, bars.count))
            let wide = max(1.5, step * 0.56)
            for (index, bar) in bars.enumerated() {
                let high = max(wide, CGFloat(bar) * bounds.height)
                let room = CGRect(x: CGFloat(index) * step + (step - wide) / 2, y: (bounds.height - high) / 2, width: wide, height: high)
                path.addRoundedRect(in: room, cornerWidth: wide / 2, cornerHeight: wide / 2)
            }
            (base.path, shape.path) = (path, path)
            for part in [base, lit, shape, window2] { part.frame = bounds }
            heard.bounds = CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height)
            heard.position = .zero
            heard.transform = CATransform3DMakeScale(max(0.0001, share), 1, 1)
            CATransaction.commit()
        }

        /// Lets the light go on by itself from where the sound is to its end.
        func play(_ isPlaying: Bool, at: Double, of seconds: Double, turn: Int) {
            guard turn != self.turn else { return }
            self.turn = turn
            // It has been heard to its end, or it is another one: the light goes out softly.
            if at == 0, !isPlaying, window != nil {
                let fade = CATransition()
                fade.duration = 0.3
                window2.add(fade, forKey: "fade")
            }
            share = seconds > 0 ? at / seconds : 0
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            heard.removeAnimation(forKey: "plays")
            heard.transform = CATransform3DMakeScale(max(0.0001, share), 1, 1)
            CATransaction.commit()
            guard isPlaying, seconds > at else { return }
            let run = CABasicAnimation(keyPath: "transform.scale.x")
            (run.fromValue, run.toValue, run.duration) = (max(0.0001, share), 1, seconds - at)
            run.isRemovedOnCompletion = false
            heard.add(run, forKey: "plays")
        }
    }
}

extension AVPlayerView: LaysItselfOut {}

// MARK: Pages

extension PDFView: LaysItselfOut {}

/// The pages of a PDF, over the glass that the pane is made of.
struct PagesLook: NSViewRepresentable {
    let pages: PDFDocument

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
        view.pageBreakMargins = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        view.backgroundColor = .clear
        view.pageShadowsEnabled = true
        view.document = pages
        for case let scroll as NSScrollView in view.subviews { (scroll.scrollerStyle, scroll.autohidesScrollers) = (.overlay, true) }
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        guard view.document !== pages else { return }
        // Another state of the same file: the page that is read stays in front.
        let at = view.currentPage.flatMap { view.document?.index(for: $0) }
        view.document = pages
        view.autoScales = true
        if let at, let page = pages.page(at: min(at, pages.pageCount - 1)) { view.go(to: page) }
    }
}

extension QLPreviewView: LaysItselfOut {}

/// What the system shows of a file: a letter, a table, slides, a typeface.
struct SystemLook: NSViewRepresentable {
    let url: URL
    /// Another one says that the file is different now.
    let turn: Int
    /// Hears once there is something to see.
    let painted: () -> Void

    func makeCoordinator() -> Shown { Shown(turn: turn) }

    final class Shown {
        var turn: Int
        init(turn: Int) { self.turn = turn }
    }

    func makeNSView(context: Context) -> NSView {
        let view: NSView = QLPreviewView(frame: .zero, style: .normal) ?? NSView()
        if let view = view as? QLPreviewView {
            view.autostarts = false
            view.shouldCloseWithWindow = false
            view.previewItem = url as NSURL
        }
        view.tells(painted) { $0.layer?.isPainted == true }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        guard let view = view as? QLPreviewView, context.coordinator.turn != turn else { return }
        context.coordinator.turn = turn
        if (view.previewItem as? NSURL) as URL? == url { view.refreshPreviewItem() } else { view.previewItem = url as NSURL }
    }

    static func dismantleNSView(_ view: NSView, coordinator: Shown) { (view as? QLPreviewView)?.close() }
}
