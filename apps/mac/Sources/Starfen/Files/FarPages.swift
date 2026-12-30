import Foundation
import StarfenKit
import WebKit

/// How the files of another computer are reached, when Starfen runs there and not on this Mac.
struct FarReach {
    let file: (String) async throws -> Data
    let folder: (String) async throws -> [DavEntry]
}

/// Answers what a web view asks for a page of another computer, with what that computer gives.
final class FarPages: NSObject, WKURLSchemeHandler {
    private let reach: FarReach
    /// The folder whose files the page may ask for.
    var folder = ""
    /// What is being fetched. A request that the web view stopped isn't in here anymore.
    private var open: [ObjectIdentifier: Task<Void, Never>] = [:]

    init(reach: FarReach) {
        self.reach = reach
    }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url, let path = FarPage.path(of: url, within: folder) else {
            task.didFailWithError(URLError(.noPermissionsToReadFile))
            return
        }
        let key = ObjectIdentifier(task)
        open[key] = Task { [weak self, reach] in
            let result: Result<Data, Error>
            do {
                result = .success(try await reach.file(path))
            } catch {
                result = .failure(error)
            }
            // A request that was stopped must not be told anything more: WebKit takes that as a mistake.
            guard let self, self.open[key] != nil else { return }
            self.open[key] = nil
            switch result {
            case .success(let data):
                task.didReceive(FarPages.answer(to: url, with: data))
                task.didReceive(data)
                task.didFinish()
            case .failure(let error):
                task.didFailWithError(error)
            }
        }
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {
        open.removeValue(forKey: ObjectIdentifier(task))?.cancel()
    }

    private static func answer(to url: URL, with data: Data) -> URLResponse {
        var kind = FarPage.kind(of: url.lastPathComponent)
        // Letters that are UTF-8 are told as such, so that a page without a word on it reads right.
        if FarPage.isText(kind), String(data: data, encoding: .utf8) != nil { kind += "; charset=utf-8" }
        let fields = ["Content-Type": kind, "Content-Length": "\(data.count)", "Cache-Control": "no-store"]
        return HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: fields)
            ?? URLResponse(url: url, mimeType: nil, expectedContentLength: data.count, textEncodingName: nil)
    }
}
