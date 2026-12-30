import AppKit
import StarfenKit

/// A provider that is on its way in: its address is asked for its models, or the user signs in on ChatGPT's own page.
struct Joining: Equatable {
    enum Step: Equatable { case asking, inBrowser, failed(String) }

    /// Which one the user signs in to again. Nil for a new one.
    var provider: String?
    var step = Step.asking

    var problem: String? {
        if case .failed(let problem) = step { return problem }
        return nil
    }
}

/// Takes the user to ChatGPT's page in their browser, and waits on this Mac until that sends them back.
@MainActor final class SigningIn {
    private var way: WayBack?

    /// Gives up on whoever is still away.
    func stop() {
        way?.close()
        way = nil
    }

    /// Returns once the user is back, or gave up. `look` looks at the providers again, and says what is wrong with this one.
    func begin(_ provider: String?, at client: StarfenClient, isNight: @escaping () -> Bool, isAway: () -> Void, look: () async -> String?) async throws -> Bool {
        stop()
        let way = try await WayBack.open()
        self.way = way
        do {
            let page = try await client.signIn(to: provider, port: way.port)
            // A run that only takes steps leaves the user's browser alone.
            if Launch.current.probe == nil { NSWorkspace.shared.open(page) } else { print("sign in at \(page)") }
        } catch {
            way.close()
            throw error
        }
        isAway()
        // The page there is good for half an hour. Once the user is back, the way stays open for their own page.
        let patience = Task {
            if (try? await Task.sleep(for: .seconds(30 * 60))) != nil { way.close() }
        }
        defer { patience.cancel() }
        for await visit in way.visits {
            let page = BackPage.load(isNight: isNight())
            do {
                try await client.signedIn(visit.path)
            } catch {
                visit.answer(page.html(problem: "Starfen couldn’t finish it, so nothing changed.", call: way.call))
                answers(way)
                throw error
            }
            visit.answer(page.html(problem: await look(), call: way.call))
            answers(way)
            return true
        }
        return false
    }

    /// The page stays open in the browser, and brings the app to the front for a while.
    private func answers(_ way: WayBack) {
        Task {
            for await _ in way.calls { AppDelegate.shared?.comeToFront() }
        }
        Task {
            try? await Task.sleep(for: .seconds(10 * 60))
            way.close()
            if self.way === way { self.way = nil }
        }
    }
}

extension BackPage {
    static func load(isNight: Bool) -> BackPage {
        BackPage(
            template: Bundled.data("way-back/page.html").map { String(decoding: $0, as: UTF8.self) } ?? "<title>{{title}}</title><h1>{{title}}</h1><p>{{words}}</p>",
            theirs: Bundled.data("agents/chatgpt-\(isNight ? "night" : "day").svg") ?? Data(),
            ours: Bundled.data("starfen.svg", from: "brand") ?? Data(),
            isNight: isNight
        )
    }
}
