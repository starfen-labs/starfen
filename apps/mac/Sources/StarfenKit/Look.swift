import Foundation

/// How the Personal Agent is at a moment, by a name. Its look can differ in each: the picture gets the name as a class.
/// The app tells a few of them by itself. Any other is one that the agent made up, and nothing here has to know it.
public struct Mood: RawRepresentable, Hashable, Sendable, Codable {
    public var rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }

    public static let resting = Mood(rawValue: "resting")
    public static let thinking = Mood(rawValue: "thinking")
    public static let working = Mood(rawValue: "working")
    public static let talking = Mood(rawValue: "talking")
    public static let waiting = Mood(rawValue: "waiting")
    public static let asleep = Mood(rawValue: "asleep")

    /// One that the picture says nothing about: it looks as without a class.
    static let plain = Mood(rawValue: "")

    /// Those that the app tells by itself, and what each means for the one who draws itself.
    public static let told: [(mood: Mood, about: String)] = [
        (.resting, "you have nothing to do"),
        (.thinking, "you think"),
        (.working, "you use one of your tools"),
        (.talking, "you write what you say"),
        (.waiting, "you wait for the user to answer or decide"),
        (.asleep, "you sleep until something wakes you"),
    ]

    /// A name as an agent writes it, as the class that it becomes. Nil if it can't be one.
    public init?(written: String) {
        let word = written.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: " ", with: "-")
        guard word.count <= 40, word.range(of: "^[a-z_][a-z0-9_-]*$", options: .regularExpression) != nil else { return nil }
        rawValue = word
    }

    /// The name as people read it.
    public var title: String { rawValue.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ").capitalizedFirst }

    /// The mood after an event of a response's stream, as far as the event says something about it.
    public func after(_ event: StreamEvent) -> Mood {
        switch event.name {
        case "response.created", "response.in_progress", "response.reasoning_summary_text.delta": return .thinking
        case "response.output_text.delta": return .talking
        case "response.output_item.added", "response.output_item.done":
            guard event.data["item"]["type"].text == "mcp_call" else { return self }
            return event.name.hasSuffix("added") ? .working : .thinking
        case "response.completed", "response.incomplete", "response.failed":
            let asked = event.data["response"]["output"].array.filter { ["function_call", "mcp_approval_request"].contains($0["type"].text) }
            guard !asked.isEmpty else { return .resting }
            // It goes on by itself once an app did what it called. For anything else, a person has to answer.
            return asked.allSatisfy { $0["type"].text == "function_call" && $0["name"].text != "ask_user" } ? .working : .waiting
        default: return self
        }
    }

    /// The mood that a conversation's status tells, where no stream says more. `asksUser` is whether a person has to answer.
    public static func told(by status: String, asksUser: Bool, before: Mood) -> Mood {
        switch status {
        case "asleep": .asleep
        case "waiting": asksUser ? .waiting : .working
        case "working": [.thinking, .working, .talking].contains(before) ? before : .thinking
        default: .resting
        }
    }
}

/// Something this app does itself when an agent calls it, as a server takes it among a request's `tools`.
public struct ClientFunction: Sendable, Equatable {
    public var name: String
    public var about: String
    public var parameters: JSON

    public init(name: String, about: String, parameters: JSON = ["type": "object", "properties": [:]]) {
        self.name = name
        self.about = about
        self.parameters = parameters
    }

    public var tool: JSON {
        ["type": "function", "name": .string(name), "description": .string(about), "parameters": parameters]
    }
}

/// How the Personal Agent looks in this app: a picture that it drew itself, in place of its emoji.
public struct Look: Sendable, Equatable, Codable {
    /// One `<svg>`, with nothing left in it that could run or load anything. It begins with `<svg class="`.
    public var svg: String
    /// How long one round of its movement takes.
    public var seconds: Double
    public var drawnAt: Date

    public init(svg: String, seconds: Double = Look.usual, drawnAt: Date) {
        self.svg = svg
        self.seconds = seconds
        self.drawnAt = drawnAt
    }

    /// How long a round can take, and how long it takes if nothing is said.
    public static let rounds: ClosedRange<Double> = 1...8
    public static let usual: Double = 4

    /// The names by which the agent calls what the app does for its look.
    public static let set = "set_look"
    public static let see = "see_look"
    public static let say = "set_state"

    /// The names of all that the app does for the Personal Agent.
    public static let names: Set<String> = [set, see, say]

    /// What the app offers the Personal Agent, in the words that the agent reads. `has` is whether it drew itself already.
    public static func functions(has: Bool) -> [ClientFunction] {
        let moods = Mood.told.map { "`\($0.mood.rawValue)` (\($0.about))" }.joined(separator: ", ")
        let now = has
            ? "You have one now. `\(see)` gives it back to you, to change it."
            : "You have none yet, so your emoji stands for you. You may draw one without being asked, once, when it doesn't keep the user waiting for something else."
        let draw = """
        Draw how you look in Starfen: a small picture of your own, shown wherever the user sees you, on all their devices, in place of your emoji. It's yours to design: a creature, a face, a shape, anything that feels like you. Do it when the user asks for it or for a change. \(now)

        `svg` is one whole `<svg>` with a square `viewBox` such as `0 0 100 100`, and no background, so the app's sky shows through. It's shown from 16 to 128 points wide, so make it bold, with few details, and let it fill the square. It can move, with `<animate>`, `<animateTransform>`, `<animateMotion>`, or CSS `@keyframes` in a `<style>`. It's on the screen all day, so move gently. Nothing is shown that runs or loads something: no scripts, no links, no pictures or fonts from files or addresses.

        The app gives your `<svg>` a class for how you are right now, so you can look and move differently in each, as in `svg.thinking .eyes { animation: look 2s infinite }`. The classes are \(moods). Where you style nothing, you look as without a class. The app goes over softly from one to the next. You can make up more classes of your own, such as `svg.celebrating`: once you have a look, `\(say)` says when you are like that.
        """
        let parameters: JSON = [
            "type": "object",
            "properties": [
                "svg": ["type": "string", "description": "The whole picture, from `<svg` to `</svg>`."],
                "seconds": [
                    "type": "number",
                    "description": .string("How long one round of your movement takes, \(Int(rounds.lowerBound)) to \(Int(rounds.upperBound)). The app shows that much again and again, so every animation should repeat within it. \(Int(usual)) if you leave it out."),
                ],
            ],
            "required": ["svg"],
            "additionalProperties": false,
        ]
        var all = [
            ClientFunction(name: set, about: draw, parameters: parameters),
            ClientFunction(name: see, about: "See how you look in Starfen right now: the `<svg>` that you drew with `\(set)`, or that you have none yet."),
        ]
        if has { all.append(Feeling.function) }
        return all
    }

    /// The look that an agent gave with `set_look`, cleaned, and the names of what was left out of it.
    public static func read(_ arguments: JSON, now: Date) throws -> (look: Look, left: [String]) {
        guard let text = arguments["svg"].string, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Wrong.notSVG("`svg` is missing") }
        let cleaned = try clean(text)
        let asked = arguments["seconds"].double ?? usual
        let seconds = asked.isFinite ? min(max(asked, rounds.lowerBound), rounds.upperBound) : usual
        return (Look(svg: cleaned.svg, seconds: seconds, drawnAt: now), cleaned.left)
    }

    // MARK: Showing it

    /// Whether anything in the picture moves at all.
    public var moves: Bool { ["<animate", "<set ", "@keyframes"].contains(where: svg.contains) }

    /// The moods that the picture says something about: of those that the app tells, and then the agent's own.
    public var styled: [Mood] { Mood.told.map(\.mood).filter { svg.contains($0.rawValue) } + own }

    /// The moods that the agent made up: the classes in its styles that no part of the picture has.
    public var own: [Mood] {
        let words = { (pattern: String, text: String) -> [String] in
            guard let found = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return [] }
            return found.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range(at: 1), in: text).map { String(text[$0]) } }
        }
        let sheets = words("<style[^>]*>(.*?)</style>", svg).joined(separator: "\n")
        let parts = Set(words("class=\"([^\"]*)\"", svg).flatMap { $0.split(whereSeparator: \.isWhitespace).map(String.init) })
        var known = parts.union(Mood.told.map(\.mood.rawValue))
        return words("\\.([A-Za-z_][A-Za-z0-9_-]*)", sheets).filter { known.insert($0).inserted }.compactMap(Mood.init(written:)).filter { svg.contains(".\($0.rawValue)") }
    }

    /// The mood whose frames show this one. Moods that the picture says nothing about all look the same.
    public func shows(_ mood: Mood) -> Mood {
        let styled = styled
        if styled.contains(mood) { return mood }
        // If it names the resting one, the others aren't that: they look as without a class.
        return styled.contains(.resting) ? .plain : .resting
    }

    /// The page that shows the look in a mood. It lets nothing in the picture load or run anything.
    public func page(for mood: Mood) -> String {
        let drawn = svg.replacingOccurrences(of: Look.opening, with: "\(Look.opening)\(mood.rawValue) ", options: [.anchored])
        return """
        <!doctype html><html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'">
        <style>html,body{margin:0;height:100%;background:transparent;overflow:hidden}body>svg{display:block;width:100vw!important;height:100vh!important}</style>
        </head><body>\(drawn)</body></html>
        """
    }

    /// What the agent hears once its look is shown. `covers` is how much of the square has something in it.
    public func told(left: [String], covers: Double, moves: Bool) -> String {
        var lines = ["It's shown now, wherever you are in this app."]
        let own = styled.map(\.rawValue)
        lines.append(moves ? "It moves, in rounds of \(Look.number(seconds)) seconds." : "It holds still.")
        if !own.isEmpty { lines.append("It has a look of its own for: \(own.joined(separator: ", ")).") }
        if covers < 0.08 { lines.append("Only \(Int((covers * 100).rounded()))% of the square has something in it, so it's hard to see when small. Make it fill the square.") }
        if !left.isEmpty { lines.append("Left out, because nothing may run or load here: \(left.joined(separator: ", ")).") }
        return lines.joined(separator: " ")
    }

    // MARK: On every device

    /// Under which name the user's apps remember the look at the server, for each other.
    public static let id = "personal.look"

    /// The look as it is remembered there.
    public var state: JSON { ["svg": .string(svg), "seconds": .number(seconds), "drawn_at": .number(drawnAt.timeIntervalSince1970.rounded())] }

    /// A look as some app left it there. That one may be any app, so the picture is cleaned here as well.
    public init?(state: JSON) {
        guard let text = state["svg"].string, let cleaned = try? Look.clean(text) else { return nil }
        let asked = state["seconds"].double ?? Look.usual
        let seconds = asked.isFinite ? min(max(asked, Look.rounds.lowerBound), Look.rounds.upperBound) : Look.usual
        self.init(svg: cleaned.svg, seconds: seconds, drawnAt: Date(timeIntervalSince1970: state["drawn_at"].double ?? 0))
    }

    // MARK: Cleaning it

    /// Why a picture can't be shown, in words for the agent that drew it.
    public enum Wrong: Error, Equatable, CustomStringConvertible {
        case tooLong
        case notSVG(String)
        case noViewBox
        case tooMuch
        case empty

        public var description: String {
            switch self {
            case .tooLong: "It's too long. Keep it under \(Look.longest / 1_000),000 letters."
            case .notSVG(let why): "It can't be read as an SVG: \(why)."
            case .noViewBox: "The `<svg>` needs a `viewBox`, such as `0 0 100 100`."
            case .tooMuch: "There's too much in it. Keep it under \(Look.most) elements."
            case .empty: "There's nothing in it to see: no shape that can be shown."
            }
        }
    }

    static let longest = 200_000
    static let most = 3_000
    static let deepest = 48
    static let opening = "<svg class=\""

    /// What a picture is made of. Whatever isn't here is left out, with all that's in it.
    static let elements: Set<String> = [
        "svg", "g", "defs", "symbol", "use", "title", "desc", "switch", "path", "rect", "circle", "ellipse", "line", "polyline", "polygon",
        "text", "tspan", "textPath", "linearGradient", "radialGradient", "stop", "clipPath", "mask", "pattern", "marker", "filter",
        "feBlend", "feColorMatrix", "feComponentTransfer", "feComposite", "feConvolveMatrix", "feDiffuseLighting", "feDisplacementMap",
        "feDistantLight", "feDropShadow", "feFlood", "feFuncA", "feFuncB", "feFuncG", "feFuncR", "feGaussianBlur", "feMerge", "feMergeNode",
        "feMorphology", "feOffset", "fePointLight", "feSpecularLighting", "feSpotLight", "feTile", "feTurbulence",
        "animate", "animateTransform", "animateMotion", "mpath", "set", "style",
    ]
    static let shapes: Set<String> = ["path", "rect", "circle", "ellipse", "line", "polyline", "polygon", "text", "use"]
    static let moving: Set<String> = ["animate", "animateTransform", "animateMotion", "set"]
    /// What says nothing to see, and is no news when it's left out.
    static let quiet: Set<String> = ["metadata", "xmlns", "version", "xml:space", "width", "height", "x", "y"]

    /// A picture without anything that runs or loads: what to keep, and the names of what was left out.
    public static func clean(_ text: String) throws -> (svg: String, left: [String]) {
        guard text.utf8.count <= longest else { throw Wrong.tooLong }
        // Only the picture is read: not what a model may write around it, and no definitions before it.
        guard let from = text.range(of: "<svg"), let to = text.range(of: "</svg>", options: .backwards), from.lowerBound < to.lowerBound else {
            throw Wrong.notSVG("there's no `<svg>` with its end in it")
        }
        let text = text[from.lowerBound..<to.upperBound]
        let cleaner = Cleaner()
        let parser = XMLParser(data: Data(text.utf8))
        parser.delegate = cleaner
        parser.shouldResolveExternalEntities = false
        let read = parser.parse()
        if let wrong = cleaner.wrong { throw wrong }
        guard read, cleaner.isWhole else {
            let line = parser.lineNumber > 0 ? " in line \(parser.lineNumber)" : ""
            throw Wrong.notSVG("it isn't well-formed XML\(line)")
        }
        guard cleaner.shapes > 0 else { throw Wrong.empty }
        return (cleaner.out, cleaner.left)
    }

    /// Whether an attribute can stay as it is: it runs nothing, and points at nothing outside the picture.
    static func allows(_ name: String, _ value: String) -> Bool {
        let lower = name.lowercased()
        guard !lower.hasPrefix("on"), !lower.hasPrefix("xmlns"), lower != "xml:base" else { return false }
        guard name.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || "_:.-".unicodeScalars.contains($0) }) else { return false }
        let squeezed = String(value.lowercased().unicodeScalars.filter { $0.value > 0x20 })
        guard !["javascript:", "vbscript:", "data:", "://"].contains(where: squeezed.contains) else { return false }
        if ["href", "xlink:href", "src"].contains(lower) { return value.trimmingCharacters(in: .whitespaces).hasPrefix("#") }
        return staysWithin(squeezed)
    }

    /// Whether every `url(…)` in a text points into the picture itself.
    static func staysWithin(_ squeezed: String) -> Bool {
        var rest = Substring(squeezed)
        while let found = rest.range(of: "url(") {
            let target = rest[found.upperBound...].drop { $0 == "\"" || $0 == "'" }
            guard target.hasPrefix("#") else { return false }
            rest = rest[found.upperBound...]
        }
        return true
    }

    /// A style sheet without what reaches outside: no imports, and no address but one inside the picture.
    /// What goes leaves a space, or what was around it could spell it again.
    static func css(_ text: String) -> String {
        var css = text.replacingOccurrences(of: "/\\*[\\s\\S]*?(\\*/|$)", with: " ", options: .regularExpression)
        // An escape can spell any of what is looked for below, and no picture needs one.
        css = css.replacingOccurrences(of: "\\", with: "")
        css = css.replacingOccurrences(of: "@import[^;]*;?", with: " ", options: [.regularExpression, .caseInsensitive])
        css = css.replacingOccurrences(of: "url\\((?!\\s*[\"']?\\s*#)[^)]*\\)?", with: "none", options: [.regularExpression, .caseInsensitive])
        for word in ["javascript:", "vbscript:", "expression(", "image-set(", "://", "data:"] {
            css = css.replacingOccurrences(of: word, with: " ", options: .caseInsensitive)
        }
        return css
    }

    /// A number as a picture writes it, whatever the Mac's own way with numbers is.
    static func number(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e9 ? String(Int(value)) : String(value)
    }

    static func escaped(_ text: String, quotes: Bool = false) -> String {
        var text = text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        if quotes { text = text.replacingOccurrences(of: "\"", with: "&quot;") }
        return text
    }
}

/// How the agent says that it is, by a name of its own, while it has nothing to do.
public struct Feeling: Sendable, Equatable {
    public var mood: Mood
    /// When it is over by itself.
    public var until: Date

    public init(mood: Mood, until: Date) {
        self.mood = mood
        self.until = until
    }

    /// How many minutes it can last, and how many it does if nothing is said.
    static let minutes: ClosedRange<Double> = 1...1440
    static let usual: Double = 30

    static let function = ClientFunction(
        name: Look.say,
        about: """
        Say how you are, by the name of a state of your own, and your picture shows it wherever the user sees you, on their other devices too. A state is a class of your `<svg>`, such as `celebrating`: `svg.celebrating` in its `<style>` says how that looks, so draw it with `\(Look.set)` before you use it. The app tells by itself when you think, work, talk, wait or sleep. Yours shows in between, until its time is over or you say another. Use it when it means something, such as after good news, and not with every answer.
        """,
        parameters: [
            "type": "object",
            "properties": [
                "state": ["type": "string", "description": "The state's name, as your picture has it. Leave it out to look as usual again."],
                "minutes": ["type": "number", "description": .string("How long, \(Int(usual)) if you leave it out, and up to \(Int(minutes.upperBound)).")],
            ],
            "additionalProperties": false,
        ]
    )

    /// What the agent said with `set_state`, or why that can't be shown, in words for the agent. Nil is as usual again.
    public static func read(_ arguments: JSON, of look: Look?, now: Date) -> Result<Feeling?, Wrong> {
        let word = arguments["state"].string ?? ""
        guard !word.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .success(nil) }
        guard let look else { return .failure(Wrong("You have no look of your own yet. Draw one with `\(Look.set)` first.")) }
        guard let mood = Mood(written: word) else { return .failure(Wrong("A state's name is one word of letters, such as `celebrating`.")) }
        if mood == .resting { return .success(nil) }
        guard !Mood.told.map(\.mood).contains(mood) else { return .failure(Wrong("The app tells `\(mood.rawValue)` by itself. Say one of your own.")) }
        let own = look.own
        guard own.contains(mood) else {
            let has = own.isEmpty ? "It has no state of your own yet." : "It has: \(own.map(\.rawValue).joined(separator: ", "))."
            return .failure(Wrong("Your picture doesn't say how `\(mood.rawValue)` looks. \(has) Draw it with `\(Look.set)` first, as `svg.\(mood.rawValue)` in its `<style>`."))
        }
        let asked = arguments["minutes"].double ?? usual
        let long = asked.isFinite ? min(max(asked, minutes.lowerBound), minutes.upperBound) : usual
        return .success(Feeling(mood: mood, until: now.addingTimeInterval(long * 60)))
    }

    /// Why something can't be shown, in words for the agent.
    public struct Wrong: Error, Equatable {
        public var words: String
        init(_ words: String) { self.words = words }
    }

    /// Under which name the user's apps remember it at the server, for each other.
    public static let id = "personal.state"

    /// The feeling as it is remembered there.
    public var state: JSON { ["name": .string(mood.rawValue), "until": .number(until.timeIntervalSince1970.rounded())] }

    /// One as some app left it there. Nil if it is over.
    public init?(state: JSON, now: Date) {
        guard let mood = state["name"].string.flatMap(Mood.init(written:)), let until = state["until"].double, until > now.timeIntervalSince1970 else { return nil }
        self.init(mood: mood, until: Date(timeIntervalSince1970: until))
    }
}

/// Reads a picture element by element, and writes down again only what a picture is made of.
private final class Cleaner: NSObject, XMLParserDelegate {
    var out = ""
    var left: [String] = []
    var wrong: Look.Wrong?
    var shapes = 0
    /// Whether the picture was read to its end.
    var isWhole = false
    private var depth = 0
    private var count = 0
    /// How deep the reader is inside something that is left out.
    private var skipped = 0
    private var style: String?

    private func leave(_ name: String) {
        if !Look.quiet.contains(name), !name.hasPrefix("xmlns"), !left.contains(name), left.count < 12 { left.append(name) }
    }

    private func stop(_ parser: XMLParser, _ why: Look.Wrong) {
        wrong = why
        parser.abortParsing()
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        count += 1
        guard count <= Look.most, depth + skipped < Look.deepest else { return stop(parser, .tooMuch) }
        if depth == 0, skipped == 0 {
            guard name == "svg" else { return stop(parser, .notSVG("it begins with <\(name)>, not with <svg>")) }
            guard let box = Cleaner.box(attributes) else { return stop(parser, .noViewBox) }
            out = "\(Look.opening)\(Look.escaped(attributes["class"] ?? "", quotes: true))\" viewBox=\"\(box)\""
            write(attributes.filter { !["class", "viewBox", "width", "height", "x", "y"].contains($0.key) })
            depth = 1
            return
        }
        let animates = attributes["attributeName"]?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
        let reaches = Look.moving.contains(name) && (animates.hasSuffix("href") || animates.hasPrefix("on"))
        guard skipped == 0, Look.elements.contains(name), !reaches else {
            if skipped == 0 { leave(name) }
            skipped += 1
            return
        }
        if Look.shapes.contains(name) { shapes += 1 }
        if name == "style" { style = "" }
        out += "<\(name)"
        write(attributes)
        depth += 1
    }

    /// The attributes that can stay, in the order of their names, and the end of the tag.
    private func write(_ attributes: [String: String]) {
        for (name, value) in attributes.sorted(by: { $0.key < $1.key }) {
            let kept = name == "style" ? Look.css(value) : value
            guard Look.allows(name, kept) else {
                leave(name)
                continue
            }
            out += " \(name)=\"\(Look.escaped(kept, quotes: true))\""
        }
        out += ">"
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        guard skipped == 0 else {
            skipped -= 1
            return
        }
        if let sheet = style {
            out += Look.escaped(Look.css(sheet))
            style = nil
        }
        out += "</\(name)>"
        depth -= 1
        if depth == 0 { isWhole = true }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard skipped == 0, depth > 0 else { return }
        if style != nil {
            style? += string
        } else if !string.allSatisfy(\.isWhitespace) || !out.hasSuffix(">") {
            // Space between two elements says nothing. Inside words it does.
            out += Look.escaped(string)
        }
    }

    func parser(_ parser: XMLParser, foundCDATA block: Data) {
        self.parser(parser, foundCharacters: String(decoding: block, as: UTF8.self))
    }

    /// The box that the picture is drawn in: its own, or one as wide and high as it says it is.
    private static func box(_ attributes: [String: String]) -> String? {
        let numbers = { (text: String) in text.split { $0 == " " || $0 == "," || $0.isNewline || $0 == "\t" }.map { Double($0) } }
        if let given = attributes["viewBox"] {
            let box = numbers(given).compactMap { $0 }.filter(\.isFinite)
            guard box.count == 4, numbers(given).count == 4, box[2] > 0, box[3] > 0 else { return nil }
            return box.map(Look.number).joined(separator: " ")
        }
        let side = { (name: String) in attributes[name].flatMap { Double($0.replacingOccurrences(of: "px", with: "").trimmingCharacters(in: .whitespaces)) } }
        guard let width = side("width"), let height = side("height"), width > 0, height > 0, width.isFinite, height.isFinite else { return nil }
        return "0 0 \(Look.number(width)) \(Look.number(height))"
    }
}
