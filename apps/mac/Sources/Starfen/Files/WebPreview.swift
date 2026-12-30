import StarfenKit
import SwiftUI
import WebKit

/// A web page, shown by the system's own browser engine.
struct WebPreview: NSViewRepresentable {
    let url: URL
    /// Holds the page's own motion still, for a picture. A page hears itself who asked the Mac for less of it.
    var isStill = false
    /// Hears once there is something to see.
    var painted: () -> Void = {}
    @Environment(AppModel.self) private var model
    @Environment(\.isResting) private var isResting
    @Environment(\.isInFront) private var isInFront

    func makeCoordinator() -> Watcher { Watcher() }

    /// A page that lets clicks through while a panel lies over the window, so that they close the panel.
    final class Page: WKWebView, LaysItselfOut {
        var isBehind = false

        override func hitTest(_ point: NSPoint) -> NSView? {
            isBehind ? nil : super.hitTest(point)
        }
    }

    func makeNSView(context: Context) -> WKWebView {
        let settings = WKWebViewConfiguration()
        settings.websiteDataStore = .nonPersistent()
        if isStill {
            let mark = WKUserScript(source: "document.documentElement.classList.add('still')", injectionTime: .atDocumentStart, forMainFrameOnly: true)
            settings.userContentController.addUserScript(mark)
        }
        // A page of another computer is answered by the app itself, through the connection that it has.
        if let reach = model.reach {
            let far = FarPages(reach: reach)
            settings.setURLSchemeHandler(far, forURLScheme: FarPage.scheme)
            context.coordinator.far = far
        }
        let view = Page(frame: .zero, configuration: settings)
        view.allowsMagnification = true
        view.navigationDelegate = context.coordinator
        view.setValue(false, forKey: "drawsBackground")
        // A page is shown as a browser on this Mac shows it: light or dark by the Mac's own setting, not by the sky.
        view.appearance = NSApp.effectiveAppearance
        load(url, in: view, with: context.coordinator)
        watch(view, with: context.coordinator)
        view.tells(painted) { $0.layer?.isPainted == true }
        return view
    }

    static func dismantleNSView(_ view: WKWebView, coordinator: Watcher) {
        coordinator.watch?.cancel()
    }

    /// Looks every second whether the page's files changed, and loads the page again when they did.
    /// The made-up page moves by itself, and one that is held still for a picture stays as it is.
    private func watch(_ view: WKWebView, with coordinator: Watcher) {
        coordinator.watch?.cancel()
        coordinator.watch = nil
        coordinator.isSeen = isInFront
        guard !isStill, !model.isMadeUp, isInFront else { return }
        if let reach = model.reach, let far = FarPage.path(of: url) {
            watch(view, far: far, reach: reach, with: coordinator)
            return
        }
        guard url.isFileURL else { return }
        let page = url
        coordinator.watch = Task { [weak view] in
            while !Task.isCancelled {
                let now = await Task.detached { PageWatch.mark(of: page) }.value
                guard !Task.isCancelled, let view else { return }
                if coordinator.isNew(now) { view.reload() }
                try? await Task.sleep(for: .seconds(1), tolerance: .milliseconds(200))
            }
        }
    }

    /// The same for a page of another computer: its folder is asked for every two seconds.
    private func watch(_ view: WKWebView, far: String, reach: FarReach, with coordinator: Watcher) {
        let folder = FarPage.folder(of: far), page = url
        coordinator.watch = Task { [weak view] in
            while !Task.isCancelled {
                // While the other computer can't be reached, what is shown stays.
                if let now = (try? await reach.folder(folder)).map(FarPage.mark(of:)) {
                    guard !Task.isCancelled, let view else { return }
                    if coordinator.isNew(now) {
                        // A page that came is loaded again where it is. One that didn't come is asked for anew.
                        if view.url == page { view.reload() } else { view.load(URLRequest(url: page)) }
                    }
                }
                try? await Task.sleep(for: .seconds(2), tolerance: .milliseconds(400))
            }
        }
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        if view.appearance?.name != NSApp.effectiveAppearance.name { view.appearance = NSApp.effectiveAppearance }
        let isBehind = model.overlay != nil
        if let page = view as? Page, page.isBehind != isBehind { page.isBehind = isBehind }
        // While the user is elsewhere, the made-up page holds still. A real page is left as it is.
        if !isStill, model.isMadeUp, context.coordinator.rests != isResting {
            context.coordinator.rests = isResting
            view.evaluateJavaScript("document.documentElement.classList.toggle('still', \(isResting))", completionHandler: nil)
        }
        // What was asked for last counts, not where the page is: one that didn't come has no address.
        guard context.coordinator.asked != url else {
            // Behind another page nobody looks for what changed. In front again, what did is seen at the next look.
            if context.coordinator.isSeen != isInFront { watch(view, with: context.coordinator) }
            return
        }
        load(url, in: view, with: context.coordinator)
        watch(view, with: context.coordinator)
    }

    private func load(_ url: URL, in view: WKWebView, with coordinator: Watcher) {
        coordinator.asked = url
        coordinator.forget()
        if url.isFileURL {
            view.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        } else {
            // A page of another computer gets the files of its own folder, and no others.
            if let far = FarPage.path(of: url) { coordinator.far?.folder = FarPage.folder(of: far) }
            view.load(URLRequest(url: url))
        }
    }

    /// Says on the console why a page didn't load.
    final class Watcher: NSObject, WKNavigationDelegate {
        /// Whether the page was asked to hold still.
        var rests = false
        /// The look at the page's files, while the page is shown.
        var watch: Task<Void, Never>?
        /// Whether it was in front when that began, and how the files were at the last look.
        var isSeen = true
        private var seen: AnyHashable?

        /// Whether the files are different from how they were at the last look. At the first there is nothing to tell.
        func isNew(_ now: AnyHashable) -> Bool {
            defer { seen = now }
            return seen != nil && seen != now
        }

        func forget() { seen = nil }
        /// The page that was asked for last.
        var asked: URL?
        /// What answers for a page of another computer.
        var far: FarPages?

        /// A link that leads out of the page's own files opens in the browser, not in this small view.
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            guard action.navigationType == .linkActivated, let url = action.request.url, ["http", "https", "mailto"].contains(url.scheme ?? "") else {
                return decisionHandler(.allow)
            }
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            print("preview: \(error.localizedDescription)")
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            print("preview: \(error.localizedDescription)")
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if ProcessInfo.processInfo.environment["STARFEN_TRACE"] != nil {
                print("preview: loaded \(webView.url?.lastPathComponent ?? "") frame \(webView.frame) window \(webView.window != nil) occluded \(!(webView.window?.occlusionState.contains(.visible) ?? false))")
                webView.evaluateJavaScript("innerWidth + 'x' + innerHeight + ' ' + document.visibilityState") { value, _ in
                    print("preview: page says \(value ?? "nothing")")
                }
            }
        }
    }
}

/// For a view that another program paints. That takes a moment, and nothing says when it is done.
protocol PaintedElsewhere: NSView {}
extension NSView: PaintedElsewhere {}

extension PaintedElsewhere {
    /// Tells when that is, or after a while for what shows nothing at all.
    func tells(_ painted: @escaping () -> Void, once isPainted: @escaping (Self) -> Bool) {
        let end = ContinuousClock.now + .seconds(1.5)
        Task { [weak self] in
            while ContinuousClock.now < end, let view = self, !isPainted(view) { try? await Task.sleep(for: .milliseconds(16)) }
            if self != nil { painted() }
        }
    }
}

extension CALayer {
    /// Whether anything in this has a picture.
    var isPainted: Bool { contents != nil || sublayers?.contains(where: \.isPainted) == true }
}

extension View {
    /// A web page and its frame step back under a panel: a web view is drawn above any dimming.
    func stepsBack(_ isBehind: Bool) -> some View {
        opacity(isBehind ? 0.3 : 1).animation(Motion.spring, value: isBehind)
    }
}
