import AppKit
import StarfenKit
import WebKit

/// The pictures of a look in one mood: one round of its movement, or a single one if it holds still.
struct Frames: Equatable {
    let look: Look
    /// Each is kept as small as a file of it, and read out when it's drawn: a round takes little room that way.
    let images: [CGImage]
    /// How long the round takes.
    let seconds: Double
    /// How much of the square has something in it, from 0 to 1.
    let covers: Double
    /// How much room all of it takes.
    let bytes: Int

    var moves: Bool { images.count > 1 }

    /// A round is made once and shown in many places, so its first picture tells it from any other.
    static func == (one: Frames, other: Frames) -> Bool { one.images.first === other.images.first && one.images.count == other.images.count }
}

/// Where a look becomes frames: a web view that nobody sees draws the picture at one moment after the other.
/// The picture's own scripts are off and its page loads nothing, so all it can do is be drawn.
final class Darkroom: NSObject, WKNavigationDelegate {
    /// How wide a frame is, in the dots of a picture, and how many of them a second of movement gets.
    /// The largest that the agent is shown is 128 points, which a sharp screen draws with twice as many dots.
    static let side = 256
    static let rate = 15.0
    static let most = 72

    private var view: WKWebView?
    private var loaded: ((Bool) -> Void)?
    private var hasBegun = false

    /// Moves every animation of the page to one moment and holds it there. Returns how many there are.
    private static let seek = """
    (function (t) {
      var svg = document.querySelector('svg');
      if (!svg) { return -1; }
      try { svg.pauseAnimations(); svg.setCurrentTime(t); } catch (e) {}
      var all = document.getAnimations();
      for (var i = 0; i < all.length; i++) { try { all[i].pause(); all[i].currentTime = t * 1000; } catch (e) {} }
      return all.length + svg.querySelectorAll('animate,animateTransform,animateMotion,set').length;
    })
    """

    private func room() -> WKWebView {
        if let view { return view }
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        // As many points as give a frame its dots, whatever screen this Mac has.
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let side = CGFloat(Darkroom.side) / max(1, scale)
        let made = WKWebView(frame: NSRect(x: 0, y: 0, width: side, height: side), configuration: configuration)
        made.setValue(false, forKey: "drawsBackground")
        made.navigationDelegate = self
        view = made
        return made
    }

    /// Lets the web view go, with the process that drew for it.
    func close() {
        view?.navigationDelegate = nil
        view = nil
    }

    /// One round of the look in a mood. Nil if it can't be drawn.
    func develop(_ look: Look, in mood: Mood) async -> Frames? {
        let view = room()
        hasBegun = false
        let isLoaded = await withCheckedContinuation { (waiting: CheckedContinuation<Bool, Never>) in
            var isOver = false
            let end = { (loaded: Bool) in
                guard !isOver else { return }
                isOver = true
                waiting.resume(returning: loaded)
            }
            loaded = end
            view.loadHTMLString(look.page(for: mood), baseURL: nil)
            // A page that never comes is given up on.
            Task {
                try? await Task.sleep(for: .seconds(6))
                end(false)
            }
        }
        loaded = nil
        guard isLoaded else { return nil }
        guard let first = await frame(of: view, at: 0), let one = await Darkroom.packed(first.image) else { return nil }
        var images = [one.image]
        var last = one.data
        var bytes = one.data.count
        let count = min(Darkroom.most, max(1, Int((look.seconds * Darkroom.rate).rounded())))
        if first.animations > 0 {
            for index in 1..<count {
                guard let next = await frame(of: view, at: look.seconds * Double(index) / Double(count)), let packed = await Darkroom.packed(next.image) else { return nil }
                // A moment that looks like the one before it is the same picture again.
                if packed.data == last {
                    images.append(images[images.count - 1])
                } else {
                    images.append(packed.image)
                    last = packed.data
                    bytes += packed.data.count
                }
            }
            // A round in which nothing changes is one picture.
            if bytes == one.data.count { images = [one.image] }
        }
        return Frames(look: look, images: images, seconds: look.seconds, covers: Darkroom.cover(of: first.image), bytes: bytes)
    }

    /// A picture as a file of it, and the same picture read from that file only when it's drawn. The app goes on meanwhile.
    @concurrent nonisolated private static func packed(_ image: CGImage) async -> (data: Data, image: CGImage)? {
        guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let read = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return (data, read)
    }

    private func frame(of view: WKWebView, at time: Double) async -> (image: CGImage, animations: Int)? {
        guard let count = try? await view.evaluateJavaScript("\(Darkroom.seek)(\(time))") as? Int, count >= 0 else { return nil }
        let configuration = WKSnapshotConfiguration()
        configuration.afterScreenUpdates = true
        guard let shot = try? await view.takeSnapshot(configuration: configuration),
              let image = shot.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return (image, count)
    }

    /// How much of a picture isn't clear.
    static func cover(of image: CGImage) -> Double {
        let (width, height) = (48, 48)
        var dots = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &dots, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
        context.interpolationQuality = .low
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let filled = stride(from: 3, to: dots.count, by: 4).filter { dots[$0] > 12 }.count
        return Double(filled) / Double(width * height)
    }

    // MARK: Nothing but the picture

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        // The page that is given is the only one. A picture leads nowhere.
        guard !hasBegun, action.request.url?.absoluteString == "about:blank" else { return .cancel }
        hasBegun = true
        return .allow
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loaded?(true) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { loaded?(false) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { loaded?(false) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { loaded?(false) }
}
