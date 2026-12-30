import Foundation

/// The page that the browser ends at after the user signed in to ChatGPT: how it went, and the way back to the app.
public struct BackPage: Sendable {
    /// The page with a place for each thing that differs, such as `{{title}}`.
    let template: String
    /// The marks of ChatGPT and of Starfen, as they come from their makers.
    let theirs: Data, ours: Data
    let isNight: Bool

    public init(template: String, theirs: Data, ours: Data, isNight: Bool) {
        self.template = template
        self.theirs = theirs
        self.ours = ours
        self.isNight = isNight
    }

    /// `problem` is what went wrong, if anything did, and `call` where the page asks for the app.
    public func html(problem: String?, call: String) -> String {
        let isRight = problem == nil
        return Self.fill(template, with: [
            "sky": isNight ? "night" : "day",
            "nonce": UUID().uuidString,
            "outcome": isRight ? "right" : "wrong",
            "title": isRight ? "You’re signed in" : "That didn’t work",
            "words": Self.plain(problem ?? "Starfen can use your ChatGPT plan now."),
            "button": isRight ? "Open Starfen" : "Try again in Starfen",
            "small": isRight ? "It opens by itself. You can close this tab." : "You can close this tab.",
            "theirs": Self.picture(theirs),
            "ours": Self.picture(ours),
            "call": call,
        ])
    }

    /// Each place is filled once. What is put there is never looked through again, since the words can come from elsewhere.
    static func fill(_ template: String, with values: [String: String]) -> String {
        var rest = template[...], page = ""
        while let start = rest.range(of: "{{"), let end = rest.range(of: "}}", range: start.upperBound..<rest.endIndex) {
            page += rest[..<start.lowerBound] + (values[String(rest[start.upperBound..<end.lowerBound])] ?? "")
            rest = rest[end.upperBound...]
        }
        return page + rest
    }

    /// Nothing in the words counts as part of the page.
    private static func plain(_ text: String) -> String {
        [("&", "&amp;"), ("<", "&lt;"), (">", "&gt;"), ("\"", "&quot;")].reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }

    private static func picture(_ svg: Data) -> String { "data:image/svg+xml;base64,\(svg.base64EncodedString())" }
}
